import 'dart:typed_data';

import 'blue_noise_table.dart';

/// Single forward diffusion tap relative to the current pixel `(x, y)`.
class ErrorDiffusionTap {
  const ErrorDiffusionTap(this.dx, this.dy, this.weight);

  final int dx;
  final int dy;
  final int weight;
}

/// Pure-data definition of a 2D error-diffusion halftone kernel.
class ErrorDiffusionKernel {
  const ErrorDiffusionKernel({
    required this.taps,
    required this.divisor,
  });

  final List<ErrorDiffusionTap> taps;
  final int divisor;

  /// Sum of diffused error weights divided by [divisor].
  /// Standard kernels sum to `1.0`; Atkinson sums to `0.75` (`6/8`) by design.
  double get weightSum {
    var total = 0;
    for (final tap in taps) {
      total += tap.weight;
    }
    return total / divisor;
  }
}

/// Error-diffusion kernel definitions for the halftone family.
abstract final class ErrorDiffusionKernels {
  static const ErrorDiffusionKernel floydSteinberg = ErrorDiffusionKernel(
    divisor: 16,
    taps: <ErrorDiffusionTap>[
      ErrorDiffusionTap(1, 0, 7),
      ErrorDiffusionTap(-1, 1, 3),
      ErrorDiffusionTap(0, 1, 5),
      ErrorDiffusionTap(1, 1, 1),
    ],
  );

  /// Atkinson kernel (Bill Atkinson, 1984): diffuses 6/8 of quantization error.
  static const ErrorDiffusionKernel atkinson = ErrorDiffusionKernel(
    divisor: 8,
    taps: <ErrorDiffusionTap>[
      ErrorDiffusionTap(1, 0, 1),
      ErrorDiffusionTap(2, 0, 1),
      ErrorDiffusionTap(-1, 1, 1),
      ErrorDiffusionTap(0, 1, 1),
      ErrorDiffusionTap(1, 1, 1),
      ErrorDiffusionTap(0, 2, 1),
    ],
  );

  static const ErrorDiffusionKernel sierraLite = ErrorDiffusionKernel(
    divisor: 4,
    taps: <ErrorDiffusionTap>[
      ErrorDiffusionTap(1, 0, 2),
      ErrorDiffusionTap(-1, 1, 1),
      ErrorDiffusionTap(0, 1, 1),
    ],
  );

  static const ErrorDiffusionKernel burkes = ErrorDiffusionKernel(
    divisor: 32,
    taps: <ErrorDiffusionTap>[
      ErrorDiffusionTap(1, 0, 8),
      ErrorDiffusionTap(2, 0, 4),
      ErrorDiffusionTap(-2, 1, 2),
      ErrorDiffusionTap(-1, 1, 4),
      ErrorDiffusionTap(0, 1, 8),
      ErrorDiffusionTap(1, 1, 4),
      ErrorDiffusionTap(2, 1, 2),
    ],
  );

  static const ErrorDiffusionKernel stucki = ErrorDiffusionKernel(
    divisor: 42,
    taps: <ErrorDiffusionTap>[
      ErrorDiffusionTap(1, 0, 8),
      ErrorDiffusionTap(2, 0, 4),
      ErrorDiffusionTap(-2, 1, 2),
      ErrorDiffusionTap(-1, 1, 4),
      ErrorDiffusionTap(0, 1, 8),
      ErrorDiffusionTap(1, 1, 4),
      ErrorDiffusionTap(2, 1, 2),
      ErrorDiffusionTap(-2, 2, 1),
      ErrorDiffusionTap(-1, 2, 2),
      ErrorDiffusionTap(0, 2, 4),
      ErrorDiffusionTap(1, 2, 2),
      ErrorDiffusionTap(2, 2, 1),
    ],
  );

  static const ErrorDiffusionKernel jarvis = ErrorDiffusionKernel(
    divisor: 48,
    taps: <ErrorDiffusionTap>[
      ErrorDiffusionTap(1, 0, 7),
      ErrorDiffusionTap(2, 0, 5),
      ErrorDiffusionTap(-2, 1, 3),
      ErrorDiffusionTap(-1, 1, 5),
      ErrorDiffusionTap(0, 1, 7),
      ErrorDiffusionTap(1, 1, 5),
      ErrorDiffusionTap(2, 1, 3),
      ErrorDiffusionTap(-2, 2, 1),
      ErrorDiffusionTap(-1, 2, 3),
      ErrorDiffusionTap(0, 2, 5),
      ErrorDiffusionTap(1, 2, 3),
      ErrorDiffusionTap(2, 2, 1),
    ],
  );

