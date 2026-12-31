import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/image_processing/halftone_matrices.dart';
import 'package:venera/foundation/image_processing/logical_page.dart';
import 'package:venera/foundation/image_processing/pixel_kernel.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';

ImageRgbaData _buildFixedRegressionInput() {
  const w = 80;
  const h = 80;
  final rgba = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = (y * w + x) * 4;
      final r = ((x * 255) ~/ (w - 1) + ((y % 7) * 9)) % 256;
      final g = ((y * 255) ~/ (h - 1) + ((x % 5) * 13)) % 256;
      final b = ((((x + y) * 255) ~/ (w + h - 2)) + ((x ^ y) & 31)) % 256;
      rgba[p] = r;
      rgba[p + 1] = g;
      rgba[p + 2] = b;
      rgba[p + 3] = 255;
    }
  }
  return ImageRgbaData(rgba: rgba, width: w, height: h);
}

ImageRgbaData _buildSaturatedColorPatchImage() {
  // 8x2 image covering pure RGB, CMY, warm skin, and gray pixels.
  const pixels = <List<int>>[
    [240, 20, 20, 255], // R
    [20, 220, 30, 255], // G
    [20, 40, 240, 255], // B
    [20, 220, 235, 255], // C
    [235, 20, 210, 255], // M
    [248, 224, 20, 255], // Y
    [236, 184, 148, 255], // Skin warm
    [128, 128, 128, 255], // Neutral gray
  ];
  final rgba = Uint8List(8 * 2 * 4);
  for (var y = 0; y < 2; y++) {
    for (var x = 0; x < 8; x++) {
      final p = (y * 8 + x) * 4;
      final c = pixels[x];
      rgba[p] = c[0];
      rgba[p + 1] = c[1];
      rgba[p + 2] = c[2];
      rgba[p + 3] = c[3];
    }
  }
  return ImageRgbaData(rgba: rgba, width: 8, height: 2);
}

