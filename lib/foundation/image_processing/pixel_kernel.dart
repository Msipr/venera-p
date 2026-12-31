import 'dart:math' as math;
import 'dart:typed_data';

import 'display_fit.dart';
import 'halftone_matrices.dart';
import 'logical_page.dart';
import 'processing_recipe.dart';

/// Raw decoded RGBA8888 pixel buffer.
class ImageRgbaData {
  const ImageRgbaData({
    required this.rgba,
    required this.width,
    required this.height,
  });

  final Uint8List rgba;
  final int width;
  final int height;

  bool get isValid =>
      width > 0 && height > 0 && rgba.length == width * height * 4;
}

/// Request payload passed to [processRgbaSync] (Isolate.run safe).
class PixelKernelRequest {
  const PixelKernelRequest({
    required this.rgba,
    required this.width,
    required this.height,
    required this.recipe,
    this.cropRect,
    this.targetWidth,
    this.targetBox,
  });

  final Uint8List rgba;
  final int width;
  final int height;
  final ImageProcessingRecipe recipe;
  final NormalizedCropRect? cropRect;
  final int? targetWidth;
  final DisplayTargetBox? targetBox;
}

/// Pure-Dart crop helper for RGBA8888 buffers.
ImageRgbaData cropRgbaData(ImageRgbaData source, NormalizedCropRect? cropRect) {
  if (!source.isValid) {
    throw ArgumentError('Invalid RGBA source buffer (${source.width}x${source.height}, len=${source.rgba.length})');
  }
  if (cropRect == null || !cropRect.isValid || cropRect.isFullImage) {
    return source;
  }

  final x0 = (cropRect.left * source.width).floor().clamp(0, source.width - 1);
  final y0 = (cropRect.top * source.height).floor().clamp(0, source.height - 1);
  final x1 = (cropRect.right * source.width).ceil().clamp(x0 + 1, source.width);
  final y1 = (cropRect.bottom * source.height).ceil().clamp(y0 + 1, source.height);

  final cropW = x1 - x0;
  final cropH = y1 - y0;
  final out = Uint8List(cropW * cropH * 4);
  final srcRowStride = source.width * 4;
  final dstRowStride = cropW * 4;

  for (int row = 0; row < cropH; row++) {
    final srcOffset = (y0 + row) * srcRowStride + x0 * 4;
    final dstOffset = row * dstRowStride;
    out.setRange(dstOffset, dstOffset + dstRowStride, source.rgba, srcOffset);
  }
  return ImageRgbaData(rgba: out, width: cropW, height: cropH);
}

/// Downscales [source] proportionally to [targetWidth] using area averaging.
/// Never upscales: if [targetWidth] <= 0 or >= `source.width`, returns [source].
ImageRgbaData downscaleRgbaToWidth(ImageRgbaData source, int targetWidth) {
  if (!source.isValid) {
    throw ArgumentError('Invalid RGBA source buffer (${source.width}x${source.height}, len=${source.rgba.length})');
  }
  if (targetWidth <= 0 || targetWidth >= source.width) {
    return source;
  }
  final dstH = math.max(1, (source.height * targetWidth / source.width).round());
  return downscaleRgbaToSize(source, targetWidth, dstH);
}

