import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';

Uint8List _makeSolidRgba(int width, int height, Color color) {
  final bytes = Uint8List(width * height * 4);
  final r = (color.r * 255.0).round() & 0xff;
  final g = (color.g * 255.0).round() & 0xff;
  final b = (color.b * 255.0).round() & 0xff;
  final a = (color.a * 255.0).round() & 0xff;
  for (var i = 0; i < bytes.length; i += 4) {
    bytes[i] = r;
    bytes[i + 1] = g;
    bytes[i + 2] = b;
    bytes[i + 3] = a;
  }
  return bytes;
}

void _fillPixelRect(
  Uint8List bytes,
  int imageWidth,
  int imageHeight,
  Rect rect,
  Color color,
) {
  final x0 = rect.left.floor().clamp(0, imageWidth).toInt();
  final y0 = rect.top.floor().clamp(0, imageHeight).toInt();
  final x1 = rect.right.ceil().clamp(0, imageWidth).toInt();
  final y1 = rect.bottom.ceil().clamp(0, imageHeight).toInt();
  final r = (color.r * 255.0).round() & 0xff;
  final g = (color.g * 255.0).round() & 0xff;
  final b = (color.b * 255.0).round() & 0xff;
  final a = (color.a * 255.0).round() & 0xff;
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      final offset = (y * imageWidth + x) * 4;
      bytes[offset] = r;
      bytes[offset + 1] = g;
      bytes[offset + 2] = b;
      bytes[offset + 3] = a;
    }
  }
}

double _countMatchingPixelRatioInRect(
  Uint8List bytes,
  int imageWidth,
  int imageHeight,
  Rect rect,
  Color target,
) {
  final x0 = rect.left.floor().clamp(0, imageWidth).toInt();
  final y0 = rect.top.floor().clamp(0, imageHeight).toInt();
  final x1 = rect.right.ceil().clamp(0, imageWidth).toInt();
  final y1 = rect.bottom.ceil().clamp(0, imageHeight).toInt();
  final r = (target.r * 255.0).round() & 0xff;
  final g = (target.g * 255.0).round() & 0xff;
  final b = (target.b * 255.0).round() & 0xff;
  var total = 0;
  var matched = 0;
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      total++;
      final offset = (y * imageWidth + x) * 4;
      if (bytes[offset] == r &&
          bytes[offset + 1] == g &&
          bytes[offset + 2] == b) {
        matched++;
      }
    }
  }
  return total == 0 ? 0.0 : matched / total;
}