  static const ErrorDiffusionKernel sierra = ErrorDiffusionKernel(
    divisor: 32,
    taps: <ErrorDiffusionTap>[
      ErrorDiffusionTap(1, 0, 5),
      ErrorDiffusionTap(2, 0, 3),
      ErrorDiffusionTap(-2, 1, 2),
      ErrorDiffusionTap(-1, 1, 4),
      ErrorDiffusionTap(0, 1, 5),
      ErrorDiffusionTap(1, 1, 4),
      ErrorDiffusionTap(2, 1, 2),
      ErrorDiffusionTap(-1, 2, 2),
      ErrorDiffusionTap(0, 2, 3),
      ErrorDiffusionTap(1, 2, 2),
    ],
  );

  static const ErrorDiffusionKernel sierraTwoRow = ErrorDiffusionKernel(
    divisor: 16,
    taps: <ErrorDiffusionTap>[
      ErrorDiffusionTap(1, 0, 4),
      ErrorDiffusionTap(2, 0, 3),
      ErrorDiffusionTap(-2, 1, 1),
      ErrorDiffusionTap(-1, 1, 2),
      ErrorDiffusionTap(0, 1, 3),
      ErrorDiffusionTap(1, 1, 2),
      ErrorDiffusionTap(2, 1, 1),
    ],
  );
}

/// Rectangular rank matrix for ordered dithering and integer-period AM screening.
///
/// [ranks] holds a strict permutation of `0 .. (width * height - 1)`.
class OrderedThresholdMatrix {
  OrderedThresholdMatrix({
    required this.width,
    required this.height,
    required List<int> ranks,
  }) : assert(ranks.length == width * height),
       ranks = Int32List.fromList(ranks);

  final int width;
  final int height;
  final Int32List ranks;

  int get length => width * height;

  /// Rank value in `0 .. length - 1` at tiled `(x, y)`.
  int rankAt(int x, int y) {
    final mx = x % width;
    final my = y % height;
    return ranks[my * width + mx];
  }
}

/// Supported integer periods for AM dot screens.
const List<int> kSupportedAmPeriods = <int>[4, 6, 8, 12];

/// Prebuilt threshold matrices for ordered dithering and AM halftone screening.
abstract final class OrderedThresholdMatrices {
  static final OrderedThresholdMatrix bayer2x2 = OrderedThresholdMatrix(
    width: 2,
    height: 2,
    ranks: const <int>[0, 2, 3, 1],
  );

  static final OrderedThresholdMatrix bayer4x4 = _buildBayer(4);
  static final OrderedThresholdMatrix bayer8x8 = _buildBayer(8);
  static final OrderedThresholdMatrix bayer16x16 = _buildBayer(16);

  /// Symmetric 6x6 clustered-dot matrix forming a strict permutation of `0..35`.
  static final OrderedThresholdMatrix clusteredDot6x6 = OrderedThresholdMatrix(
    width: 6,
    height: 6,
    ranks: const <int>[
      32, 24, 16, 17, 25, 33,
      31, 12,  4,  5, 13, 26,
      23, 11,  0,  1,  6, 18,
      22, 10,  3,  2,  7, 19,
      30, 15,  9,  8, 14, 27,
      35, 29, 21, 20, 28, 34,
    ],
  );

  /// Pre-generated 64x64 void-and-cluster blue noise matrix (`0..4095`).
  static final OrderedThresholdMatrix blueNoise64x64 = OrderedThresholdMatrix(
    width: kBlueNoiseTableSize,
    height: kBlueNoiseTableSize,
    ranks: kBlueNoise64x64,
  );

  static final Map<int, OrderedThresholdMatrix> _am0Cache =
      <int, OrderedThresholdMatrix>{
        for (final p in kSupportedAmPeriods) p: _buildAmZeroDeg(p),
      };

  static final Map<int, OrderedThresholdMatrix> _am45Cache =
      <int, OrderedThresholdMatrix>{
        for (final p in kSupportedAmPeriods) p: _buildAmDiamond45Deg(p),
      };

  /// Returns an integer-period AM dot matrix for [period] (`4, 6, 8, 12`)
  /// and [is45Degrees] (`0°` square lattice or `45°` diamond lattice).
  static OrderedThresholdMatrix amMatrix({
    required int period,
    required bool is45Degrees,
  }) {
    final p = snapAmPeriod(period);
    return is45Degrees ? _am45Cache[p]! : _am0Cache[p]!;
  }

