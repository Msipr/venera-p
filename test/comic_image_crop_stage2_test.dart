import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_view/photo_view.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:venera/pages/reader/reader.dart';

class _AsyncTestImageProvider extends ImageProvider<_AsyncTestImageProvider> {
  _AsyncTestImageProvider(this.id, this.futureImage);

  final String id;
  final Future<ui.Image> futureImage;
  int loadImageCount = 0;

  @override
  Future<_AsyncTestImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<_AsyncTestImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _AsyncTestImageProvider key,
    ImageDecoderCallback decode,
  ) {
    loadImageCount++;
    return OneFrameImageStreamCompleter(
      futureImage.then((img) => ImageInfo(image: img.clone(), scale: 1.0)),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is _AsyncTestImageProvider && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

Future<ui.Image> _createSpreadImage({
  int width = 2000,
  int height = 3000,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final halfW = width / 2.0;

  canvas.drawRect(
    Rect.fromLTWH(0, 0, halfW, height.toDouble()),
    Paint()..color = const Color(0xFFFF0000),
  );
  canvas.drawRect(
    Rect.fromLTWH(halfW, 0, halfW, height.toDouble()),
    Paint()..color = const Color(0xFF0000FF),
  );
  canvas.drawRect(
    Rect.fromLTWH(halfW - 4, 0, 8, height.toDouble()),
    Paint()..color = const Color(0xFF00FF00),
  );

  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  return image;
}

Future<ByteData> _captureBoundaryRgba(GlobalKey boundaryKey) async {
  final boundary =
      boundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final ui.Image captured = await boundary.toImage(pixelRatio: 1.0);
  final ByteData? data = await captured.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  );
  captured.dispose();
  return data!;
}

Color _pixelAt(ByteData rgba, int width, int x, int y) {
  final offset = (y * width + x) * 4;
  return Color.fromARGB(
    rgba.getUint8(offset + 3),
    rgba.getUint8(offset),
    rgba.getUint8(offset + 1),
    rgba.getUint8(offset + 2),
  );
}

void main() {
  setUp(() {
    ComicImage.clear();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });

  group('Stage 2 Gallery PhotoView.customChild POC', () {
    testWidgets(
      'PhotoView.customChild with cropped childSize supports zoom, pan, bounds, and never leaks cropped-out half',
      (tester) async {
        final img = await tester.runAsync(
          () => _createSpreadImage(width: 400, height: 300),
        );
        addTearDown(img!.dispose);

        final provider = _AsyncTestImageProvider(
          'gallery_spread',
          SynchronousFuture(img),
        );
        final controller = PhotoViewController();
        addTearDown(controller.dispose);
        final boundaryKey = GlobalKey();

        // Cropped left half is 200x300.
        const croppedChildSize = Size(200, 300);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 400,
                  height: 600,
                  child: RepaintBoundary(
                    key: boundaryKey,
                    child: PhotoView.customChild(
                      controller: controller,
                      childSize: croppedChildSize,
                      initialScale: PhotoViewComputedScale.contained,
                      minScale: PhotoViewComputedScale.contained * 1.0,
                      maxScale: PhotoViewComputedScale.covered * 4.0,
                      child: ComicImage(
                        image: provider,
                        width: croppedChildSize.width,
                        height: croppedChildSize.height,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.none,
                        cropRect: const Rect.fromLTWH(0, 0, 0.5, 1),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Contained in 400x600 for 200x300 child -> initial scale = 2.0.
        expect(controller.scale, closeTo(2.0, 0.01));

        // Zoom in via controller and pan.
        controller.scale = 4.0;
        await tester.pump();
        expect(controller.scale, closeTo(4.0, 0.01));

        await tester.drag(find.byType(PhotoView), const Offset(-80, 0));
        await tester.pumpAndSettle();

        // Verify no blue pixels from the right half ever appear in the viewport.
        final rgba = await tester.runAsync(
          () => _captureBoundaryRgba(boundaryKey),
        );
        for (var x = 0; x < 400; x += 20) {
          final px = _pixelAt(rgba!, 400, x, 300);
          expect(
            px.b,
            lessThan(0.1),
            reason: 'Blue leaked into left crop at x=$x: $px',
          );
        }
      },
    );

    testWidgets(
      'PhotoView.customChild with viewport childSize clips/contains differently than cropped childSize',
      (tester) async {
        final img = await tester.runAsync(
          () => _createSpreadImage(width: 400, height: 300),
        );
        addTearDown(img!.dispose);

        final provider = _AsyncTestImageProvider(
          'gallery_viewport_childsize',
          SynchronousFuture(img),
        );
        final controller = PhotoViewController();
        addTearDown(controller.dispose);

        const viewportSize = Size(400, 600);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: viewportSize.width,
                  height: viewportSize.height,
                  child: PhotoView.customChild(
                    controller: controller,
                    childSize: viewportSize,
                    initialScale: PhotoViewComputedScale.contained,
                    minScale: PhotoViewComputedScale.contained * 1.0,
                    maxScale: PhotoViewComputedScale.covered * 4.0,
                    child: ComicImage(
                      image: provider,
                      width: double.infinity,
                      height: double.infinity,
                      fit: BoxFit.contain,
                      cropRect: const Rect.fromLTWH(0.5, 0, 0.5, 1),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // With childSize == viewportSize, initial scale is always 1.0.
        expect(controller.scale, closeTo(1.0, 0.01));
      },
    );
  });

  group('Stage 2 Continuous ScrollablePositionedList POC', () {
    testWidgets(
      'Continuous placeholder height updates on decode and preserves scroll when switching cropRect',
      (tester) async {
        final completer = Completer<ui.Image>();
        final provider = _AsyncTestImageProvider(
          'continuous_spread',
          completer.future,
        );

        final itemScrollController = ItemScrollController();
        final itemPositionsListener = ItemPositionsListener.create();
        Rect currentCrop = const Rect.fromLTWH(0, 0, 0.5, 1);

        late StateSetter setTestState;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 400,
                  height: 600,
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      setTestState = setState;
                      return ScrollablePositionedList.builder(
                        itemCount: 3,
                        itemScrollController: itemScrollController,
                        itemPositionsListener: itemPositionsListener,
                        scrollControllerCallback: (_) {},
                        itemBuilder: (context, index) {
                          if (index == 1) {
                            return ComicImage(
                              key: const ValueKey('target_spread'),
                              image: provider,
                              width: double.infinity,
                              fit: BoxFit.contain,
                              cropRect: currentCrop,
                            );
                          }
                          return const SizedBox(height: 500);
                        },
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Before decode: placeholder height = 300.0
        final placeholderSize = tester.getSize(
          find.byKey(const ValueKey('target_spread')),
        );
        expect(placeholderSize.width, 400.0);
        expect(placeholderSize.height, 300.0);

        // Complete decode with 2000x3000 image.
        final img = await tester.runAsync(
          () => _createSpreadImage(width: 2000, height: 3000),
        );
        addTearDown(img!.dispose);
        completer.complete(img);
        await tester.pump();
        await tester.pump();

        // After decode: left half (1000x3000) at width 400 -> height = 1200.0
        final decodedLeftSize = tester.getSize(
          find.byKey(const ValueKey('target_spread')),
        );
        expect(decodedLeftSize.width, 400.0);
        expect(decodedLeftSize.height, 1200.0);

        // Scroll down into the list.
        itemScrollController.jumpTo(index: 1, alignment: -0.2);
        await tester.pump();
        final beforeSwitchPos = itemPositionsListener.itemPositions.value
            .firstWhere((p) => p.index == 1)
            .itemLeadingEdge;

        // Switch cropRect from left half to right half -> same aspect ratio, no jump, no re-decode!
        setTestState(() {
          currentCrop = const Rect.fromLTWH(0.5, 0, 0.5, 1);
        });
        await tester.pump();

        final decodedRightSize = tester.getSize(
          find.byKey(const ValueKey('target_spread')),
        );
        expect(decodedRightSize.height, 1200.0);
        final afterSwitchPos = itemPositionsListener.itemPositions.value
            .firstWhere((p) => p.index == 1)
            .itemLeadingEdge;
        expect(afterSwitchPos, closeTo(beforeSwitchPos, 0.001));
        expect(provider.loadImageCount, 1);
      },
    );

    testWidgets(
      'Continuous inset-like cropRect width change 0.50 to 0.45 updates height and preserves scroll',
      (tester) async {
        final completer = Completer<ui.Image>();
        final provider = _AsyncTestImageProvider(
          'continuous_inset_width_change',
          completer.future,
        );
        final itemScrollController = ItemScrollController();
        final itemPositionsListener = ItemPositionsListener.create();
        Rect currentCrop = const Rect.fromLTWH(0, 0, 0.50, 1);
        late StateSetter setTestState;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 400,
                  height: 600,
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      setTestState = setState;
                      return ScrollablePositionedList.builder(
                        itemCount: 3,
                        itemScrollController: itemScrollController,
                        itemPositionsListener: itemPositionsListener,
                        scrollControllerCallback: (_) {},
                        itemBuilder: (context, index) {
                          if (index == 1) {
                            return ComicImage(
                              key: const ValueKey('inset_target'),
                              image: provider,
                              width: double.infinity,
                              fit: BoxFit.contain,
                              cropRect: currentCrop,
                            );
                          }
                          return const SizedBox(height: 500);
                        },
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );

        final img = await tester.runAsync(
          () => _createSpreadImage(width: 2000, height: 3000),
        );
        addTearDown(img!.dispose);
        completer.complete(img);
        await tester.pump();
        await tester.pump();

        final height050 = tester
            .getSize(find.byKey(const ValueKey('inset_target')))
            .height;
        expect(height050, closeTo(1200.0, 1e-9));

        itemScrollController.jumpTo(index: 1, alignment: -0.2);
        await tester.pump();
        final before = itemPositionsListener.itemPositions.value
            .firstWhere((p) => p.index == 1)
            .itemLeadingEdge;

        setTestState(() {
          currentCrop = const Rect.fromLTWH(0, 0, 0.45, 1);
        });
        await tester.pump();

        final height045 = tester
            .getSize(find.byKey(const ValueKey('inset_target')))
            .height;
        expect(height045, closeTo(1333.3333333333333, 1e-9));
        expect(height045, greaterThan(height050));

        final after = itemPositionsListener.itemPositions.value
            .firstWhere((p) => p.index == 1)
            .itemLeadingEdge;
        expect(after, closeTo(before, 0.001));
        expect(provider.loadImageCount, 1);
      },
    );
  });
}