void main() {
  test(
    'extracts local white bubble color inside dark background when black text is 25%-50%',
    () {
      const w = 100;
      const h = 100;
      // Outer manga background is dark (#141414, >56% of full image)
      final rgba = _makeSolidRgba(w, h, const Color(0xFF141414));
      // Local white speech bubble [10, 10, 76, 76]
      _fillPixelRect(
        rgba,
        w,
        h,
        const Rect.fromLTRB(10, 10, 76, 76),
        const Color(0xFFFFFFFF),
      );
      // Local text region OcrBounds(0.20, 0.20, 0.66, 0.66) -> [20, 20, 66, 66]
      // 5 black text strokes: 5 * (44 * 5) = 1100 px inside 12%-padded [14, 14, 72, 72] (3364 px) = 32.7%
      for (final top in [22.0, 31.0, 40.0, 49.0, 58.0]) {
        _fillPixelRect(
          rgba,
          w,
          h,
          Rect.fromLTRB(21, top, 65, top + 5),
          const Color(0xFF111111),
        );
      }

      final textRatio = _countMatchingPixelRatioInRect(
        rgba,
        w,
        h,
        const Rect.fromLTRB(14, 14, 72, 72),
        const Color(0xFF111111),
      );
      expect(textRatio, greaterThan(0.25));
      expect(textRatio, lessThan(0.50));

      final style = estimateBubbleStyleFromRgba(
        rgbaBytes: rgba,
        imageWidth: w,
        imageHeight: h,
        normalizedBounds: const OcrBounds(
          left: 0.20,
          top: 0.20,
          right: 0.66,
          bottom: 0.66,
        ),
      );

      expect(style, isNotNull);
      expect(style!.backgroundColor, const Color(0xF2FFFFFF));
      expect(style.textColor, const Color(0xFF111111));
    },
  );

  test(
    'extracts local dark bubble color inside light background when white text is 25%-50%',
    () {
      const w = 100;
      const h = 100;
      // Outer manga background is light (#F2F2F2, >56% of full image)
      final rgba = _makeSolidRgba(w, h, const Color(0xFFF2F2F2));
      // Local dark speech bubble [10, 10, 76, 76]
      _fillPixelRect(
        rgba,
        w,
        h,
        const Rect.fromLTRB(10, 10, 76, 76),
        const Color(0xFF181818),
      );
      // Local text region OcrBounds(0.20, 0.20, 0.66, 0.66) -> [20, 20, 66, 66]
      // 5 white text strokes: 5 * (44 * 5) = 1100 px inside 12%-padded [14, 14, 72, 72] (3364 px) = 32.7%
      for (final top in [22.0, 31.0, 40.0, 49.0, 58.0]) {
        _fillPixelRect(
          rgba,
          w,
          h,
          Rect.fromLTRB(21, top, 65, top + 5),
          const Color(0xFFF5F5F5),
        );
      }

      final textRatio = _countMatchingPixelRatioInRect(
        rgba,
        w,
        h,
        const Rect.fromLTRB(14, 14, 72, 72),
        const Color(0xFFF5F5F5),
      );
      expect(textRatio, greaterThan(0.25));
      expect(textRatio, lessThan(0.50));

      final style = estimateBubbleStyleFromRgba(
        rgbaBytes: rgba,
        imageWidth: w,
        imageHeight: h,
        normalizedBounds: const OcrBounds(
          left: 0.20,
          top: 0.20,
          right: 0.66,
          bottom: 0.66,
        ),
      );

      expect(style, isNotNull);
      expect(style!.backgroundColor, const Color(0xEE181818));
      expect(style.textColor, const Color(0xFFF5F5F5));
    },
  );

  test('maps full-page bounds to pre-cropped half-page image coordinates', () {
    const w = 50;
    const h = 100;
    final rgba = _makeSolidRgba(w, h, const Color(0xFF202020));
    _fillPixelRect(
      rgba,
      w,
      h,
      const Rect.fromLTRB(0, 0, 25, 100),
      const Color(0xFFFAF2DC),
    );

    final regions = [
      const TranslationRegion(
        regionId: 'r_right_half',
        rawIndex: 0,
        sourceLineIndices: [0],
        originalText: 'HELLO',
        translatedText: '你好',
        bounds: OcrBounds(left: 0.55, top: 0.20, right: 0.70, bottom: 0.40),
        quad: [],
        status: 'translated',
      ),
      const TranslationRegion(
        regionId: 'r_left_half_outside_crop',
        rawIndex: 0,
        sourceLineIndices: [1],
        originalText: 'WORLD',
        translatedText: '世界',
        bounds: OcrBounds(left: 0.10, top: 0.20, right: 0.30, bottom: 0.40),
        quad: [],
        status: 'translated',
      ),
    ];

    final styles = estimatePageTranslationStylesFromRgba(
      rgbaBytes: rgba,
      imageWidth: w,
      imageHeight: h,
      regions: regions,
      cropRect: const Rect.fromLTRB(0.5, 0.0, 1.0, 1.0),
      isImageAlreadyCropped: true,
    );

    expect(styles.containsKey('r_right_half'), isTrue);
    expect(styles['r_right_half']!.backgroundColor, const Color(0xF2FAF2DC));
    expect(styles['r_right_half']!.textColor, const Color(0xFF111111));
    expect(styles.containsKey('r_left_half_outside_crop'), isFalse);
  });

  test('returns null on empty or fully transparent RGBA buffer', () {
    final transparent = _makeSolidRgba(20, 20, const Color(0x00000000));
    expect(
      estimateBubbleStyleFromRgba(
        rgbaBytes: transparent,
        imageWidth: 20,
        imageHeight: 20,
        normalizedBounds: const OcrBounds(
          left: 0.1,
          top: 0.1,
          right: 0.9,
          bottom: 0.9,
        ),
      ),
      isNull,
    );
  });
}