/// Downscales [source] to exact [dstWidth] × [dstHeight] using area averaging.
/// Never upscales: returns [source] if dimensions do not shrink below [source].
ImageRgbaData downscaleRgbaToSize(
  ImageRgbaData source,
  int dstWidth,
  int dstHeight,
) {
  if (!source.isValid) {
    throw ArgumentError('Invalid RGBA source buffer (${source.width}x${source.height}, len=${source.rgba.length})');
  }
  final srcW = source.width;
  final srcH = source.height;
  if (dstWidth <= 0 ||
      dstHeight <= 0 ||
      (dstWidth >= srcW && dstHeight >= srcH)) {
    return source;
  }
  final dstW = dstWidth.clamp(1, srcW);
  final dstH = dstHeight.clamp(1, srcH);
  final out = Uint8List(dstW * dstH * 4);
  final src = source.rgba;

  final scaleX = srcW / dstW;
  final scaleY = srcH / dstH;

  for (var dy = 0; dy < dstH; dy++) {
    final syStart = dy * scaleY;
    final syEnd = (dy + 1) * scaleY;
    final y0 = syStart.floor().clamp(0, srcH - 1);
    final y1 = (syEnd.ceil() - 1).clamp(y0, srcH - 1);

    for (var dx = 0; dx < dstW; dx++) {
      final sxStart = dx * scaleX;
      final sxEnd = (dx + 1) * scaleX;
      final x0 = sxStart.floor().clamp(0, srcW - 1);
      final x1 = (sxEnd.ceil() - 1).clamp(x0, srcW - 1);

      var rSum = 0.0;
      var gSum = 0.0;
      var bSum = 0.0;
      var aSum = 0.0;
      var weightSum = 0.0;

      for (var sy = y0; sy <= y1; sy++) {
        final wy = math.min(syEnd, sy + 1.0) - math.max(syStart, sy.toDouble());
        if (wy <= 0) continue;
        final rowOffset = sy * srcW * 4;
        for (var sx = x0; sx <= x1; sx++) {
          final wx =
              math.min(sxEnd, sx + 1.0) - math.max(sxStart, sx.toDouble());
          if (wx <= 0) continue;
          final w = wx * wy;
          final sp = rowOffset + sx * 4;
          rSum += src[sp] * w;
          gSum += src[sp + 1] * w;
          bSum += src[sp + 2] * w;
          aSum += src[sp + 3] * w;
          weightSum += w;
        }
      }

      final dp = (dy * dstW + dx) * 4;
      if (weightSum > 0) {
        final inv = 1.0 / weightSum;
        out[dp] = (rSum * inv).round().clamp(0, 255);
        out[dp + 1] = (gSum * inv).round().clamp(0, 255);
        out[dp + 2] = (bSum * inv).round().clamp(0, 255);
        out[dp + 3] = (aSum * inv).round().clamp(0, 255);
      }
    }
  }
  return ImageRgbaData(rgba: out, width: dstW, height: dstH);
}

/// Builds a 256-entry tonal lookup table from [recipe].
Uint8List buildToneLut(ImageProcessingRecipe recipe) {
  final r = recipe.normalized();
  final lut = Uint8List(256);

  final applyBC = r.enableBrightnessContrast &&
      (r.brightness.abs() > 1e-4 || (r.contrast - 1.0).abs() > 1e-4);
  final applyLevels = r.enableLevels &&
      (r.blackPoint > 1e-4 ||
          (1.0 - r.whitePoint) > 1e-4 ||
          r.midtoneCurve.abs() > 1e-4);
  final applyGamma = r.enableGamma && (r.gamma - 1.0).abs() > 1e-4;

  final invLevelSpan =
      applyLevels ? 1.0 / math.max(0.05, r.whitePoint - r.blackPoint) : 1.0;
  final curvePower = applyLevels ? math.exp(-r.midtoneCurve * 1.1) : 1.0;
  final gammaPower = applyGamma ? (1.0 / r.gamma) : 1.0;

  for (int i = 0; i < 256; i++) {
    double v = i / 255.0;
    if (applyBC) {
      v = (v - 0.5) * r.contrast + 0.5 + r.brightness;
      if (v < 0.0) v = 0.0;
      if (v > 1.0) v = 1.0;
    }
    if (applyLevels) {
      v = (v - r.blackPoint) * invLevelSpan;
      if (v < 0.0) v = 0.0;
      if (v > 1.0) v = 1.0;
      if (r.midtoneCurve.abs() > 1e-4 && v > 0.0 && v < 1.0) {
        v = math.pow(v, curvePower).toDouble();
      }
    }
    if (applyGamma && v > 0.0 && v < 1.0) {
      v = math.pow(v, gammaPower).toDouble();
    }
    lut[i] = (v * 255.0).round().clamp(0, 255);
  }
  return lut;
}

