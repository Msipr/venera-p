import 'dart:math' as math;

/// Decode-side total pixel ceiling shared with `_LogicalPageStreamCompleter`
/// (`lib/foundation/image_processing/reader_integration.dart`) and
/// `BaseImageProvider` (`lib/foundation/image_provider/base_image_provider.dart`).
const int kReaderDecodeMaxImagePixels = 2560 * 1440;

/// Integer physical pixel dimensions computed by [computeDisplayFitSize].
class DisplayFitSize {
  const DisplayFitSize({
    required this.width,
    required this.height,
  });

  final int width;
  final int height;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DisplayFitSize && width == other.width && height == other.height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => 'DisplayFitSize($width×$height)';
}

/// Computes the exact physical pixel output size for a cropped page/half-page
/// (`srcWidth` × `srcHeight`) fitted into a target physical box
/// (`maxWidth` × `maxHeight`, where `null` `maxHeight` means unbounded height
/// such as vertical continuous mode) using `BoxFit.contain` without upscaling.
///
/// Rounding & clamping rule:
/// - Proportional dimensions are rounded to nearest integer (`.round()`) and
///   clamped to `[1, min(srcDim, maxDim)]` so at least one axis matches the
///   target box edge cleanly whenever neither the no-upscale guard nor
///   [maxPixels] shrinks the output further.
/// - If `0.5 <= width / height <= 2.0` and `width * height > maxPixels`,
///   both dimensions are proportionally scaled down and guarded so
///   `width * height <= maxPixels`, preventing a second resize during Flutter
///   image decoding.
DisplayFitSize computeDisplayFitSize({
  required int srcWidth,
  required int srcHeight,
  required int maxWidth,
  int? maxHeight,
  int? maxPixels = kReaderDecodeMaxImagePixels,
}) {
  if (srcWidth <= 0 || srcHeight <= 0) {
    throw ArgumentError('Invalid source dimensions: ${srcWidth}x$srcHeight');
  }
  if (maxWidth <= 0 || (maxHeight != null && maxHeight <= 0)) {
    throw ArgumentError('Invalid target box: ${maxWidth}x$maxHeight');
  }

  final capW = math.min(srcWidth, maxWidth);
  final capH = maxHeight != null ? math.min(srcHeight, maxHeight) : srcHeight;

  final scaleW = maxWidth / srcWidth;
  final scaleH = maxHeight != null ? (maxHeight / srcHeight) : double.infinity;
  final fitScale = math.min(scaleW, scaleH);
  final scale = math.min(1.0, fitScale);

  int outW;
  int outH;
  if (scale >= 1.0) {
    outW = srcWidth;
    outH = srcHeight;
  } else {
    outW = (srcWidth * scale).round().clamp(1, capW);
    outH = (srcHeight * scale).round().clamp(1, capH);
  }

  if (maxPixels != null && maxPixels > 0 && outW * outH > maxPixels) {
    final ratio = outW / outH;
    if (ratio <= 2.0 && ratio >= 0.5) {
      final ceilingScale = math.sqrt(maxPixels / (outW * outH));
      outW = (outW * ceilingScale).round().clamp(1, capW);
      outH = (outH * ceilingScale).round().clamp(1, capH);
      while (outW * outH > maxPixels && (outW > 1 || outH > 1)) {
        if (outW >= outH && outW > 1) {
          outW--;
        } else if (outH > 1) {
          outH--;
        }
      }
    }
  }

  return DisplayFitSize(width: outW, height: outH);
}

/// Computes normalized alignment factors `(x, y)` in `[-1.0, 1.0]` near center
/// `(0.0, 0.0)` so that a child of [childPhysicalWidth] × [childPhysicalHeight]
/// centered inside [outerPhysicalWidth] × [outerPhysicalHeight] at physical
/// origin `(outerOriginPhysicalX, outerOriginPhysicalY)` lands on integer
/// physical pixel coordinates when unzoomed (`freeSpace > 0.5`).
///
/// Shifts by at most 0.5 physical pixels per axis without modifying child size,
/// aspect ratio, or zoom limits.
({double x, double y}) computePixelAlignedCenterFactors({
  required double outerOriginPhysicalX,
  required double outerOriginPhysicalY,
  required double outerPhysicalWidth,
  required double outerPhysicalHeight,
  required double childPhysicalWidth,
  required double childPhysicalHeight,
}) {
  double alignAxis(double originPx, double outerPx, double childPx) {
    final freePx = outerPx - childPx;
    if (!freePx.isFinite || freePx <= 0.5) {
      return 0.0;
    }
    final rawGlobal = originPx + freePx * 0.5;
    final snappedGlobal = rawGlobal.roundToDouble();
    final desiredLocal = (snappedGlobal - originPx).clamp(0.0, freePx);
    return ((desiredLocal * 2.0) / freePx - 1.0).clamp(-1.0, 1.0);
  }

  return (
    x: alignAxis(outerOriginPhysicalX, outerPhysicalWidth, childPhysicalWidth),
    y: alignAxis(outerOriginPhysicalY, outerPhysicalHeight, childPhysicalHeight),
  );
}
