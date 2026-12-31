import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/image_processing/blue_noise_table.dart';
import 'package:venera/foundation/image_processing/halftone_matrices.dart';
import 'package:venera/foundation/image_processing/logical_page.dart';
import 'package:venera/foundation/image_processing/pixel_kernel.dart';
import 'package:venera/foundation/image_processing/processed_image_cache.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';

import '../tool/generate_blue_noise_64x64.dart' as blue_noise_gen;

// Must stay byte-for-byte identical to the pre-1A baseline generator.
ImageRgbaData _buildGoldenSyntheticImage({int width = 64, int height = 64}) {
  final rgba = Uint8List(width * height * 4);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final p = (y * width + x) * 4;
      final grad = (x * 255) ~/ (width - 1);
      final stripe = ((x + y) % 8 < 4) ? 18 : -18;
      final r = (grad + stripe).clamp(0, 255);
      final g = (((y * 255) ~/ (height - 1)) + (x % 5 == 0 ? 20 : 0)).clamp(
        0,
        255,
      );
      final b = (((grad + ((y * 255) ~/ (height - 1))) >> 1) - stripe).clamp(
        0,
        255,
      );
      rgba[p] = r;
      rgba[p + 1] = g;
      rgba[p + 2] = b;
      rgba[p + 3] = 255;
    }
  }
  return ImageRgbaData(rgba: rgba, width: width, height: height);
}

ImageRgbaData _buildHorizontalGrayGradient({
  int width = 256,
  int height = 64,
}) {
  final rgba = Uint8List(width * height * 4);
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final v = (x * 255) ~/ (width - 1);
      final p = (y * width + x) * 4;
      rgba[p] = v;
      rgba[p + 1] = v;
      rgba[p + 2] = v;
      rgba[p + 3] = 255;
    }
  }
  return ImageRgbaData(rgba: rgba, width: width, height: height);
}

void _expectStrictPermutation(List<int> ranks, int expectedLength) {
  expect(ranks.length, expectedLength);
  final seen = List<bool>.filled(expectedLength, false);
  for (final r in ranks) {
    expect(
      r,
      inInclusiveRange(0, expectedLength - 1),
      reason: 'Rank $r out of 0..${expectedLength - 1}',
    );
    expect(seen[r], isFalse, reason: 'Duplicate rank $r');
    seen[r] = true;
  }
}

Set<int> _legalQuantizedValues(int levels) {
  final step = 255.0 / (levels - 1);
  return <int>{
    for (var k = 0; k < levels; k++) (k * step).round().clamp(0, 255),
  };
}

double _meanLuma(ImageRgbaData data) {
  var sum = 0;
  final total = data.width * data.height;
  for (var i = 0; i < total; i++) {
    sum += data.rgba[i * 4];
  }
  return sum / total;
}

double _whiteRatio(ImageRgbaData data) {
  var white = 0;
  final total = data.width * data.height;
  for (var i = 0; i < total; i++) {
    if (data.rgba[i * 4] == 255) white++;
  }
  return white / total;
}

ImageRgbaData _run(ImageRgbaData data, ImageProcessingRecipe recipe) {
  return processRgbaSync(
    PixelKernelRequest(
      rgba: data.rgba,
      width: data.width,
      height: data.height,
      recipe: recipe,
    ),
  );
}

double _toroidalAvgNearestNeighbor(
  List<int> ranks,
  int thresholdRank,
  int size,
) {
  final pts = <(int x, int y)>[];
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      if (ranks[y * size + x] < thresholdRank) {
        pts.add((x, y));
      }
    }
  }
  final half = size ~/ 2;
  var sum = 0.0;
  for (var i = 0; i < pts.length; i++) {
    final (x1, y1) = pts[i];
    var bestD2 = 1 << 30;
    for (var j = 0; j < pts.length; j++) {
      if (i == j) continue;
      final (x2, y2) = pts[j];
      var dx = (x1 - x2).abs();
      if (dx > half) dx = size - dx;
      var dy = (y1 - y2).abs();
      if (dy > half) dy = size - dy;
      final d2 = dx * dx + dy * dy;
      if (d2 < bestD2) bestD2 = d2;
    }
    sum += math.sqrt(bestD2.toDouble());
  }
  return sum / pts.length;
}

