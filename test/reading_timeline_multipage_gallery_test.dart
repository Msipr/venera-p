import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/reading_timeline/entry_editor_page.dart';
import 'package:venera/pages/reading_timeline/reader_page_extractor.dart';
import 'package:venera/pages/reading_timeline/reader_timeline_context.dart';
import 'package:venera/pages/reading_timeline/widgets/attachment_gallery.dart';

final Uint8List _validPngBytes = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

Future<void> _pumpAsyncWork(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
    final hasProgress =
        find.byType(LinearProgressIndicator).evaluate().isNotEmpty ||
        find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
    if (!hasProgress && i >= 2) break;
  }
  await tester.pumpAndSettle();
}

void main() {
  late Directory tempRoot;
  late ReadingTimelineManager manager;

  setUp(() async {
    tempRoot = Directory.systemTemp.createTempSync('rt_multipage_gallery_');
    manager = ReadingTimelineManager.custom(
      dbPath: p.join(tempRoot.path, 'reading_timeline.db'),
      mediaRootPath: p.join(tempRoot.path, 'reading_timeline_media'),
    );
    await manager.init();
  });

  tearDown(() {
    manager.disposeManager();
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  group('ReadingPageRangeParser', () {
    test('parses comma, space, range combinations, sorts and deduplicates to 0-based rawIdx', () {
      expect(
        ReadingPageRangeParser.parse('3, 5, 8', totalPages: 10),
        [2, 4, 7],
      );
      expect(
        ReadingPageRangeParser.parse('3 5 8', totalPages: 10),
        [2, 4, 7],
      );
      expect(
        ReadingPageRangeParser.parse('3-5', totalPages: 10),
        [2, 3, 4],
      );
      expect(
        ReadingPageRangeParser.parse('8, 3-5, 1, 4', totalPages: 10),
        [0, 2, 3, 4, 7],
      );
    });

    test('rejects reverse ranges, out-of-bounds endpoints, and invalid tokens before expansion', () {
      expect(
        () => ReadingPageRangeParser.parse('5-3', totalPages: 10),
        throwsFormatException,
      );
      expect(
        () => ReadingPageRangeParser.parse('0, 2', totalPages: 10),
        throwsFormatException,
      );
      expect(
        () => ReadingPageRangeParser.parse('1-999999999', totalPages: 10),
        throwsFormatException,
      );
      expect(
        () => ReadingPageRangeParser.parse('3, abc', totalPages: 10),
        throwsFormatException,
      );
    });
  });

  group('Reader Multi-Page Attachment, Dedup, Capacity & CacheMiss Tolerance', () {
    ReaderTimelineContext buildReaderContext({int totalPages = 12}) {
      return ReaderTimelineContext.buildFromState(
        sourceKey: 'picacg',
        comicId: 'c1',
        comicTitleSnapshot: 'Multi-Page Comic',
        chapters: ComicChapters({'ch1': '第一话'}),
        flatChapter1Based: 1,
        readingModeKey: 'galleryLeftToRight',
        isContinuous: false,
        isGalleryRtl: false,
        displayScreenIndex1Based: 2,
        visibleScreenRawIndices: const [
          [0],
          [1, 2],
          [3, 4],
        ],
        images: List.generate(totalPages, (i) => 'https://example.com/p${i + 1}.png'),
      );
    }

    testWidgets('fetches uncached pages via injected callback -> decrypts -> validates, isolates failures, and discards in-flight safely', (tester) async {
      final ctx = buildReaderContext(totalPages: 12);
      final completerP7 = Completer<Uint8List?>();
      final fetchCalls = <String>[];

      final extractor = ReaderPageImageExtractor(
        readDiskCacheBytes: (cacheKey) async {
          final p2Key = ReaderPageImageExtractor.buildCacheKey(
            imageKey: 'https://example.com/p2.png',
            sourceKey: 'picacg',
            cid: 'c1',
            eid: 'ch1',
          );
          return cacheKey == p2Key ? _validPngBytes : null;
        },
        fetchRemoteBytes: ({
          required String imageKey,
          required String? sourceKey,
          required String cid,
          required String eid,
        }) async {
          fetchCalls.add(imageKey);
          if (imageKey.endsWith('/p3.png')) {
            return _validPngBytes;
          }
          if (imageKey.endsWith('/p4.png')) {
            // Invalid/undecodable bytes -> must be blocked!
            return Uint8List.fromList([1, 2, 3, 4]);
          }
          if (imageKey.endsWith('/p7.png')) {
            return completerP7.future;
          }
          return null;
        },
        isCustomProcessingEnabled: () => true,
        customProcessingScript: () => 'function processImage(b) { return b; }',
        runCustomProcessing: ({
          required Uint8List imageBytes,
          required String cid,
          required String eid,
          required int page,
          required String? sourceKey,
          required String script,
        }) async {
          return imageBytes;
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  ReadingEntryEditorPage.show(
                    context,
                    manager: manager,
                    readerContext: ctx,
                    pageImageExtractor: extractor,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Toggle ON -> P2 from cache.
      await tester.tap(find.byKey(const ValueKey('reader_attach_page_toggle')));
      await _pumpAsyncWork(tester);
      expect(find.text('附件 (1/10)'), findsOneWidget);

      // Request P3 (valid remote), P4 (corrupt remote), P5 (null remote) in one batch.
      await tester.enterText(
        find.byKey(const ValueKey('reader_custom_pages_input')),
        '2, 3-5',
      );
      await tester.tap(find.byKey(const ValueKey('reader_custom_pages_add_button')));
      await _pumpAsyncWork(tester);

      // P2 deduplicated, P3 downloaded & staged, P4 & P5 failed without empty attachments.
      expect(find.text('附件 (2/10)'), findsOneWidget);
      expect(fetchCalls, contains('https://example.com/p3.png'));
      expect(fetchCalls, isNot(contains('https://example.com/p2.png')));
      expect(find.textContaining('P4、P5'), findsOneWidget);

      // Start an in-flight download for P7, then discard BEFORE it resolves!
      await tester.enterText(
        find.byKey(const ValueKey('reader_custom_pages_input')),
        '7',
      );
      await tester.tap(find.byKey(const ValueKey('reader_custom_pages_add_button')));
      await tester.pump();
      // Re-entering '7' while P7 is in-flight must NOT trigger a second concurrent fetch!
      await tester.enterText(
        find.byKey(const ValueKey('reader_custom_pages_input')),
        '7',
      );
      await tester.tap(find.byKey(const ValueKey('reader_custom_pages_add_button')));
      await tester.pump();
      expect(
        fetchCalls.where((u) => u.endsWith('/p7.png')).length,
        1,
      );

      // Discard editor while P7 is still pending.
      await tester.tap(find.text('放弃'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('editor_discard_confirm')));
      await tester.pumpAndSettle();

      // Resolve late P7 download AFTER discard -> must NOT create any staging files!
      completerP7.complete(_validPngBytes);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pumpAndSettle();

      final stagingDir = Directory(p.join(tempRoot.path, 'reading_timeline_media', 'staging'));
      if (stagingDir.existsSync()) {
        expect(stagingDir.listSync(), isEmpty);
      }
      expect(manager.listEntries(const ReadingEntryQuery()).items, isEmpty);
    });

    testWidgets('pre-checks capacity (staged = 8) before extracting 4 pages', (tester) async {
      final ctx = buildReaderContext(totalPages: 12);
      var extractCalls = 0;
      final extractor = ReaderPageImageExtractor(
        readDiskCacheBytes: (_) async {
          extractCalls++;
          return _validPngBytes;
        },
        imageProbe: (_, _) async => (width: 1, height: 1),
        isCustomProcessingEnabled: () => false,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  ReadingEntryEditorPage.show(
                    context,
                    manager: manager,
                    readerContext: ctx,
                    pageImageExtractor: extractor,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Toggle ON (extracts P2) + custom input "1, 3-8" -> total 8 staged attachments.
      await tester.tap(find.byKey(const ValueKey('reader_attach_page_toggle')));
      await _pumpAsyncWork(tester);
      await tester.enterText(
        find.byKey(const ValueKey('reader_custom_pages_input')),
        '1, 3-8',
      );
      await tester.tap(find.byKey(const ValueKey('reader_custom_pages_add_button')));
      await _pumpAsyncWork(tester);
      expect(find.text('附件 (8/10)'), findsOneWidget);

      final callsBefore = extractCalls;
      // Try adding 4 more pages (9-12) -> must be blocked BEFORE extraction!
      await tester.enterText(
        find.byKey(const ValueKey('reader_custom_pages_input')),
        '9-12',
      );
      await tester.tap(find.byKey(const ValueKey('reader_custom_pages_add_button')));
      await tester.pumpAndSettle();

      expect(extractCalls, callsBefore);
      expect(find.text('附件 (8/10)'), findsOneWidget);
      expect(find.textContaining('最多还能添加 2 张'), findsOneWidget);
    });
  });

  group('Smart Multi-Image Attachment Gallery', () {
    testWidgets('renders 1, 2, 3, 7 portrait & mixed aspect images without grey shell or cropping, scales proportionally, and uses dpr-scaled cacheWidth', (tester) async {
      final imgFile = File(p.join(tempRoot.path, 'sample.png'))
        ..writeAsBytesSync(_validPngBytes);

      final sevenPortrait = List.generate(
        7,
        (i) => TimelineMediaItem(
          id: 'p_$i',
          resolvedAbsPath: imgFile.path,
          width: 720,
          height: 1080,
          mimeType: 'image/png',
        ),
      );
      final mixedItems = [
        TimelineMediaItem(
          id: 'm1',
          resolvedAbsPath: imgFile.path,
          width: 1600,
          height: 900,
          mimeType: 'image/png',
        ),
        TimelineMediaItem(
          id: 'm2',
          resolvedAbsPath: imgFile.path,
          width: 600,
          height: 2400,
          mimeType: 'image/png',
        ),
        TimelineMediaItem(
          id: 'm3',
          resolvedAbsPath: p.join(tempRoot.path, 'missing.png'),
          width: 800,
          height: 800,
          mimeType: 'image/png',
        ),
        TimelineMediaItem(
          id: 'm4',
          resolvedAbsPath: imgFile.path,
          width: 1000,
          height: 1200,
          mimeType: 'image/png',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(devicePixelRatio: 2.5),
            child: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 320,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TimelineAttachmentPreview(items: sevenPortrait.sublist(0, 1)),
                          const SizedBox(height: 8),
                          TimelineAttachmentPreview(items: sevenPortrait.sublist(0, 2)),
                          const SizedBox(height: 8),
                          TimelineAttachmentPreview(items: sevenPortrait.sublist(0, 3)),
                          const SizedBox(height: 8),
                          TimelineAttachmentPreview(items: sevenPortrait),
                          const SizedBox(height: 8),
                          TimelineAttachmentPreview(items: mixedItems),
                        ],
                      ),
                    ),
                    SizedBox(
                      width: 500,
                      child: TimelineAttachmentPreview(items: sevenPortrait),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      // Missing image m3 shows isolated placeholder without breaking other images.
      expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);

      // Verify valid image cards have transparent Material (no grey outer shell),
      // preserve true aspect ratio on their SizedBox, and scale cacheWidth by dpr.
      final validCard = tester.widget<Material>(
        find.ancestor(
          of: find.byKey(const ValueKey('attachment_card_p_0')).first,
          matching: find.byType(Material),
        ).first,
      );
      expect(validCard.color, Colors.transparent);

      final m1Box = tester.getSize(find.byKey(const ValueKey('attachment_card_m1')));
      expect((m1Box.width / m1Box.height - (1600 / 900)).abs(), lessThan(0.02));

      final multiImages = tester.widgetList<Image>(
        find.descendant(
          of: find.byKey(const ValueKey('attachment_multi_grid')).last,
          matching: find.byType(Image),
        ),
      );
      for (final img in multiImages) {
        expect(img.fit, BoxFit.contain);
        final provider = img.image as ResizeImage;
        expect(provider.width, greaterThanOrEqualTo(64));
      }
    });
  });
}
