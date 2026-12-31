import 'dart:async';
import 'dart:io' as io;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_view/photo_view.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/io.dart' as app_io;

class _TestHistoryModel with HistoryMixin {
  _TestHistoryModel({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.cover,
    required String sourceKey,
  }) : subTitle = subtitle,
       historyType = ComicType.fromKey(sourceKey);

  @override
  final String id;
  @override
  final String title;
  final String subtitle;
  @override
  final String? subTitle;
  @override
  final String cover;
  @override
  final HistoryType historyType;
}

class _ProbeCompleterEntry {
  _ProbeCompleterEntry(this.completer);
  final Completer<ImageInfo> completer;
  int addListenerCount = 0;
  int removeListenerCount = 0;
}

class _TrackingImageStreamCompleter extends ImageStreamCompleter {
  _TrackingImageStreamCompleter(this.entry);
  final _ProbeCompleterEntry entry;

  @override
  void addListener(ImageStreamListener listener) {
    entry.addListenerCount++;
    super.addListener(listener);
  }

  @override
  void removeListener(ImageStreamListener listener) {
    entry.removeListenerCount++;
    super.removeListener(listener);
  }

  void completeImage(ui.Image image) {
    setImage(ImageInfo(image: image.clone(), scale: 1.0));
  }

  void completeError(Object error) {
    reportError(exception: error, stack: StackTrace.current);
  }
}