/// Pure-Dart synchronous RGBA image processor suitable for `Isolate.run`.
ImageRgbaData processRgbaSync(
  PixelKernelRequest request, {
  bool Function()? isCancelled,
}) {
  final source = ImageRgbaData(
    rgba: request.rgba,
    width: request.width,
    height: request.height,
  );
  final cropped = cropRgbaData(source, request.cropRect);
  final recipe = request.recipe.normalized();
  final effectiveTargetBox = normalizeEffectiveTargetBox(
    request.targetBox,
    recipe,
  );
  final ImageRgbaData working;
  if (effectiveTargetBox != null) {
    final fit = computeDisplayFitSize(
      srcWidth: cropped.width,
      srcHeight: cropped.height,
      maxWidth: effectiveTargetBox.maxWidth,
      maxHeight: effectiveTargetBox.maxHeight,
      maxPixels: kReaderDecodeMaxImagePixels,
    );
    working = (fit.width < cropped.width || fit.height < cropped.height)
        ? downscaleRgbaToSize(cropped, fit.width, fit.height)
        : cropped;
  } else {
    final effectiveTargetWidth = normalizeEffectiveTargetWidth(
      request.targetWidth,
      recipe,
    );
    working = (effectiveTargetWidth != null &&
            effectiveTargetWidth > 0 &&
            effectiveTargetWidth < cropped.width)
        ? downscaleRgbaToWidth(cropped, effectiveTargetWidth)
        : cropped;
  }
  if (!recipe.enabled || !recipe.hasPixelChanges) {
    // Return cropped/working buffer (copy if untouched and crop/scale was a no-op).
    if (identical(working.rgba, request.rgba)) {
      return ImageRgbaData(
        rgba: Uint8List.fromList(working.rgba),
        width: working.width,
        height: working.height,
      );
    }
    return working;
  }

  final w = working.width;
  final h = working.height;
  final totalPixels = w * h;
  final out = Uint8List(totalPixels * 4);
  final src = working.rgba;
  final lut = buildToneLut(recipe);

  final effectiveDither = recipe.ditherAlgorithm;

  if (recipe.grayscale) {
    final lumaBuf = Float32List(totalPixels);
    final grayscaleMode = recipe.grayscaleMode;
    for (int i = 0; i < totalPixels; i++) {
      if ((i & 0x3FFF) == 0 && isCancelled != null && isCancelled()) {
        throw const ProcessingCancelledException();
      }
      final p = i * 4;
      final r = lut[src[p]];
      final g = lut[src[p + 1]];
      final b = lut[src[p + 2]];
      lumaBuf[i] = switch (grayscaleMode) {
        GrayscaleMode.bt601 => 0.299 * r + 0.587 * g + 0.114 * b,
        GrayscaleMode.bt709 => 0.2126 * r + 0.7152 * g + 0.0722 * b,
        GrayscaleMode.maxChannel => math.max(r, math.max(g, b)).toDouble(),
        GrayscaleMode.minChannel => math.min(r, math.min(g, b)).toDouble(),
      };
      out[p + 3] = src[p + 3];
    }

    if (effectiveDither != DitherAlgorithm.none) {
      _applyDitherGrayInPlace(
        lumaBuf,
        w,
        h,
        recipe: recipe,
        isCancelled: isCancelled,
      );
      for (int i = 0; i < totalPixels; i++) {
        final v = lumaBuf[i].round().clamp(0, 255);
        final p = i * 4;
        out[p] = v;
        out[p + 1] = v;
        out[p + 2] = v;
      }
    } else if (recipe.enableThreshold) {
      final thresh = recipe.threshold;
      for (int i = 0; i < totalPixels; i++) {
        final v = lumaBuf[i] >= thresh ? 255 : 0;
        final p = i * 4;
        out[p] = v;
        out[p + 1] = v;
        out[p + 2] = v;
      }
    } else {
      for (int i = 0; i < totalPixels; i++) {
        final v = lumaBuf[i].round().clamp(0, 255);
        final p = i * 4;
        out[p] = v;
        out[p + 1] = v;
        out[p + 2] = v;
      }
    }
    return ImageRgbaData(rgba: out, width: w, height: h);
  }

  // Color path
  if (effectiveDither != DitherAlgorithm.none) {
    final rBuf = Float32List(totalPixels);
    final gBuf = Float32List(totalPixels);
    final bBuf = Float32List(totalPixels);
    for (int i = 0; i < totalPixels; i++) {
      final p = i * 4;
      rBuf[i] = lut[src[p]].toDouble();
      gBuf[i] = lut[src[p + 1]].toDouble();
      bBuf[i] = lut[src[p + 2]].toDouble();
      out[p + 3] = src[p + 3];
    }
    for (final buf in <Float32List>[rBuf, gBuf, bBuf]) {
      _applyDitherGrayInPlace(
        buf,
        w,
        h,
        recipe: recipe,
        isCancelled: isCancelled,
      );
    }
    for (int i = 0; i < totalPixels; i++) {
      final p = i * 4;
      out[p] = rBuf[i].round().clamp(0, 255);
      out[p + 1] = gBuf[i].round().clamp(0, 255);
      out[p + 2] = bBuf[i].round().clamp(0, 255);
    }
  } else if (recipe.enableThreshold) {
    final thresh = recipe.threshold;
    for (int i = 0; i < totalPixels; i++) {
      final p = i * 4;
      out[p] = lut[src[p]] >= thresh ? 255 : 0;
      out[p + 1] = lut[src[p + 1]] >= thresh ? 255 : 0;
      out[p + 2] = lut[src[p + 2]] >= thresh ? 255 : 0;
      out[p + 3] = src[p + 3];
    }
  } else {
    for (int i = 0; i < totalPixels; i++) {
      final p = i * 4;
      out[p] = lut[src[p]];
      out[p + 1] = lut[src[p + 1]];
      out[p + 2] = lut[src[p + 2]];
      out[p + 3] = src[p + 3];
    }
  }
  return ImageRgbaData(rgba: out, width: w, height: h);
}

