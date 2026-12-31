import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/pages/reader/reader.dart';

class _CountingTestImageProvider
    extends ImageProvider<_CountingTestImageProvider> {
  _CountingTestImageProvider(this.id, this.image);

  final String id;
  final ui.Image image;

  int obtainKeyCount = 0;
  int loadImageCount = 0;

  @override
  Future<_CountingTestImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) {
    obtainKeyCount++;
    return SynchronousFuture<_CountingTestImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _CountingTestImageProvider key,
    ImageDecoderCallback decode,
  ) {
    loadImageCount++;
    return OneFrameImageStreamCompleter(
      SynchronousFuture<ImageInfo>(
        ImageInfo(image: image.clone(), scale: 1.0),
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is _CountingTestImageProvider && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

Future<ui.Image> _createColorSplitTestImage({
  int width = 200,
  int height = 100,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final halfW = width / 2.0;

  // Left half: Red
  canvas.drawRect(
    Rect.fromLTWH(0, 0, halfW, height.toDouble()),
    Paint()..color = const Color(0xFFFF0000),
  );
  // Right half: Blue
  canvas.drawRect(
    Rect.fromLTWH(halfW, 0, halfW, height.toDouble()),
    Paint()..color = const Color(0xFF0000FF),
  );
  // Center marker stripe: Green (4px wide centered at halfW)
  canvas.drawRect(
    Rect.fromLTWH(halfW - 2, 0, 4, height.toDouble()),
    Paint()..color = const Color(0xFF00FF00),
  );

  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  return image;
}

Future<ui.Image> _createSolidTestImage(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = const Color(0xFF888888),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  return image;
}

Future<ByteData> _captureBoundaryRgba(
  WidgetTester tester,
  GlobalKey boundaryKey,
) async {
  final boundary = boundaryKey.currentContext!.findRenderObject()
      as RenderRepaintBoundary;
  final ui.Image captured = await boundary.toImage(pixelRatio: 1.0);
  final ByteData? data =
      await captured.toByteData(format: ui.ImageByteFormat.rawRgba);
  captured.dispose();
  return data!;
}

Color _pixelAt(ByteData rgba, int width, int x, int y) {
  final offset = (y * width + x) * 4;
  final r = rgba.getUint8(offset);
  final g = rgba.getUint8(offset + 1);
  final b = rgba.getUint8(offset + 2);
  final a = rgba.getUint8(offset + 3);
  return Color.fromARGB(a, r, g, b);
}

void main() {
  setUp(() {
    ComicImage.clear();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });

  group('ComicImage cropRect validation', () {
    test('validates normalized cropRects accurately', () {
      expect(ComicImage.isValidCropRect(const Rect.fromLTWH(0, 0, 0.5, 1)),
          isTrue);
      expect(ComicImage.isValidCropRect(const Rect.fromLTWH(0.5, 0, 0.5, 1)),
          isTrue);
      expect(
          ComicImage.isValidCropRect(const Rect.fromLTWH(0, 0, 1, 1)), isTrue);

      expect(ComicImage.isValidCropRect(Rect.zero), isFalse);
      expect(ComicImage.isValidCropRect(const Rect.fromLTWH(0, 0, 0, 1)),
          isFalse);
      expect(ComicImage.isValidCropRect(const Rect.fromLTWH(0, 0, -0.5, 1)),
          isFalse);
      expect(ComicImage.isValidCropRect(const Rect.fromLTWH(-0.1, 0, 0.5, 1)),
          isFalse);
      expect(ComicImage.isValidCropRect(const Rect.fromLTWH(0.6, 0, 0.5, 1)),
          isFalse);
      expect(ComicImage.isValidCropRect(const Rect.fromLTWH(0, 0.6, 1, 0.5)),
          isFalse);
      expect(
        ComicImage.isValidCropRect(const Rect.fromLTWH(double.nan, 0, 0.5, 1)),
        isFalse,
      );
    });
  });

  group('ComicImage cropRect widget rendering & reuse', () {
    testWidgets('cropRect == null uses RawImage', (tester) async {
      final img = await tester.runAsync(() => _createColorSplitTestImage());
      addTearDown(img!.dispose);

      final provider = _CountingTestImageProvider('full', img);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ComicImage(
                image: provider,
                width: 200,
                height: 100,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(RawImage), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ComicImage),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
      );
    });

    testWidgets('invalid cropRect safely falls back to RawImage without throwing',
        (tester) async {
      final img = await tester.runAsync(() => _createColorSplitTestImage());
      addTearDown(img!.dispose);

      const invalidRects = [
        Rect.zero,
        Rect.fromLTWH(0, 0, -0.5, 1),
        Rect.fromLTWH(0.6, 0, 0.5, 1),
        Rect.fromLTWH(-0.1, 0, 0.5, 1),
        Rect.fromLTWH(double.nan, 0, 0.5, 1),
      ];

      for (var i = 0; i < invalidRects.length; i++) {
        final provider = _CountingTestImageProvider('invalid_$i', img);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: ComicImage(
                  image: provider,
                  width: 200,
                  height: 100,
                  fit: BoxFit.contain,
                  cropRect: invalidRects[i],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(find.byType(RawImage), findsOneWidget);
      }
    });

    testWidgets(
        'left and right halves share single ImageProvider load and same ui.Image',
        (tester) async {
      final img = await tester.runAsync(() => _createColorSplitTestImage());
      addTearDown(img!.dispose);

      final provider = _CountingTestImageProvider('shared_spread', img);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                ComicImage(
                  key: const ValueKey('left'),
                  image: provider,
                  width: 100,
                  height: 100,
                  fit: BoxFit.contain,
                  cropRect: const Rect.fromLTWH(0, 0, 0.5, 1),
                ),
                ComicImage(
                  key: const ValueKey('right'),
                  image: provider,
                  width: 100,
                  height: 100,
                  fit: BoxFit.contain,
                  cropRect: const Rect.fromLTWH(0.5, 0, 0.5, 1),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(provider.loadImageCount, 1);
      expect(find.byType(RawImage), findsNothing);
      expect(
        find.descendant(
          of: find.byType(ComicImage),
          matching: find.byType(CustomPaint),
        ),
        findsNWidgets(2),
      );

      // Verify dispose of one half does not break the other half.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ComicImage(
              key: const ValueKey('right'),
              image: provider,
              width: 100,
              height: 100,
              fit: BoxFit.contain,
              cropRect: const Rect.fromLTWH(0.5, 0, 0.5, 1),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(provider.loadImageCount, 1);
    });

    testWidgets(
        'Continuous layout height for 2000x3000 image doubles when cropped to half width',
        (tester) async {
      final img = await tester.runAsync(() => _createSolidTestImage(2000, 3000));
      addTearDown(img!.dispose);

      final provider = _CountingTestImageProvider('spread_2000x3000', img);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    ComicImage(
                      key: const ValueKey('full'),
                      image: provider,
                      width: double.infinity,
                      fit: BoxFit.contain,
                    ),
                    ComicImage(
                      key: const ValueKey('left'),
                      image: provider,
                      width: double.infinity,
                      fit: BoxFit.contain,
                      cropRect: const Rect.fromLTWH(0, 0, 0.5, 1),
                    ),
                    ComicImage(
                      key: const ValueKey('right'),
                      image: provider,
                      width: double.infinity,
                      fit: BoxFit.contain,
                      cropRect: const Rect.fromLTWH(0.5, 0, 0.5, 1),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final fullSize = tester.getSize(find.byKey(const ValueKey('full')));
      final leftSize = tester.getSize(find.byKey(const ValueKey('left')));
      final rightSize = tester.getSize(find.byKey(const ValueKey('right')));

      expect(fullSize.width, 400.0);
      expect(fullSize.height, 600.0);
      expect(leftSize.width, 400.0);
      expect(leftSize.height, 1200.0);
      expect(rightSize.width, 400.0);
      expect(rightSize.height, 1200.0);
      expect(provider.loadImageCount, 1);
    });

    testWidgets(
        'pixel verification: left half shows only left+center, right half shows only center+right',
        (tester) async {
      final img = await tester.runAsync(
        () => _createColorSplitTestImage(width: 200, height: 100),
      );
      addTearDown(img!.dispose);

      final provider = _CountingTestImageProvider('pixel_check', img);
      final leftBoundaryKey = GlobalKey();
      final rightBoundaryKey = GlobalKey();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                RepaintBoundary(
                  key: leftBoundaryKey,
                  child: ComicImage(
                    image: provider,
                    width: 100,
                    height: 100,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.none,
                    cropRect: const Rect.fromLTWH(0, 0, 0.5, 1),
                  ),
                ),
                RepaintBoundary(
                  key: rightBoundaryKey,
                  child: ComicImage(
                    image: provider,
                    width: 100,
                    height: 100,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.none,
                    cropRect: const Rect.fromLTWH(0.5, 0, 0.5, 1),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      final leftPixels = await tester.runAsync(
        () => _captureBoundaryRgba(tester, leftBoundaryKey),
      );
      final rightPixels = await tester.runAsync(
        () => _captureBoundaryRgba(tester, rightBoundaryKey),
      );

      // Left crop (x=0..100): x=10 should be Red, x=99 (right edge) should be Green.
      expect(_pixelAt(leftPixels!, 100, 10, 50), const Color(0xFFFF0000));
      expect(_pixelAt(leftPixels, 100, 99, 50), const Color(0xFF00FF00));
      // Ensure no Blue appears in left half.
      for (var x = 0; x < 100; x += 5) {
        expect(
          _pixelAt(leftPixels, 100, x, 50).b,
          lessThan(0.1),
          reason: 'Unexpected blue channel at x=$x in left crop',
        );
      }

      // Right crop (x=0..100): x=0 (left edge) should be Green, x=90 should be Blue.
      expect(_pixelAt(rightPixels!, 100, 0, 50), const Color(0xFF00FF00));
      expect(_pixelAt(rightPixels, 100, 90, 50), const Color(0xFF0000FF));
      // Ensure no Red appears in right half.
      for (var x = 0; x < 100; x += 5) {
        expect(
          _pixelAt(rightPixels, 100, x, 50).r,
          lessThan(0.1),
          reason: 'Unexpected red channel at x=$x in right crop',
        );
      }
    });
  });
}
