import 'dart:typed_data';
import 'dart:ui' as ui;

import 'reading_timeline_models.dart';

/// Callback that decodes image bytes and returns positive `(width, height)`, or `null` if invalid.
typedef ImageDimensionsProbe = Future<({int width, int height})?> Function(
  Uint8List bytes,
  String mimeType,
);

/// Image MIME and canonical file extension detected strictly from Magic Bytes.
class DetectedImageFormat {
  final String mimeType;
  final String extension;

  const DetectedImageFormat(this.mimeType, this.extension);
}

/// Validates attachment Magic Bytes, decodes pixel dimensions, and validates metadata.
class AttachmentValidator {
  const AttachmentValidator._();

  /// Supported cross-platform Flutter image formats (strictly excludes AVIF).
  static const Set<String> supportedMimeTypes = {
    'image/jpeg',
    'image/png',
    'image/webp',
    'image/gif',
    'image/bmp',
  };

  /// Identifies image format strictly from Magic Bytes without trusting file extension.
  static DetectedImageFormat? detectSupportedImageFormat(Uint8List bytes) {
    if (bytes.length < 2) return null;

    // JPEG: FF D8 FF
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return const DetectedImageFormat('image/jpeg', 'jpg');
    }

    // PNG: 89 50 4E 47 0D 0A 1A 0A
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return const DetectedImageFormat('image/png', 'png');
    }

    // WEBP: "RIFF" + 4 bytes size + "WEBP"
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return const DetectedImageFormat('image/webp', 'webp');
    }

    // GIF: "GIF87a" or "GIF89a"
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38 &&
        (bytes[4] == 0x37 || bytes[4] == 0x39) &&
        bytes[5] == 0x61) {
      return const DetectedImageFormat('image/gif', 'gif');
    }

    // BMP: "BM"
    if (bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return const DetectedImageFormat('image/bmp', 'bmp');
    }

    return null;
  }

  /// Default pixel dimension probe using Flutter's `dart:ui` image codec.
  static Future<({int width, int height})?> defaultImageDimensionsProbe(
    Uint8List bytes,
    String mimeType,
  ) async {
    ui.Codec? codec;
    ui.FrameInfo? frame;
    try {
      codec = await ui.instantiateImageCodec(bytes);
      frame = await codec.getNextFrame();
      final width = frame.image.width;
      final height = frame.image.height;
      if (width <= 0 || height <= 0) {
        return null;
      }
      return (width: width, height: height);
    } catch (_) {
      return null;
    } finally {
      frame?.image.dispose();
      codec?.dispose();
    }
  }

  /// Inspects raw image bytes for supported Magic Bytes and valid pixel dimensions.
  static Future<({DetectedImageFormat format, int width, int height})>
      inspectImageBytes(
    Uint8List bytes, {
    ImageDimensionsProbe? probe,
  }) async {
    if (bytes.isEmpty) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.unsupportedImageFormat,
        'Attachment bytes cannot be empty',
      );
    }
    final format = detectSupportedImageFormat(bytes);
    if (format == null) {
      throw const ReadingTimelineException(
        ReadingTimelineErrorCode.unsupportedImageFormat,
        'Unsupported or unrecognized image Magic Bytes',
      );
    }

    final effectiveProbe = probe ?? defaultImageDimensionsProbe;
    final dims = await effectiveProbe(bytes, format.mimeType);
    if (dims == null || dims.width <= 0 || dims.height <= 0) {
      throw ReadingTimelineException(
        ReadingTimelineErrorCode.corruptedImageFile,
        'Failed to decode valid pixel dimensions for ${format.mimeType}',
      );
    }
    return (format: format, width: dims.width, height: dims.height);
  }
}
