import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'pixel_kernel.dart';

/// Abstraction for decoding encoded image bytes (JPEG/PNG/WebP/etc.) to RGBA8888
/// and encoding RGBA8888 back to PNG bytes.
///
/// Decouples the image processing engine from `dart:ui` so tests can inject
/// lightweight codecs when needed.
abstract interface class ImageCodecAdapter {
  Future<ImageRgbaData> decodeToRgba(Uint8List encodedBytes);
  Future<Uint8List> encodeRgbaToPng(ImageRgbaData rgba);
}

/// Default Flutter `dart:ui` codec adapter.
class FlutterImageCodecAdapter implements ImageCodecAdapter {
  const FlutterImageCodecAdapter();

  @override
  Future<ImageRgbaData> decodeToRgba(Uint8List encodedBytes) async {
    final codec = await ui.instantiateImageCodec(encodedBytes);
    try {
      final frame = await codec.getNextFrame();
      try {
        final byteData = await frame.image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        if (byteData == null) {
          throw StateError('Failed to extract rawRgba bytes from decoded image');
        }
        final bytes = Uint8List.fromList(
          byteData.buffer.asUint8List(
            byteData.offsetInBytes,
            byteData.lengthInBytes,
          ),
        );
        return ImageRgbaData(
          rgba: bytes,
          width: frame.image.width,
          height: frame.image.height,
        );
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  @override
  Future<Uint8List> encodeRgbaToPng(ImageRgbaData data) async {
    if (!data.isValid) {
      throw ArgumentError('Invalid RGBA buffer for PNG encoding');
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      data.rgba,
      data.width,
      data.height,
      ui.PixelFormat.rgba8888,
      (ui.Image img) {
        if (!completer.isCompleted) {
          completer.complete(img);
        } else {
          img.dispose();
        }
      },
    );
    final image = await completer.future;
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw StateError('Failed to encode RGBA image to PNG');
      }
      return Uint8List.fromList(
        byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        ),
      );
    } finally {
      image.dispose();
    }
  }
}