void _applyDitherGrayInPlace(
  Float32List buf,
  int w,
  int h, {
  required ImageProcessingRecipe recipe,
  bool Function()? isCancelled,
}) {
  final algorithm = recipe.ditherAlgorithm;
  if (algorithm.isErrorDiffusion) {
    _applyErrorDiffusionGrayInPlace(
      buf,
      w,
      h,
      algorithm: algorithm,
      levels: recipe.ditherLevels,
      errorStrength: recipe.errorStrength,
      isCancelled: isCancelled,
    );
    return;
  }
  if (algorithm != DitherAlgorithm.none) {
    _applyOrderedMatrixGrayInPlace(
      buf,
      w,
      h,
      matrix: _resolveThresholdMatrix(recipe),
      levels: recipe.ditherLevels,
      isCancelled: isCancelled,
    );
  }
}

OrderedThresholdMatrix _resolveThresholdMatrix(ImageProcessingRecipe recipe) {
  return switch (recipe.ditherAlgorithm) {
    DitherAlgorithm.bayer2x2 => OrderedThresholdMatrices.bayer2x2,
    DitherAlgorithm.bayer4x4 => OrderedThresholdMatrices.bayer4x4,
    DitherAlgorithm.bayer8x8 => OrderedThresholdMatrices.bayer8x8,
    DitherAlgorithm.bayer16x16 => OrderedThresholdMatrices.bayer16x16,
    DitherAlgorithm.clusteredDot6x6 => OrderedThresholdMatrices.clusteredDot6x6,
    DitherAlgorithm.blueNoise64x64 => OrderedThresholdMatrices.blueNoise64x64,
    DitherAlgorithm.amScreen => OrderedThresholdMatrices.amMatrix(
      period: recipe.amPeriod,
      is45Degrees: recipe.amAngle == AmScreenAngle.deg45,
    ),
    _ => OrderedThresholdMatrices.bayer4x4,
  };
}

void _applyErrorDiffusionGrayInPlace(
  Float32List buf,
  int w,
  int h, {
  required DitherAlgorithm algorithm,
  required int levels,
  required double errorStrength,
  bool Function()? isCancelled,
}) {
  if (algorithm == DitherAlgorithm.floydSteinberg) {
    _floydSteinbergGrayInPlace(
      buf,
      w,
      h,
      levels: levels,
      errorStrength: errorStrength,
      isCancelled: isCancelled,
    );
    return;
  }
  final kernel = switch (algorithm) {
    DitherAlgorithm.atkinson => ErrorDiffusionKernels.atkinson,
    DitherAlgorithm.sierraLite => ErrorDiffusionKernels.sierraLite,
    DitherAlgorithm.burkes => ErrorDiffusionKernels.burkes,
    DitherAlgorithm.stucki => ErrorDiffusionKernels.stucki,
    DitherAlgorithm.jarvis => ErrorDiffusionKernels.jarvis,
    DitherAlgorithm.sierra => ErrorDiffusionKernels.sierra,
    DitherAlgorithm.sierraTwoRow => ErrorDiffusionKernels.sierraTwoRow,
    _ => ErrorDiffusionKernels.floydSteinberg,
  };
  _genericErrorDiffusionGrayInPlace(
    buf,
    w,
    h,
    kernel: kernel,
    levels: levels,
    errorStrength: errorStrength,
    isCancelled: isCancelled,
  );
}