void main() {
  group('Stage 2A fixed regression baseline for built-in presets', () {
    test('all 4 presets preserve exact toPixelJson, cacheKey, and output RGBA SHA-256', () {
      final input = _buildFixedRegressionInput();
      expect(input.rgba.length, 25600);
      expect(
        sha256.convert(input.rgba).toString(),
        '068773575f3f4258ae6a820c7c52211722c3635a17572b3b5aebc66e5aa818c3',
      );
      expect(kImageProcessingAlgorithmVersion, 2);

      const cropRect = NormalizedCropRect(
        left: 0.0625,
        top: 0.1,
        right: 0.9375,
        bottom: 0.9,
      );
      const targetWidth = 48;

      final expected = <String, ({
        ImageProcessingRecipe recipe,
        String toPixelJson,
        String cacheKey,
        int width,
        int height,
        String outSha256,
      })>{
        'passthrough': (
          recipe: ImageProcessingRecipe.passthrough,
          toPixelJson:
              '{"enabled":false,"grayscale":true,"enableBrightnessContrast":true,"brightness":0.0,"contrast":1.0,"enableGamma":true,"gamma":1.0,"enableLevels":false,"blackPoint":0.0,"whitePoint":1.0,"midtoneCurve":0.0,"enableThreshold":false,"threshold":128,"ditherAlgorithm":"none","ditherLevels":2,"errorStrength":1.0,"amPeriod":8,"amAngle":"0"}',
          cacheKey: '56b2cf4ad13d6c25',
          width: 70,
          height: 64,
          outSha256:
              'd108e239c702c8cc6dbc97034d9638772c5558ef1a768410c041fa690f910559',
        ),
        'presetEinkCrispBw': (
          recipe: ImageProcessingRecipe.presetEinkCrispBw,
          toPixelJson:
              '{"enabled":true,"grayscale":true,"enableBrightnessContrast":true,"brightness":0.02,"contrast":1.2,"enableGamma":true,"gamma":0.92,"enableLevels":true,"blackPoint":0.04,"whitePoint":0.95,"midtoneCurve":0.05,"enableThreshold":false,"threshold":128,"ditherAlgorithm":"floyd_steinberg","ditherLevels":2,"errorStrength":1.0,"amPeriod":8,"amAngle":"0"}',
          cacheKey: '35e54faa404895ee',
          width: 48,
          height: 44,
          outSha256:
              '367035cbef3690a2eb1459d3a88fc6a9636b319408a0d6714559f4883fb8e5cf',
        ),
        'presetEinkGray16': (
          recipe: ImageProcessingRecipe.presetEinkGray16,
          toPixelJson:
              '{"enabled":true,"grayscale":true,"enableBrightnessContrast":true,"brightness":0.0,"contrast":1.15,"enableGamma":true,"gamma":0.9,"enableLevels":true,"blackPoint":0.03,"whitePoint":0.96,"midtoneCurve":0.0,"enableThreshold":false,"threshold":128,"ditherAlgorithm":"floyd_steinberg","ditherLevels":16,"errorStrength":1.0,"amPeriod":8,"amAngle":"0"}',
          cacheKey: '4a0c61ff3e70dc29',
          width: 48,
          height: 44,
          outSha256:
              '6a5deffa5ef0a2c906363ca5e0b9af6e76e38a430d9b5a48d48f25b69ead1021',
        ),
        'presetMangaHighContrast': (
          recipe: ImageProcessingRecipe.presetMangaHighContrast,
          toPixelJson:
              '{"enabled":true,"grayscale":true,"enableBrightnessContrast":true,"brightness":0.0,"contrast":1.35,"enableGamma":true,"gamma":0.95,"enableLevels":true,"blackPoint":0.08,"whitePoint":0.92,"midtoneCurve":0.0,"enableThreshold":false,"threshold":128,"ditherAlgorithm":"none","ditherLevels":2,"errorStrength":1.0,"amPeriod":8,"amAngle":"0"}',
          cacheKey: 'a05475b91ba632a2',
          width: 64,
          height: 59,
          outSha256:
              '3d0918444e2de6ebe856e79db16e8147f4fcd6beaf6a0fd8011212db580dfafd',
        ),
      };

      for (final entry in expected.entries) {
        final spec = entry.value;
        expect(
          jsonEncode(spec.recipe.toPixelJson()),
          spec.toPixelJson,
          reason: '${entry.key} toPixelJson changed',
        );
        expect(spec.recipe.cacheKey, spec.cacheKey, reason: entry.key);
        final out = processRgbaSync(
          PixelKernelRequest(
            rgba: input.rgba,
            width: input.width,
            height: input.height,
            recipe: spec.recipe,
            cropRect: cropRect,
            targetWidth: targetWidth,
          ),
        );
        expect(out.width, spec.width, reason: entry.key);
        expect(out.height, spec.height, reason: entry.key);
        expect(
          sha256.convert(out.rgba).toString(),
          spec.outSha256,
          reason: '${entry.key} output RGBA SHA-256 changed',
        );
      }
    });
  });

  group('Stage 2A GrayscaleMode compatibility, kernel formulas & color protection', () {
    test('legacy JSON missing or unknown grayscaleMode defaults to bt601', () {
      final missing = ImageProcessingRecipe.fromJson(<String, dynamic>{
        'enabled': true,
        'grayscale': true,
      });
      expect(missing.grayscaleMode, GrayscaleMode.bt601);
      expect(missing.toPixelJson().containsKey('grayscaleMode'), isFalse);

      final unknown = ImageProcessingRecipe.fromJson(<String, dynamic>{
        'enabled': true,
        'grayscale': true,
        'grayscaleMode': 'future_experimental_mode',
      });
      expect(unknown.grayscaleMode, GrayscaleMode.bt601);
    });

    test('4 GrayscaleModes match formulas, differ visibly on RGB/CMY/skin, and yield 4 distinct cacheKeys', () {
      final src = _buildSaturatedColorPatchImage();
      final outputs = <GrayscaleMode, ImageRgbaData>{};
      final keys = <String>{};

      for (final mode in GrayscaleMode.values) {
        final recipe = ImageProcessingRecipe(
          enabled: true,
          grayscale: true,
          grayscaleMode: mode,
          ditherAlgorithm: DitherAlgorithm.none,
        );
        keys.add(recipe.cacheKey);
        final out = processRgbaSync(
          PixelKernelRequest(
            rgba: src.rgba,
            width: src.width,
            height: src.height,
            recipe: recipe,
          ),
        );
        outputs[mode] = out;

        // Verify grayscale invariants & expected luminance values on pixel 0..6.
        for (var x = 0; x < 8; x++) {
          final p = x * 4;
          final r = src.rgba[p];
          final g = src.rgba[p + 1];
          final b = src.rgba[p + 2];
          final expectedFloat = switch (mode) {
            GrayscaleMode.bt601 => 0.299 * r + 0.587 * g + 0.114 * b,
            GrayscaleMode.bt709 => 0.2126 * r + 0.7152 * g + 0.0722 * b,
            GrayscaleMode.maxChannel =>
              [r, g, b].reduce((a, c) => a > c ? a : c).toDouble(),
            GrayscaleMode.minChannel =>
              [r, g, b].reduce((a, c) => a < c ? a : c).toDouble(),
          };
          final expectedByte = expectedFloat.round().clamp(0, 255);
          expect(out.rgba[p], expectedByte, reason: '$mode px=$x');
          expect(out.rgba[p + 1], expectedByte);
          expect(out.rgba[p + 2], expectedByte);
        }
      }

      expect(keys.length, 4);
      final outputHashes = outputs.values
          .map((d) => sha256.convert(d.rgba).toString())
          .toSet();
      expect(outputHashes.length, 4);
    });

    test('color path (grayscale == false) ignores grayscaleMode in execution & cacheKey while preserving config', () {
      final src = _buildSaturatedColorPatchImage();
      final baseline = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: const ImageProcessingRecipe(
            enabled: true,
            grayscale: false,
            grayscaleMode: GrayscaleMode.bt601,
            contrast: 1.15,
            ditherAlgorithm: DitherAlgorithm.bayer4x4,
            ditherLevels: 4,
          ),
        ),
      );
      final baselineRecipe = const ImageProcessingRecipe(
        enabled: true,
        grayscale: false,
        grayscaleMode: GrayscaleMode.bt601,
        contrast: 1.15,
        ditherAlgorithm: DitherAlgorithm.bayer4x4,
        ditherLevels: 4,
      );

      for (final mode in GrayscaleMode.values) {
        final recipe = baselineRecipe.copyWith(grayscaleMode: mode);
        expect(recipe.toPixelJson().containsKey('grayscaleMode'), isFalse);
        expect(recipe.cacheKey, equals(baselineRecipe.cacheKey));

        final roundtrip = ImageProcessingRecipe.fromJson(recipe.toJson());
        expect(roundtrip.grayscaleMode, mode);
        expect(roundtrip.grayscale, isFalse);

        final out = processRgbaSync(
          PixelKernelRequest(
            rgba: src.rgba,
            width: src.width,
            height: src.height,
            recipe: recipe,
          ),
        );
        expect(out.rgba, equals(baseline.rgba), reason: '$mode altered color output');
      }

      // Color recipe with only non-default grayscaleMode still reports hasPixelChanges == false.
      const pureNoOpColor = ImageProcessingRecipe(
        enabled: true,
        grayscale: false,
        grayscaleMode: GrayscaleMode.maxChannel,
      );
      expect(pureNoOpColor.hasPixelChanges, isFalse);
    });
  });

  group('Stage 2A toPixelJson / toJson / normalized threshold isolation', () {
    test('inactive threshold under dithering folds in cacheKey while toJson preserves user config', () {
      final src = _buildFixedRegressionInput();
      final legacyDirtyJson = <String, dynamic>{
        'enabled': true,
        'grayscale': true,
        'ditherAlgorithm': 'floyd_steinberg',
        'ditherLevels': 2,
        'enableThreshold': true,
        'threshold': 200,
      };
      final dirty = ImageProcessingRecipe.fromJson(legacyDirtyJson);
      const clean = ImageProcessingRecipe(
        enabled: true,
        grayscale: true,
        ditherAlgorithm: DitherAlgorithm.floydSteinberg,
        ditherLevels: 2,
        enableThreshold: false,
        threshold: 128,
      );

      // Config serialization & normalized() retain user fields.
      expect(dirty.enableThreshold, isTrue);
      expect(dirty.threshold, 200);
      final roundtrip = ImageProcessingRecipe.fromJson(dirty.toJson());
      expect(roundtrip.enableThreshold, isTrue);
      expect(roundtrip.threshold, 200);

      // Cache identity folds inactive threshold fields cleanly.
      expect(dirty.toPixelJson()['enableThreshold'], isFalse);
      expect(dirty.toPixelJson()['threshold'], 128);
      expect(dirty.cacheKey, equals(clean.cacheKey));

      final dirtyOut = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: dirty,
        ),
      );
      final cleanOut = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: clean,
        ),
      );
      expect(dirtyOut.rgba, equals(cleanOut.rgba));
    });

    test('disabled threshold under ditherAlgorithm==none shares cacheKey while preserving threshold slider value', () {
      final src = _buildFixedRegressionInput();
      const t50 = ImageProcessingRecipe(
        enabled: true,
        grayscale: true,
        ditherAlgorithm: DitherAlgorithm.none,
        enableThreshold: false,
        threshold: 50,
      );
      const t210 = ImageProcessingRecipe(
        enabled: true,
        grayscale: true,
        ditherAlgorithm: DitherAlgorithm.none,
        enableThreshold: false,
        threshold: 210,
      );

      expect(t50.cacheKey, equals(t210.cacheKey));
      expect(ImageProcessingRecipe.fromJson(t50.toJson()).threshold, 50);
      expect(ImageProcessingRecipe.fromJson(t210.toJson()).threshold, 210);

      final out50 = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: t50,
        ),
      );
      final out210 = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: t210,
        ),
      );
      expect(out50.rgba, equals(out210.rgba));

      // Once enabled under ditherAlgorithm==none, threshold affects both pixels and cacheKey.
      final active50 = t50.copyWith(enableThreshold: true);
      final active210 = t210.copyWith(enableThreshold: true);
      expect(active50.cacheKey, isNot(equals(active210.cacheKey)));
      final aOut50 = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: active50,
        ),
      );
      final aOut210 = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: active210,
        ),
      );
      expect(aOut50.rgba, isNot(equals(aOut210.rgba)));
    });
  });

  group('Stage 2A kernel parameter scope & execution isolation', () {
    test('errorStrength affects only error-diffusion algorithms and leaves ordered/AM/none untouched', () {
      final src = _buildFixedRegressionInput();

      final edFull = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: const ImageProcessingRecipe(
            enabled: true,
            grayscale: true,
            ditherAlgorithm: DitherAlgorithm.floydSteinberg,
            errorStrength: 1.0,
          ),
        ),
      );
      final edHalf = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: const ImageProcessingRecipe(
            enabled: true,
            grayscale: true,
            ditherAlgorithm: DitherAlgorithm.floydSteinberg,
            errorStrength: 0.35,
          ),
        ),
      );
      expect(edFull.rgba, isNot(equals(edHalf.rgba)));

      for (final nonEd in <DitherAlgorithm>[
        DitherAlgorithm.bayer8x8,
        DitherAlgorithm.blueNoise64x64,
        DitherAlgorithm.amScreen,
        DitherAlgorithm.none,
      ]) {
        final a = processRgbaSync(
          PixelKernelRequest(
            rgba: src.rgba,
            width: src.width,
            height: src.height,
            recipe: ImageProcessingRecipe(
              enabled: true,
              grayscale: true,
              ditherAlgorithm: nonEd,
              errorStrength: 1.0,
            ),
          ),
        );
        final b = processRgbaSync(
          PixelKernelRequest(
            rgba: src.rgba,
            width: src.width,
            height: src.height,
            recipe: ImageProcessingRecipe(
              enabled: true,
              grayscale: true,
              ditherAlgorithm: nonEd,
              errorStrength: 0.0,
            ),
          ),
        );
        expect(a.rgba, equals(b.rgba), reason: '$nonEd should ignore errorStrength');
      }
    });

    test('amPeriod (snapped) and amAngle affect only amScreen and leave all other algorithms untouched', () {
      final src = _buildFixedRegressionInput();

      // amPeriod=11 snaps to 12 cleanly.
      const am11 = ImageProcessingRecipe(
        enabled: true,
        grayscale: true,
        ditherAlgorithm: DitherAlgorithm.amScreen,
        amPeriod: 11,
        amAngle: AmScreenAngle.deg0,
      );
      expect(am11.normalized().amPeriod, 12);
      expect(OrderedThresholdMatrices.snapAmPeriod(11), 12);

      final amP4Deg0 = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: const ImageProcessingRecipe(
            enabled: true,
            grayscale: true,
            ditherAlgorithm: DitherAlgorithm.amScreen,
            amPeriod: 4,
            amAngle: AmScreenAngle.deg0,
          ),
        ),
      );
      final amP12Deg0 = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: am11,
        ),
      );
      final amP12Deg45 = processRgbaSync(
        PixelKernelRequest(
          rgba: src.rgba,
          width: src.width,
          height: src.height,
          recipe: am11.copyWith(amAngle: AmScreenAngle.deg45),
        ),
      );
      expect(amP4Deg0.rgba, isNot(equals(amP12Deg0.rgba)));
      expect(amP12Deg0.rgba, isNot(equals(amP12Deg45.rgba)));

      for (final nonAm in <DitherAlgorithm>[
        DitherAlgorithm.floydSteinberg,
        DitherAlgorithm.atkinson,
        DitherAlgorithm.bayer8x8,
        DitherAlgorithm.clusteredDot6x6,
        DitherAlgorithm.none,
      ]) {
        final a = processRgbaSync(
          PixelKernelRequest(
            rgba: src.rgba,
            width: src.width,
            height: src.height,
            recipe: ImageProcessingRecipe(
              enabled: true,
              grayscale: true,
              ditherAlgorithm: nonAm,
              amPeriod: 4,
              amAngle: AmScreenAngle.deg0,
            ),
          ),
        );
        final b = processRgbaSync(
          PixelKernelRequest(
            rgba: src.rgba,
            width: src.width,
            height: src.height,
            recipe: ImageProcessingRecipe(
              enabled: true,
              grayscale: true,
              ditherAlgorithm: nonAm,
              amPeriod: 12,
              amAngle: AmScreenAngle.deg45,
            ),
          ),
        );
        expect(a.rgba, equals(b.rgba), reason: '$nonAm should ignore amPeriod/amAngle');
      }
    });
  });
}