  /// Snaps an arbitrary period integer to the nearest supported period `{4, 6, 8, 12}`.
  static int snapAmPeriod(int raw) {
    var best = kSupportedAmPeriods.first;
    var bestDist = (raw - best).abs();
    for (var i = 1; i < kSupportedAmPeriods.length; i++) {
      final candidate = kSupportedAmPeriods[i];
      final dist = (raw - candidate).abs();
      if (dist < bestDist) {
        best = candidate;
        bestDist = dist;
      }
    }
    return best;
  }

  static OrderedThresholdMatrix _buildBayer(int size) {
    var m = const <int>[0];
    var cur = 1;
    while (cur < size) {
      final nextSize = cur * 2;
      final next = List<int>.filled(nextSize * nextSize, 0);
      for (var y = 0; y < cur; y++) {
        for (var x = 0; x < cur; x++) {
          final base = m[y * cur + x] * 4;
          next[y * nextSize + x] = base;
          next[y * nextSize + (x + cur)] = base + 2;
          next[(y + cur) * nextSize + x] = base + 3;
          next[(y + cur) * nextSize + (x + cur)] = base + 1;
        }
      }
      m = next;
      cur = nextSize;
    }
    return OrderedThresholdMatrix(width: size, height: size, ranks: m);
  }

  /// Builds a 0° integer-period clustered dot matrix by radial distance from
  /// the cell center using purely integer arithmetic.
  static OrderedThresholdMatrix _buildAmZeroDeg(int period) {
    final count = period * period;
    final points = <({int idx, int metric, int x, int y})>[];
    for (var y = 0; y < period; y++) {
      final dy = 2 * y - (period - 1);
      for (var x = 0; x < period; x++) {
        final dx = 2 * x - (period - 1);
        final dist2 = dx * dx + dy * dy;
        points.add((idx: y * period + x, metric: dist2, x: x, y: y));
      }
    }
    points.sort((a, b) {
      final c1 = a.metric.compareTo(b.metric);
      if (c1 != 0) return c1;
      final c2 = a.y.compareTo(b.y);
      if (c2 != 0) return c2;
      return a.x.compareTo(b.x);
    });
    final ranks = List<int>.filled(count, 0);
    for (var rank = 0; rank < count; rank++) {
      ranks[points[rank].idx] = rank;
    }
    return OrderedThresholdMatrix(width: period, height: period, ranks: ranks);
  }

  /// Builds a 45° AM diamond-lattice matrix on a [period] x [period] torus
  /// purely in integer coordinates (no per-pixel trigonometry).
  static OrderedThresholdMatrix _buildAmDiamond45Deg(int period) {
    final half = period ~/ 2;
    final count = period * period;
    final points = <({int idx, int spot, int dDot, int x, int y})>[];

    int torusDist2(int x, int y, int cx, int cy) {
      var dx = (x - cx).abs();
      if (dx * 2 > period) dx = period - dx;
      var dy = (y - cy).abs();
      if (dy * 2 > period) dy = period - dy;
      return dx * dx + dy * dy;
    }

    for (var y = 0; y < period; y++) {
      for (var x = 0; x < period; x++) {
        final dDot0 = torusDist2(x, y, 0, 0);
        final dDot1 = torusDist2(x, y, half, half);
        final dDot = dDot0 < dDot1 ? dDot0 : dDot1;

        final dHole0 = torusDist2(x, y, half, 0);
        final dHole1 = torusDist2(x, y, 0, half);
        final dHole = dHole0 < dHole1 ? dHole0 : dHole1;

        points.add((
          idx: y * period + x,
          spot: dDot - dHole,
          dDot: dDot,
          x: x,
          y: y,
        ));
      }
    }

    points.sort((a, b) {
      final c1 = a.spot.compareTo(b.spot);
      if (c1 != 0) return c1;
      final c2 = a.dDot.compareTo(b.dDot);
      if (c2 != 0) return c2;
      final c3 = a.y.compareTo(b.y);
      if (c3 != 0) return c3;
      return a.x.compareTo(b.x);
    });

    final ranks = List<int>.filled(count, 0);
    for (var rank = 0; rank < count; rank++) {
      ranks[points[rank].idx] = rank;
    }
    return OrderedThresholdMatrix(width: period, height: period, ranks: ranks);
  }
}