void _floydSteinbergGrayInPlace(
  Float32List buf,
  int w,
  int h, {
  required int levels,
  required double errorStrength,
  bool Function()? isCancelled,
}) {
  final safeLevels = levels.clamp(2, 16);
  final step = 255.0 / (safeLevels - 1);
  final strength = errorStrength.isFinite ? errorStrength.clamp(0.0, 1.0) : 1.0;
  for (int y = 0; y < h; y++) {
    if ((y & 0x3F) == 0 && isCancelled != null && isCancelled()) {
      throw const ProcessingCancelledException();
    }
    final rowBase = y * w;
    final hasNextRow = y + 1 < h;
    for (int x = 0; x < w; x++) {
      final idx = rowBase + x;
      final oldVal = buf[idx].clamp(0.0, 255.0);
      final q = ((oldVal / step).round() * step).clamp(0.0, 255.0);
      buf[idx] = q;
      final err = strength == 1.0 ? (oldVal - q) : (oldVal - q) * strength;
      if (err == 0.0) continue;
      if (x + 1 < w) {
        buf[idx + 1] += err * (7.0 / 16.0);
      }
      if (hasNextRow) {
        final nextRow = idx + w;
        if (x > 0) {
          buf[nextRow - 1] += err * (3.0 / 16.0);
        }
        buf[nextRow] += err * (5.0 / 16.0);
        if (x + 1 < w) {
          buf[nextRow + 1] += err * (1.0 / 16.0);
        }
      }
    }
  }
}

void _genericErrorDiffusionGrayInPlace(
  Float32List buf,
  int w,
  int h, {
  required ErrorDiffusionKernel kernel,
  required int levels,
  required double errorStrength,
  bool Function()? isCancelled,
}) {
  final safeLevels = levels.clamp(2, 16);
  final step = 255.0 / (safeLevels - 1);
  final strength = errorStrength.isFinite ? errorStrength.clamp(0.0, 1.0) : 1.0;
  final taps = kernel.taps;
  final invDivisor = 1.0 / kernel.divisor;
  final tapCount = taps.length;
  final tapDx = Int32List(tapCount);
  final tapDy = Int32List(tapCount);
  final tapFactor = Float64List(tapCount);
  for (int i = 0; i < tapCount; i++) {
    tapDx[i] = taps[i].dx;
    tapDy[i] = taps[i].dy;
    tapFactor[i] = taps[i].weight * invDivisor;
  }

  for (int y = 0; y < h; y++) {
    if ((y & 0x3F) == 0 && isCancelled != null && isCancelled()) {
      throw const ProcessingCancelledException();
    }
    final rowBase = y * w;
    for (int x = 0; x < w; x++) {
      final idx = rowBase + x;
      final oldVal = buf[idx].clamp(0.0, 255.0);
      final q = ((oldVal / step).round() * step).clamp(0.0, 255.0);
      buf[idx] = q;
      final err = strength == 1.0 ? (oldVal - q) : (oldVal - q) * strength;
      if (err == 0.0) continue;
      for (int k = 0; k < tapCount; k++) {
        final nx = x + tapDx[k];
        if (nx < 0 || nx >= w) continue;
        final ny = y + tapDy[k];
        if (ny >= h) continue;
        buf[ny * w + nx] += err * tapFactor[k];
      }
    }
  }
}

void _applyOrderedMatrixGrayInPlace(
  Float32List buf,
  int w,
  int h, {
  required OrderedThresholdMatrix matrix,
  required int levels,
  bool Function()? isCancelled,
}) {
  final safeLevels = levels.clamp(2, 16);
  final maxLevel = safeLevels - 1;
  final step = 255.0 / maxLevel;
  final mw = matrix.width;
  final mh = matrix.height;
  final ranks = matrix.ranks;
  final invRankCount = 1.0 / matrix.length;
  final scale = maxLevel / 255.0;

  for (int y = 0; y < h; y++) {
    if ((y & 0x3F) == 0 && isCancelled != null && isCancelled()) {
      throw const ProcessingCancelledException();
    }
    final rowBase = y * w;
    final matrixRowOffset = (y % mh) * mw;
    var mx = 0;
    for (int x = 0; x < w; x++) {
      final idx = rowBase + x;
      final v = buf[idx].clamp(0.0, 255.0);
      final scaled = (v * scale).clamp(0.0, maxLevel.toDouble());
      var base = scaled.floor();
      if (base > maxLevel) base = maxLevel;
      final frac = scaled - base;
      final rank = ranks[matrixRowOffset + mx];
      final t = (rank + 0.5) * invRankCount;
      final levelIndex = (base < maxLevel && frac > t) ? base + 1 : base;
      buf[idx] = (levelIndex * step).roundToDouble().clamp(0.0, 255.0);
      mx++;
      if (mx == mw) mx = 0;
    }
  }
}