List<int> _randomPermutation(int length, int seed) {
  final rng = math.Random(seed);
  final list = List<int>.generate(length, (i) => i);
  for (var i = length - 1; i > 0; i--) {
    final j = rng.nextInt(i + 1);
    final t = list[i];
    list[i] = list[j];
    list[j] = t;
  }
  return list;
}

void main() {
  group('Baseline golden RGBA SHA-256 regression', () {
    test('Floyd-Steinberg (2/4/16 levels) and Threshold hashes match pre-1A', () {
      final src = _buildGoldenSyntheticImage();
      final golden = <String, ImageProcessingRecipe>{
        '1cebf281b3a41f3b94a7f66f0214fba1e446f8b3fd825aac57ac75a14ac5c316':
            const ImageProcessingRecipe(
              enabled: true,
              grayscale: true,
              ditherAlgorithm: DitherAlgorithm.floydSteinberg,
              ditherLevels: 2,
            ),
        'cbe800a77d5c8385768d1e6229ec8f77c20dc696da5aaefd0b930a5329540197':
            const ImageProcessingRecipe(
              enabled: true,
              grayscale: true,
              ditherAlgorithm: DitherAlgorithm.floydSteinberg,
              ditherLevels: 4,
            ),
        '5004a2bcfe74feb227856432221a614df0946f86fe74ab8800e1458e64a4a8ff':
            const ImageProcessingRecipe(
              enabled: true,
              grayscale: true,
              ditherAlgorithm: DitherAlgorithm.floydSteinberg,
              ditherLevels: 16,
            ),
        '374da2955309f21b96c51162b1a9b0cf934a14a1e562fe706193612921242327':
            const ImageProcessingRecipe(
              enabled: true,
              grayscale: true,
              enableThreshold: true,
              threshold: 128,
            ),
      };

      golden.forEach((expectedHash, recipe) {
        final out = _run(src, recipe);
        final actualHash = sha256.convert(out.rgba).toString();
        expect(actualHash, expectedHash);
      });
    });
  });

  group('Recipe version & backward compatibility', () {
    test('kImageProcessingAlgorithmVersion is bumped to 2', () {
      expect(kImageProcessingAlgorithmVersion, 2);
    });

    test('legacy wire names and reserved identifiers remain compatible', () {
      expect(
        DitherAlgorithm.fromWireName('atkinson_reserved'),
        DitherAlgorithm.atkinson,
      );
      expect(
        DitherAlgorithm.fromWireName('atkinsonReserved'),
        DitherAlgorithm.atkinson,
      );
      expect(
        DitherAlgorithm.fromWireName('ordered_bayer_reserved'),
        DitherAlgorithm.bayer4x4,
      );
      expect(
        DitherAlgorithm.fromWireName('orderedBayerReserved'),
        DitherAlgorithm.bayer4x4,
      );
      expect(DitherAlgorithm.atkinsonReserved, DitherAlgorithm.atkinson);
      expect(DitherAlgorithm.orderedBayerReserved, DitherAlgorithm.bayer4x4);
      expect(
        DitherAlgorithm.fromWireName('unknown_future_algo'),
        DitherAlgorithm.none,
      );
    });

    test('v1 recipe JSON without new fields deserializes safely with defaults', () {
      final legacyJson = <String, dynamic>{
        'enabled': true,
        'grayscale': true,
        'ditherAlgorithm': 'ordered_bayer_reserved',
        'ditherLevels': 4,
      };
      final parsed = ImageProcessingRecipe.fromJson(legacyJson);
      expect(parsed.enabled, isTrue);
      expect(parsed.ditherAlgorithm, DitherAlgorithm.bayer4x4);
      expect(parsed.ditherLevels, 4);
      expect(parsed.errorStrength, 1.0);
      expect(parsed.amPeriod, 8);
      expect(parsed.amAngle, AmScreenAngle.deg0);
    });

    test('normalization snaps amPeriod, clamps errorStrength, declares costTier', () {
      const weird = ImageProcessingRecipe(
        enabled: true,
        ditherAlgorithm: DitherAlgorithm.amScreen,
        errorStrength: 2.5,
        amPeriod: 11,
        amAngle: AmScreenAngle.deg45,
      );
      final normalized = weird.normalized();
      expect(normalized.errorStrength, 1.0);
      expect(normalized.amPeriod, 12);
      expect(normalized.amAngle, AmScreenAngle.deg45);

      for (final algo in DitherAlgorithm.values) {
        expect(AlgorithmCostTier.values, contains(algo.costTier));
        if (algo != DitherAlgorithm.none) {
          final r = ImageProcessingRecipe(
            enabled: true,
            grayscale: false,
            ditherAlgorithm: algo,
          );
          expect(r.hasPixelChanges, isTrue);
        }
      }
    });

    test('algorithm costTier assignment matches specification', () {
      const lightExpected = <DitherAlgorithm>{
        DitherAlgorithm.none,
        DitherAlgorithm.bayer2x2,
        DitherAlgorithm.bayer4x4,
        DitherAlgorithm.bayer8x8,
        DitherAlgorithm.bayer16x16,
        DitherAlgorithm.clusteredDot6x6,
        DitherAlgorithm.amScreen,
      };
      const balancedExpected = <DitherAlgorithm>{
        DitherAlgorithm.blueNoise64x64,
        DitherAlgorithm.floydSteinberg,
        DitherAlgorithm.sierraLite,
        DitherAlgorithm.atkinson,
      };
      const fineExpected = <DitherAlgorithm>{
        DitherAlgorithm.burkes,
        DitherAlgorithm.sierraTwoRow,
        DitherAlgorithm.sierra,
        DitherAlgorithm.stucki,
        DitherAlgorithm.jarvis,
      };

      expect(
        lightExpected.length + balancedExpected.length + fineExpected.length,
        DitherAlgorithm.values.length,
      );

      for (final algo in lightExpected) {
        expect(algo.costTier, AlgorithmCostTier.light, reason: '$algo');
      }
      for (final algo in balancedExpected) {
        expect(algo.costTier, AlgorithmCostTier.balanced, reason: '$algo');
      }
      for (final algo in fineExpected) {
        expect(algo.costTier, AlgorithmCostTier.fine, reason: '$algo');
      }
    });

    test('errorStrength, amPeriod, and amAngle change cache keys; legacy defaults match', () {
      const page = LogicalPageRef(
        sourceKey: 'local',
        comicId: 'comic-1',
        chapterEid: 'ch-1',
        chapterIndex: 1,
        rawImageIndex: 0,
        rawPage1Based: 1,
        imageKey: 'p0',
      );
      String buildFullCacheKey(ImageProcessingRecipe r) =>
          ProcessedImageCache.buildKey(page: page, recipeKey: r.cacheKey);

      const fsDefault = ImageProcessingRecipe(
        enabled: true,
        grayscale: true,
        ditherAlgorithm: DitherAlgorithm.floydSteinberg,
        errorStrength: 1.0,
      );
      final fsAttenuated = fsDefault.copyWith(errorStrength: 0.75);
      final fsZero = fsDefault.copyWith(errorStrength: 0.0);
      expect(
        {fsDefault.cacheKey, fsAttenuated.cacheKey, fsZero.cacheKey}.length,
        3,
      );
      expect(
        {
          buildFullCacheKey(fsDefault),
          buildFullCacheKey(fsAttenuated),
          buildFullCacheKey(fsZero),
        }.length,
        3,
      );

      final amRecipes = <ImageProcessingRecipe>[
        for (final p in kSupportedAmPeriods)
          ImageProcessingRecipe(
            enabled: true,
            grayscale: true,
            ditherAlgorithm: DitherAlgorithm.amScreen,
            amPeriod: p,
            amAngle: AmScreenAngle.deg0,
          ),
      ];
      expect(amRecipes.map((r) => r.cacheKey).toSet().length, 4);
      expect(amRecipes.map(buildFullCacheKey).toSet().length, 4);

      const am0 = ImageProcessingRecipe(
        enabled: true,
        grayscale: true,
        ditherAlgorithm: DitherAlgorithm.amScreen,
        amPeriod: 8,
        amAngle: AmScreenAngle.deg0,
      );
      final am45 = am0.copyWith(amAngle: AmScreenAngle.deg45);
      expect(am45.cacheKey, isNot(equals(am0.cacheKey)));
      expect(buildFullCacheKey(am45), isNot(equals(buildFullCacheKey(am0))));

      // Legacy v1 JSON with old defaults (without errorStrength/amPeriod/amAngle)
      // must produce the exact same recipe/cache keys as a current default recipe.
      final legacyV1DefaultJson = <String, dynamic>{
        'enabled': true,
        'grayscale': true,
        'enableBrightnessContrast': true,
        'brightness': 0.0,
        'contrast': 1.0,
        'enableGamma': true,
        'gamma': 1.0,
        'enableLevels': false,
        'blackPoint': 0.0,
        'whitePoint': 1.0,
        'midtoneCurve': 0.0,
        'enableThreshold': false,
        'threshold': 128,
        'ditherAlgorithm': 'floyd_steinberg',
        'ditherLevels': 2,
      };
      final parsedLegacy = ImageProcessingRecipe.fromJson(legacyV1DefaultJson);
      expect(parsedLegacy.cacheKey, equals(fsDefault.cacheKey));
      expect(
        buildFullCacheKey(parsedLegacy),
        equals(buildFullCacheKey(fsDefault)),
      );
    });
  });

  group('Halftone matrices & kernel mathematical properties', () {
    test('error diffusion kernel weight sums match theory (Atkinson = 6/8)', () {
      expect(ErrorDiffusionKernels.floydSteinberg.weightSum, closeTo(1.0, 1e-12));
      expect(ErrorDiffusionKernels.atkinson.weightSum, closeTo(6.0 / 8.0, 1e-12));
      expect(ErrorDiffusionKernels.sierraLite.weightSum, closeTo(1.0, 1e-12));
      expect(ErrorDiffusionKernels.burkes.weightSum, closeTo(1.0, 1e-12));
      expect(ErrorDiffusionKernels.stucki.weightSum, closeTo(1.0, 1e-12));
      expect(ErrorDiffusionKernels.jarvis.weightSum, closeTo(1.0, 1e-12));
      expect(ErrorDiffusionKernels.sierra.weightSum, closeTo(1.0, 1e-12));
      expect(ErrorDiffusionKernels.sierraTwoRow.weightSum, closeTo(1.0, 1e-12));
    });

    test('Bayer, 6x6 clustered-dot, and AM matrices are strict permutations', () {
      _expectStrictPermutation(OrderedThresholdMatrices.bayer2x2.ranks, 4);
      _expectStrictPermutation(OrderedThresholdMatrices.bayer4x4.ranks, 16);
      _expectStrictPermutation(OrderedThresholdMatrices.bayer8x8.ranks, 64);
      _expectStrictPermutation(OrderedThresholdMatrices.bayer16x16.ranks, 256);
      _expectStrictPermutation(
        OrderedThresholdMatrices.clusteredDot6x6.ranks,
        36,
      );

      for (final period in kSupportedAmPeriods) {
        final am0 = OrderedThresholdMatrices.amMatrix(
          period: period,
          is45Degrees: false,
        );
        final am45 = OrderedThresholdMatrices.amMatrix(
          period: period,
          is45Degrees: true,
        );
        _expectStrictPermutation(am0.ranks, period * period);
        _expectStrictPermutation(am45.ranks, period * period);
        // 45-degree diamond lattice must place primary dot centers at corners & center.
        final half = period ~/ 2;
        expect(am45.rankAt(0, 0), lessThan(period));
        expect(am45.rankAt(half, half), lessThan(period));
      }
    });

    test('64x64 blue noise table is 0..4095 permutation and matches generator', () {
      _expectStrictPermutation(kBlueNoise64x64, 4096);
      final regenerated = blue_noise_gen.generateBlueNoise64x64();
      expect(kBlueNoise64x64, equals(regenerated));
    });

    test('64x64 blue noise nearest-neighbor spacing beats 20 random permutations at 25% & 50%', () {
      const size = kBlueNoiseTableSize;
      const total = size * size;

      // 25% gray level (cutoff 1024/4096): measured blueNoise=1.416408, rand20 max=1.231280
      const cutoff25 = total ~/ 4;
      final bn25 = _toroidalAvgNearestNeighbor(kBlueNoise64x64, cutoff25, size);
      final sameSeed25 = _toroidalAvgNearestNeighbor(
        _randomPermutation(total, kBlueNoiseTableSeed),
        cutoff25,
        size,
      );
      final rand25 = <double>[
        for (var seed = 1; seed <= 20; seed++)
          _toroidalAvgNearestNeighbor(
            _randomPermutation(total, seed),
            cutoff25,
            size,
          ),
      ];
      final maxRand25 = rand25.reduce(math.max);
      expect(bn25, greaterThan(1.35));
      expect(bn25, greaterThan(sameSeed25 + 0.10));
      expect(bn25, greaterThan(maxRand25 + 0.10));

      // 50% gray level (cutoff 2048/4096): measured blueNoise=1.036608, rand20 max=1.031176
      const cutoff50 = total ~/ 2;
      final bn50 = _toroidalAvgNearestNeighbor(kBlueNoise64x64, cutoff50, size);
      final sameSeed50 = _toroidalAvgNearestNeighbor(
        _randomPermutation(total, kBlueNoiseTableSeed),
        cutoff50,
        size,
      );
      final rand50 = <double>[
        for (var seed = 1; seed <= 20; seed++)
          _toroidalAvgNearestNeighbor(
            _randomPermutation(total, seed),
            cutoff50,
            size,
          ),
      ];
      final maxRand50 = rand50.reduce(math.max);
      expect(bn50, greaterThan(1.034));
      expect(bn50, greaterThan(sameSeed50));
      expect(bn50, greaterThan(maxRand50 + 0.002));
    });
  });

  group('Quantization legality, luminance conservation, and determinism', () {
    final orderedAndAm = <DitherAlgorithm>[
      DitherAlgorithm.bayer2x2,
      DitherAlgorithm.bayer4x4,
      DitherAlgorithm.bayer8x8,
      DitherAlgorithm.bayer16x16,
      DitherAlgorithm.clusteredDot6x6,
      DitherAlgorithm.blueNoise64x64,
      DitherAlgorithm.amScreen,
    ];

    final errorDiffusionAlgos = DitherAlgorithm.values
        .where((a) => a.isErrorDiffusion)
        .toList(growable: false);

    test('multi-level ordered & AM dithering outputs only legal L gray levels', () {
      final src = _buildGoldenSyntheticImage(width: 96, height: 96);
      for (final algo in orderedAndAm) {
        for (final levels in <int>[2, 3, 4, 8, 16]) {
          final legal = _legalQuantizedValues(levels);
          final out = _run(
            src,
            ImageProcessingRecipe(
              enabled: true,
              grayscale: true,
              ditherAlgorithm: algo,
              ditherLevels: levels,
              amPeriod: 6,
              amAngle: AmScreenAngle.deg45,
            ),
          );
          final observed = <int>{};
          for (var i = 0; i < out.width * out.height; i++) {
            final p = i * 4;
            final v = out.rgba[p];
            expect(out.rgba[p + 1], v);
            expect(out.rgba[p + 2], v);
            observed.add(v);
            expect(
              legal,
              contains(v),
              reason: '$algo L=$levels emitted illegal gray $v',
            );
          }
          expect(
            observed.length,
            lessThanOrEqualTo(levels),
            reason: '$algo L=$levels exceeded level count',
          );
        }
      }
    });

    test('error diffusion conserves gradient brightness & enforces legal gray values', () {
      final gradient = _buildHorizontalGrayGradient(width: 256, height: 64);
      final inputMean = _meanLuma(gradient);
      final legal2 = _legalQuantizedValues(2);

      for (final algo in errorDiffusionAlgos) {
        final out = _run(
          gradient,
          ImageProcessingRecipe(
            enabled: true,
            grayscale: true,
            ditherAlgorithm: algo,
            ditherLevels: 2,
          ),
        );
        for (var i = 0; i < out.width * out.height; i++) {
          expect(legal2, contains(out.rgba[i * 4]));
        }
        final outMean = _meanLuma(out);
        final tolerance = algo == DitherAlgorithm.atkinson ? 14.0 : 2.5;
        expect(
          (outMean - inputMean).abs(),
          lessThanOrEqualTo(tolerance),
          reason: '$algo mean=$outMean vs inputMean=$inputMean',
        );
      }
    });

    test('errorStrength=0.0 disables neighbor error diffusion cleanly', () {
      final gradient = _buildHorizontalGrayGradient(width: 64, height: 32);
      final fsZero = _run(
        gradient,
        const ImageProcessingRecipe(
          enabled: true,
          grayscale: true,
          ditherAlgorithm: DitherAlgorithm.floydSteinberg,
          ditherLevels: 2,
          errorStrength: 0.0,
        ),
      );
      final jarvisZero = _run(
        gradient,
        const ImageProcessingRecipe(
          enabled: true,
          grayscale: true,
          ditherAlgorithm: DitherAlgorithm.jarvis,
          ditherLevels: 2,
          errorStrength: 0.0,
        ),
      );
      expect(fsZero.rgba, equals(jarvisZero.rgba));
    });

    test('AM 0/45 degree screens and 64x64 blue noise match gradient white-dot ratio', () {
      final gradient = _buildHorizontalGrayGradient(width: 256, height: 64);
      final expectedRatio = _meanLuma(gradient) / 255.0;

      for (final period in kSupportedAmPeriods) {
        for (final angle in AmScreenAngle.values) {
          final out = _run(
            gradient,
            ImageProcessingRecipe(
              enabled: true,
              grayscale: true,
              ditherAlgorithm: DitherAlgorithm.amScreen,
              ditherLevels: 2,
              amPeriod: period,
              amAngle: angle,
            ),
          );
          final actualRatio = _whiteRatio(out);
          expect(
            (actualRatio - expectedRatio).abs(),
            lessThanOrEqualTo(0.02),
            reason:
                'AM period=$period angle=${angle.degrees}: ratio=$actualRatio vs $expectedRatio',
          );
        }
      }

      final bnOut = _run(
        gradient,
        const ImageProcessingRecipe(
          enabled: true,
          grayscale: true,
          ditherAlgorithm: DitherAlgorithm.blueNoise64x64,
          ditherLevels: 2,
        ),
      );
      final bnRatio = _whiteRatio(bnOut);
      expect((bnRatio - expectedRatio).abs(), lessThanOrEqualTo(0.015));
    });

    test('all algorithms are deterministic across grayscale and color paths', () {
      final sampleGray = _buildGoldenSyntheticImage(width: 128, height: 128);
      final sampleColor = _buildGoldenSyntheticImage(width: 64, height: 64);

      for (final algo in DitherAlgorithm.values) {
        final grayRecipe = ImageProcessingRecipe(
          enabled: true,
          grayscale: true,
          ditherAlgorithm: algo,
          ditherLevels: 4,
          amPeriod: 8,
          amAngle: AmScreenAngle.deg45,
        );
        final r1 = _run(sampleGray, grayRecipe);
        final r2 = _run(sampleGray, grayRecipe);
        expect(r1.rgba, equals(r2.rgba), reason: '$algo grayscale not deterministic');

        final colorRecipe = grayRecipe.copyWith(grayscale: false);
        final c1 = _run(sampleColor, colorRecipe);
        final c2 = _run(sampleColor, colorRecipe);
        expect(c1.rgba, equals(c2.rgba), reason: '$algo color not deterministic');
      }
    });
  });
}