class _ControlledTestImageProvider
    extends ImageProvider<_ControlledTestImageProvider> {
  _ControlledTestImageProvider(
    this.id, {
    this.syncImage,
    this.asyncCompleter,
    this.onLoadCalled,
  });

  final String id;
  final ui.Image? syncImage;
  final _TrackingImageStreamCompleter? asyncCompleter;
  final VoidCallback? onLoadCalled;

  @override
  Future<_ControlledTestImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) {
    return SynchronousFuture(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _ControlledTestImageProvider key,
    ImageDecoderCallback decode,
  ) {
    onLoadCalled?.call();
    if (asyncCompleter != null) {
      return asyncCompleter!;
    }
    return OneFrameImageStreamCompleter(
      SynchronousFuture(ImageInfo(image: syncImage!.clone(), scale: 1.0)),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is _ControlledTestImageProvider && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

Future<ui.Image> _makeTestImage(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = const Color(0xFF4488CC),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  return image;
}

Future<String> _writeTempPngFile(
  io.Directory dir,
  String name,
  int width,
  int height,
) async {
  final img = await _makeTestImage(width, height);
  final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  final file = io.File('${dir.path}/$name.png');
  await file.writeAsBytes(byteData!.buffer.asUint8List());
  return 'file://${file.path}';
}

void main() {
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_memory_info'),
          (call) async => 1024 * 1024 * 1024,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async => false,
        );
  });

  setUp(() {
    ComicImage.clear();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });

  group('SpreadSplitController lifecycle, window & ImageStream cleanup', () {
    testWidgets('handles synchronous cache hit and disposes ImageInfo cleanly',
        (tester) async {
      final spreadImg = await tester.runAsync(() => _makeTestImage(200, 100));
      addTearDown(spreadImg!.dispose);

      var notifyCount = 0;
      var loadCount = 0;
      final controller = SpreadSplitController(
        imageProviderBuilder: (rawIndex) => _ControlledTestImageProvider(
          'sync_$rawIndex',
          syncImage: spreadImg,
          onLoadCalled: () => loadCount++,
        ),
        onDecisionsUpdated: (_, __) => notifyCount++,
      );
      addTearDown(controller.dispose);

      controller.configure(
        strategy: SpreadSplitStrategy.fixedRatio,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      controller.updateWindow(centerRawIndex: 0, totalImages: 3);

      // Window [0, 3] for totalImages=3 probes indices 0, 1, 2 synchronously.
      expect(loadCount, 3);
      expect(controller.inFlightProbeCount, 0);
      expect(controller.imageSizes[0], const Size(200, 100));
      expect(controller.splitDecisions[0]?.splitX, 0.5);
      expect(notifyCount, greaterThanOrEqualTo(1));
    });

    testWidgets(
        'enforces concurrency cap, deduplicates, skips failed indices, and isolates chapterToken',
        (tester) async {
      final img200x100 = await tester.runAsync(() => _makeTestImage(200, 100));
      addTearDown(img200x100!.dispose);

      final entries = <int, _ProbeCompleterEntry>{};
      final completers = <int, _TrackingImageStreamCompleter>{};
      final loadCounts = <int, int>{};

      for (var i = 0; i < 10; i++) {
        final entry = _ProbeCompleterEntry(Completer<ImageInfo>());
        entries[i] = entry;
        completers[i] = _TrackingImageStreamCompleter(entry);
      }

      final controller = SpreadSplitController(
        maxConcurrentProbes: 2,
        lookBehindCount: 1,
        lookAheadCount: 3,
        imageProviderBuilder: (rawIndex) => _ControlledTestImageProvider(
          'async_${completers[rawIndex].hashCode}_$rawIndex',
          asyncCompleter: completers[rawIndex],
          onLoadCalled: () => loadCounts[rawIndex] = (loadCounts[rawIndex] ?? 0) + 1,
        ),
        onDecisionsUpdated: (_, __) {},
      );
      addTearDown(controller.dispose);

      controller.configure(
        strategy: SpreadSplitStrategy.fixedRatio,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      // Window centered at 2 with totalImages 10 -> [1, 2, 3, 4, 5], max concurrent = 2
      controller.updateWindow(centerRawIndex: 2, totalImages: 10);
      expect(controller.inFlightProbeCount, 2);
      // Duplicate updateWindow does not duplicate probes
      controller.updateWindow(centerRawIndex: 2, totalImages: 10);
      expect(controller.inFlightProbeCount, 2);
      expect(loadCounts[2], 1);

      // Fail index 2 -> never retried, slot opens for next item
      completers[2]!.completeError(Exception('decode failed'));
      await tester.pump();
      expect(controller.failedProbeIndices, contains(2));
      expect(entries[2]!.removeListenerCount, 1);

      controller.updateWindow(centerRawIndex: 2, totalImages: 10);
      expect(loadCounts[2], 1);

      // Switch chapter -> increments chapterToken, detaches all in-flight listeners, clears state
      final oldToken = controller.chapterToken;
      controller.onChapterChanged(totalImages: 5);
      expect(controller.chapterToken, oldToken + 1);
      expect(controller.inFlightProbeCount, 0);
      expect(controller.imageSizes, isEmpty);
      expect(controller.splitDecisions, isEmpty);
      expect(controller.failedProbeIndices, isEmpty);

      // Old chapter completion after chapterToken change is safely ignored
      completers[3]!.completeImage(img200x100);
      await tester.pump();
      expect(controller.imageSizes, isEmpty);
      expect(entries[3]!.removeListenerCount, entries[3]!.addListenerCount);
    });

    testWidgets(
        'configRevision preserves imageSizes without re-probing on offset/order/strategy toggle',
        (tester) async {
      final spreadImg = await tester.runAsync(() => _makeTestImage(200, 100));
      addTearDown(spreadImg!.dispose);

      var loadCount = 0;
      final controller = SpreadSplitController(
        imageProviderBuilder: (rawIndex) => _ControlledTestImageProvider(
          'cfg_$rawIndex',
          syncImage: spreadImg,
          onLoadCalled: () => loadCount++,
        ),
        onDecisionsUpdated: (_, __) {},
      );
      addTearDown(controller.dispose);

      controller.configure(
        strategy: SpreadSplitStrategy.fixedRatio,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      controller.updateWindow(centerRawIndex: 0, totalImages: 1);
      expect(loadCount, 1);
      expect(controller.splitDecisions[0]?.splitX, 0.5);

      // Change offset & order -> increments configRevision, preserves imageSizes, no re-probe
      final rev1 = controller.configRevision;
      controller.configure(
        strategy: SpreadSplitStrategy.fixedRatio,
        order: SpreadSplitOrder.leftToRight,
        offset: 0.08,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      expect(controller.configRevision, rev1 + 1);
      expect(loadCount, 1);
      expect(controller.splitDecisions[0]?.splitX, closeTo(0.58, 1e-9));

      // Toggle to original(0) and back to fixedRatio(1) -> clears decisions on 0, reuses sizes on 1
      controller.configure(
        strategy: SpreadSplitStrategy.original,
        order: SpreadSplitOrder.leftToRight,
        offset: 0.08,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      expect(controller.splitDecisions, isEmpty);
      expect(controller.imageSizes[0], const Size(200, 100));

      controller.configure(
        strategy: SpreadSplitStrategy.fixedRatio,
        order: SpreadSplitOrder.leftToRight,
        offset: -0.05,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      expect(loadCount, 1);
      expect(controller.splitDecisions[0]?.splitX, closeTo(0.45, 1e-9));
    });

    testWidgets(
        'splitRightToLeft flip under order == auto increments configRevision, notifies, and keeps imageSizes',
        (tester) async {
      final spreadImg = await tester.runAsync(() => _makeTestImage(200, 100));
      addTearDown(spreadImg!.dispose);

      var notifyCount = 0;
      var loadCount = 0;
      final controller = SpreadSplitController(
        imageProviderBuilder: (rawIndex) => _ControlledTestImageProvider(
          'rtl_flip_$rawIndex',
          syncImage: spreadImg,
          onLoadCalled: () => loadCount++,
        ),
        onDecisionsUpdated: (_, __) => notifyCount++,
      );
      addTearDown(controller.dispose);

      controller.configure(
        strategy: SpreadSplitStrategy.fixedRatio,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
        splitRightToLeft: resolveSpreadSplitRightToLeft(
          ReaderMode.galleryRightToLeft,
          SpreadSplitOrder.auto,
        ),
      );
      controller.updateWindow(centerRawIndex: 0, totalImages: 1);
      expect(loadCount, 1);
      expect(controller.splitRightToLeft, isTrue);

      final revBefore = controller.configRevision;
      final notifyBefore = notifyCount;
      controller.configure(
        strategy: SpreadSplitStrategy.fixedRatio,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
        splitRightToLeft: resolveSpreadSplitRightToLeft(
          ReaderMode.galleryLeftToRight,
          SpreadSplitOrder.auto,
        ),
      );

      expect(controller.splitRightToLeft, isFalse);
      expect(controller.configRevision, revBefore + 1);
      expect(notifyCount, notifyBefore + 1);
      expect(controller.imageSizes[0], const Size(200, 100));
      expect(loadCount, 1);
    });

    testWidgets(
        'configure with notify: false updates config and decisions without firing onDecisionsUpdated',
        (tester) async {
      final spreadImg = await tester.runAsync(() => _makeTestImage(200, 100));
      addTearDown(spreadImg!.dispose);

      var notifyCount = 0;
      final controller = SpreadSplitController(
        imageProviderBuilder: (rawIndex) => _ControlledTestImageProvider(
          'silent_$rawIndex',
          syncImage: spreadImg,
        ),
        onDecisionsUpdated: (_, __) => notifyCount++,
      );
      addTearDown(controller.dispose);

      controller.configure(
        strategy: SpreadSplitStrategy.fixedRatio,
        order: SpreadSplitOrder.auto,
        offset: 0.0,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
      );
      controller.updateWindow(centerRawIndex: 0, totalImages: 1);
      final notifyBefore = notifyCount;
      final revBefore = controller.configRevision;

      controller.configure(
        strategy: SpreadSplitStrategy.fixedRatio,
        order: SpreadSplitOrder.leftToRight,
        offset: 0.1,
        aspectRatioThreshold: 1.2,
        layoutSupported: true,
        notify: false,
      );

      expect(controller.configRevision, revBefore + 1);
      expect(controller.order, SpreadSplitOrder.leftToRight);
      expect(controller.splitDecisions[0]?.splitX, closeTo(0.6, 1e-9));
      expect(notifyCount, notifyBefore);
    });
  });

  group('Stage 1B Gallery & Continuous Reader integration', () {
    late io.Directory tempDir;
    late List<String> imageKeys;

    setUp(() async {
      tempDir = await io.Directory.systemTemp.createTemp('venera_spread_1b_');
      imageKeys = [
        await _writeTempPngFile(tempDir, 'p1_portrait', 80, 120),
        await _writeTempPngFile(tempDir, 'p2_spread', 200, 100),
        await _writeTempPngFile(tempDir, 'p3_portrait', 80, 120),
      ];
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    ComicSource createLocalSource(String key) {
      return ComicSource(
        'Test Spread Source',
        key,
        null,
        null,
        null,
        null,
        const [],
        null,
        null,
        (cid) async => Res(ComicDetails.fromJson({
          'title': 'Spread Comic',
          'sourceKey': key,
          'comicId': cid,
          'cover': imageKeys.first,
          'tags': <String, dynamic>{},
          'chapters': {'c1': 'Chapter 1'},
        })),
        null,
        (cid, chapterId) async => Res(imageKeys),
        null,
        null,
        'spread_test.js',
        'https://example.com',
        '1.0',
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        false,
        false,
        null,
        null,
      );
    }

    testWidgets(
        'Gallery: splits wide image, isolates left/right PhotoViewControllers, aligns maxPage & History physical page',
        (tester) async {
      const sourceKey = 'test_spread_gallery_src';
      const cid = 'test_spread_gallery_cid';
      appdata.settings['eventsEnabled'] = false;
      appdata.settings['readerMode'] = 'galleryLeftToRight';
      appdata.settings['spreadSplitStrategy'] = 1;
      appdata.settings['spreadSplitOrder'] = 0;
      appdata.settings['spreadSplitOffset'] = 0.0;
      appdata.settings['spreadSplitAspectRatioThreshold'] = 1.2;
      appdata.settings['enablePageAnimation'] = false;

      ComicSourceManager().add(createLocalSource(sourceKey));
      addTearDown(() {
        ComicSourceManager().remove(sourceKey);
        appdata.settings['spreadSplitStrategy'] = 0;
      });

      final history = History.fromModel(
        model: _TestHistoryModel(
          id: cid,
          title: 'Spread Comic',
          subtitle: 'Sub',
          cover: imageKeys.first,
          sourceKey: sourceKey,
        ),
        ep: 1,
        page: 1,
      );

      await app_io.overrideIO(() async {
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: GlobalKey<NavigatorState>(),
            builder: (context, c) => WindowFrame(c ?? const SizedBox()),
            home: Scaffold(
              body: Reader(
                type: ComicType.fromKey(sourceKey),
                cid: cid,
                name: 'Spread Comic',
                chapters: const ComicChapters({'c1': 'Chapter 1'}),
                history: history,
                initialChapter: 1,
                initialPage: 1,
                author: 'Author',
                tags: const [],
              ),
            ),
          ),
        );
        await tester.pump();
        final readerState = tester.state<ReaderState>(find.byType(Reader));
        for (var i = 0; i < 40 && readerState.visibleScreenCount != 4; i++) {
          await tester.runAsync(
            () => Future.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        // 3 raw images -> image 1 (200x100) split into 2 -> 4 visible screens
        expect(
          readerState.visibleScreenCount,
          4,
          reason:
              'sizes=${readerState.spreadSplitController.imageSizes}, decisions=${readerState.spreadSplitController.splitDecisions}, pending=${readerState.debugPendingSpreadSplitRecompute}, interacting=${readerState.debugIsUserInteracting}, active=${readerState.spreadSplitController.isActive}',
        );
        expect(readerState.maxPage, 4);
        expect(readerState.images?.length, 3);
        expect(history.maxPage, 3);

        // Move to screen 2 (left half of raw image 1) and check independent controller & history page
        readerState.toPage(2);
        await tester.pump(const Duration(milliseconds: 50));
        expect(readerState.page, 2);
        expect(history.page, 2); // 1-based physical page for raw index 1
        expect(readerState.getPhysicalIndicesForDisplayPage(2), [2]);
        expect(readerState.getPhysicalIndicesForDisplayPage(3), [2]);

        final leftCtrl = tester.widget<PhotoView>(find.byType(PhotoView)).controller!;
        leftCtrl.scale = 3.0;
        await tester.pump();
        expect(leftCtrl.scale, closeTo(3.0, 0.01));

        readerState.toPage(3);
        await tester.pump(const Duration(milliseconds: 50));
        expect(readerState.page, 3);
        expect(history.page, 2); // Still raw physical page 2!
        final rightCtrl = tester.widget<PhotoView>(find.byType(PhotoView)).controller!;
        expect(identical(leftCtrl, rightCtrl), isFalse);
        expect(rightCtrl.scale, isNot(closeTo(3.0, 0.01)));

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      });
    });

    testWidgets(
        'Continuous: renders split pages and restores scroll anchor including negative itemLeadingEdge',
        (tester) async {
      const sourceKey = 'test_spread_continuous_src';
      const cid = 'test_spread_continuous_cid';
      appdata.settings['eventsEnabled'] = false;
      appdata.settings['readerMode'] = 'continuousTopToBottom';
      appdata.settings['spreadSplitStrategy'] = 0; // Start off, then enable after scrolling
      appdata.settings['spreadSplitOrder'] = 0;
      appdata.settings['spreadSplitOffset'] = 0.0;
      appdata.settings['spreadSplitAspectRatioThreshold'] = 1.2;

      ComicSourceManager().add(createLocalSource(sourceKey));
      addTearDown(() {
        ComicSourceManager().remove(sourceKey);
        appdata.settings['spreadSplitStrategy'] = 0;
        appdata.settings['readerMode'] = 'galleryLeftToRight';
      });

      final history = History.fromModel(
        model: _TestHistoryModel(
          id: cid,
          title: 'Spread Continuous',
          subtitle: 'Sub',
          cover: imageKeys.first,
          sourceKey: sourceKey,
        ),
        ep: 1,
        page: 1,
      );

      await app_io.overrideIO(() async {
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: GlobalKey<NavigatorState>(),
            builder: (context, c) => WindowFrame(c ?? const SizedBox()),
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 300,
                child: Reader(
                  type: ComicType.fromKey(sourceKey),
                  cid: cid,
                  name: 'Spread Continuous',
                  chapters: const ComicChapters({'c1': 'Chapter 1'}),
                  history: history,
                  initialChapter: 1,
                  initialPage: 1,
                  author: 'Author',
                  tags: const [],
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final readerState = tester.state<ReaderState>(find.byType(Reader));
        for (var i = 0; i < 40 && readerState.visibleScreenCount != 3; i++) {
          await tester.runAsync(
            () => Future.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(readerState.visibleScreenCount, 3);

        // Wait for ComicImage items to finish initial decode (leave 300px placeholder)
        for (var i = 0;
            i < 20 &&
                (find.byType(ComicImage).evaluate().isEmpty ||
                    tester.getSize(find.byType(ComicImage).first).height ==
                        300.0);
            i++) {
          await tester.runAsync(
            () => Future.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }

        // Scroll slightly so item 1 (315px tall in 300px viewport) has negative itemLeadingEdge.
        await tester.drag(find.byType(Reader), const Offset(0, -180));
        await tester.pump(const Duration(milliseconds: 400));

        final beforeTop = tester.getTopLeft(find.byType(ComicImage).first).dy;
        expect(beforeTop, lessThan(0.0));

        // Enable fixedRatio split while scrolled (tests negative leadingEdge relayout without throwing)
        appdata.settings['spreadSplitStrategy'] = 1;
        readerState.onSpreadSplitConfigChanged();
        for (var i = 0; i < 40 && readerState.visibleScreenCount != 4; i++) {
          await tester.runAsync(
            () => Future.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        // Pump post-frame callbacks for itemScrollController.jumpTo + scrollController.jumpTo
        await tester.pump();
        await tester.pump();
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(
          readerState.visibleScreenCount,
          4,
          reason:
              'sizes=${readerState.spreadSplitController.imageSizes}, decisions=${readerState.spreadSplitController.splitDecisions}, pending=${readerState.debugPendingSpreadSplitRecompute}, interacting=${readerState.debugIsUserInteracting}, active=${readerState.spreadSplitController.isActive}',
        );
        expect(readerState.maxPage, 4);
        final afterTop = tester.getTopLeft(find.byType(ComicImage).first).dy;
        expect(afterTop, closeTo(beforeTop, 5.0));

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      });
    });

    testWidgets(
        'ReaderSettings exposes only Strategy 0/1, order when != 0, and offset when == 1',
        (tester) async {
      appdata.settings['spreadSplitStrategy'] = 0;
      appdata.settings['spreadSplitOrder'] = 0;
      appdata.settings['spreadSplitOffset'] = 0.0;
      addTearDown(() {
        appdata.settings['spreadSplitStrategy'] = 0;
        appdata.settings['spreadSplitOrder'] = 0;
        appdata.settings['spreadSplitOffset'] = 0.0;
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReaderSettings(onChanged: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Auto split double page'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Auto split double page'), findsOneWidget);
      expect(find.text('Off (Original)'), findsOneWidget);

      // Switch to strategy 1 via settings UI
      await tester.tap(find.text('Auto split double page'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fixed Ratio Split').last);
      await tester.pumpAndSettle();

      expect(appdata.settings['spreadSplitStrategy'], 1);
      expect(find.text('Split reading order'), findsOneWidget);
      expect(find.text('Split seam offset'), findsOneWidget);
    });
  });
}
