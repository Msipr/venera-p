import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/pages/reader/margin_profile.dart';
import 'package:venera/pages/reader/reader_background.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

Uint8List _makeRgba(
  int width,
  int height, {
  int r = 255,
  int g = 255,
  int b = 255,
}) {
  final Uint8List rgba = Uint8List(width * height * 4);
  for (int i = 0; i < rgba.length; i += 4) {
    rgba[i] = r;
    rgba[i + 1] = g;
    rgba[i + 2] = b;
    rgba[i + 3] = 255;
  }
  return rgba;
}

void _fillRect(
  Uint8List rgba,
  int width,
  int height,
  int x0,
  int y0,
  int x1,
  int y1, {
  int r = 20,
  int g = 20,
  int b = 20,
}) {
  final int sx = x0 < 0 ? 0 : x0;
  final int ex = x1 > width ? width : x1;
  final int sy = y0 < 0 ? 0 : y0;
  final int ey = y1 > height ? height : y1;
  for (int y = sy; y < ey; y++) {
    for (int x = sx; x < ex; x++) {
      final int off = (y * width + x) * 4;
      rgba[off] = r;
      rgba[off + 1] = g;
      rgba[off + 2] = b;
      rgba[off + 3] = 255;
    }
  }
}

void _drawFramedComic(
  Uint8List rgba,
  int width,
  int height, {
  required int left,
  required int right,
  required int top,
  required int bottom,
}) {
  _fillRect(rgba, width, height, left, top, right + 1, top + 3);
  _fillRect(rgba, width, height, left, bottom - 2, right + 1, bottom + 1);
  _fillRect(rgba, width, height, left, top, left + 3, bottom + 1);
  _fillRect(rgba, width, height, right - 2, top, right + 1, bottom + 1);
  for (int y = top + 10; y < bottom - 8; y += 12) {
    for (int x = left + 10; x <= right - 10; x += 10) {
      _fillRect(rgba, width, height, x, y, x + 4, y + 6, r: 30, g: 30, b: 30);
    }
  }
}

void main() {
  group('Layer 1: extractReliablePaperColor & column mapping', () {
    test('synthetic RGBA extracts paper color for white, off-white, margin-priority, near-blank, flush, and bleed; null for dark/color', () {
      const int w = 240;
      const int h = 300;

      // 1. Pure white page
      final Uint8List whitePage = _makeRgba(w, h, r: 255, g: 255, b: 255);
      _drawFramedComic(whitePage, w, h, left: 30, right: 225, top: 20, bottom: 279);
      expect(
        extractReliablePaperColor(rgba: whitePage, width: w, height: h),
        0xFFFFFFFF,
      );

      // 2. Off-white page (245, 243, 238)
      final Uint8List offWhite = _makeRgba(w, h, r: 245, g: 243, b: 238);
      _drawFramedComic(offWhite, w, h, left: 20, right: 220, top: 20, bottom: 279);
      expect(
        extractReliablePaperColor(rgba: offWhite, width: w, height: h),
        0xFFF5F3EE,
      );

      // 3. Grayish paper (220, 218, 214) + huge pure-white speech bubbles -> prefers marginPaperColor
      final Uint8List grayWithBubbles = _makeRgba(w, h, r: 220, g: 218, b: 214);
      _fillRect(grayWithBubbles, w, h, 24, 15, 228, 285, r: 25, g: 25, b: 25);
      _fillRect(grayWithBubbles, w, h, 28, 19, 224, 281, r: 255, g: 255, b: 255);
      for (int y = 40; y < 260; y += 22) {
        _fillRect(grayWithBubbles, w, h, 90, y, 160, y + 6, r: 20, g: 20, b: 20);
      }
      final int? grayEst = extractReliablePaperColor(
        rgba: grayWithBubbles,
        width: w,
        height: h,
      );
      expect(grayEst, 0xFFDCDAD6);

      // 4. Near-blank page (noContentBounds) -> still returns reliable paper color
      final Uint8List nearBlank = _makeRgba(w, h, r: 248, g: 246, b: 240);
      _drawFramedComic(nearBlank, w, h, left: 36, right: 203, top: 260, bottom: 278);
      expect(
        extractReliablePaperColor(rgba: nearBlank, width: w, height: h),
        0xFFF8F6F0,
      );

      // 5. Both-sides-flush page -> still returns reliable paper color
      final Uint8List bothFlush = _makeRgba(w, h, r: 250, g: 250, b: 248);
      _drawFramedComic(bothFlush, w, h, left: 0, right: w - 1, top: 0, bottom: h - 1);
      expect(
        extractReliablePaperColor(rgba: bothFlush, width: w, height: h),
        0xFFFAFAF8,
      );

      // 6. Single-side bleed page -> still returns reliable paper color
      final Uint8List singleBleed = _makeRgba(w, h, r: 246, g: 244, b: 242);
      _drawFramedComic(singleBleed, w, h, left: 0, right: 215, top: 20, bottom: 279);
      expect(
        extractReliablePaperColor(rgba: singleBleed, width: w, height: h),
        0xFFF6F4F2,
      );

      // 7. Black background page -> null
      final Uint8List blackPage = _makeRgba(w, h, r: 18, g: 18, b: 18);
      _fillRect(blackPage, w, h, 70, 100, 130, 118, r: 240, g: 240, b: 240);
      expect(
        extractReliablePaperColor(rgba: blackPage, width: w, height: h),
        isNull,
      );

      // 8. Saturated colored page -> null
      final Uint8List colorPage = _makeRgba(w, h, r: 120, g: 185, b: 240);
      _drawFramedComic(colorPage, w, h, left: 20, right: 219, top: 20, bottom: 279);
      expect(
        extractReliablePaperColor(rgba: colorPage, width: w, height: h),
        isNull,
      );
    });

    test('three page types map column bounds and MarginBindingSide accurately', () {
      const int totalW = 480;
      const int h = 300;

      // Single unsplit / unsplit spread original
      final ReaderPageColumnMapping unsplit = resolveReaderPageColumnMapping(
        imageWidth: totalW,
      );
      expect(unsplit.colStart, 0);
      expect(unsplit.colEnd, totalW);
      expect(unsplit.bindingSide, MarginBindingSide.none);

      // Split left logical page (cropLeft = 0.0 -> bindingSide = right)
      final ReaderPageColumnMapping splitLeft = resolveReaderPageColumnMapping(
        imageWidth: totalW,
        cropLeft: 0.0,
        cropRight: 0.48,
      );
      expect(splitLeft.colStart, 0);
      expect(splitLeft.colEnd, (0.48 * totalW).round());
      expect(splitLeft.bindingSide, MarginBindingSide.right);

      // Split right logical page (cropRight = 1.0 -> bindingSide = left)
      final ReaderPageColumnMapping splitRight = resolveReaderPageColumnMapping(
        imageWidth: totalW,
        cropLeft: 0.52,
        cropRight: 1.0,
      );
      expect(splitRight.colStart, (0.52 * totalW).round());
      expect(splitRight.colEnd, totalW);
      expect(splitRight.bindingSide, MarginBindingSide.left);

      // Mixed spread: left half off-white (245, 243, 238), right half saturated orange
      final Uint8List spread = _makeRgba(totalW, h, r: 245, g: 243, b: 238);
      _drawFramedComic(spread, totalW, h, left: 24, right: 215, top: 20, bottom: 279);
      _fillRect(spread, totalW, h, 240, 0, totalW, h, r: 241, g: 145, b: 9);

      expect(
        extractReliablePaperColor(
          rgba: spread,
          width: totalW,
          height: h,
          cropLeft: 0.0,
          cropRight: 0.5,
        ),
        0xFFF5F3EE,
      );
      expect(
        extractReliablePaperColor(
          rgba: spread,
          width: totalW,
          height: h,
          cropLeft: 0.5,
          cropRight: 1.0,
        ),
        isNull,
      );
    });

    test('invalid inputs safely return null without throwing', () {
      expect(
        extractReliablePaperColor(rgba: Uint8List(0), width: 0, height: 100),
        isNull,
      );
      expect(
        extractReliablePaperColor(rgba: Uint8List(100), width: 200, height: 200),
        isNull,
      );
      expect(
        extractReliablePaperColor(
          rgba: _makeRgba(200, 200),
          width: 200,
          height: 200,
          cropLeft: 0.6,
          cropRight: 0.4,
        ),
        isNull,
      );
    });
  });

  group('Layer 2: ReaderBackgroundState caching, async race & mode 0/1/2', () {
    test('mode 0 always returns null and blocks scheduling', () {
      final ReaderBackgroundState state = ReaderBackgroundState();
      final String tok = state.startSession(comicId: 'c1', sourceKey: 's1', chapterKey: 'ch1');
      state.setMode(ReaderBackgroundMode.off);
      state.setActivePageKey('p1');

      expect(state.tryBeginAnalysis(tok, 'p1'), isFalse);
      expect(state.resolveDisplayColor(), isNull);
    });

    test('late page 10 result in mode 1 updates cache & mode 2 without overwriting active page 30', () {
      final ReaderBackgroundState state = ReaderBackgroundState();
      final String tok = state.startSession(comicId: 'c1', sourceKey: 's1', chapterKey: 'ch1');
      state.setMode(ReaderBackgroundMode.followCurrentPage);

      // Start on page 10
      state.setActivePageKey('p10');
      expect(state.tryBeginAnalysis(tok, 'p10'), isTrue);

      // Fast scroll to page 30 before page 10 completes
      state.setActivePageKey('p30');
      expect(state.resolveDisplayColor(), isNull);

      // Late completion for page 10 arrives
      final bool committed = state.commitAnalysisResult(
        sessionToken: tok,
        pageKey: 'p10',
        paperColor: 0xFFF5F3EE,
      );
      expect(committed, isTrue);
      expect(state.getCachedColor('p10'), 0xFFF5F3EE);
      expect(state.reliableSampleCount, 1);

      // Mode 1 must still reflect active page 30 (null, not overwritten by p10)
      expect(state.resolveDisplayColor(), isNull);

      // Switching to mode 2 immediately exposes p10's unified median
      state.setMode(ReaderBackgroundMode.unifiedChapter);
      expect(state.resolveDisplayColor(), 0xFFF5F3EE);
    });

    test('stale session results after chapter switch, comic switch, or reopen are completely discarded', () {
      final ReaderBackgroundState state = ReaderBackgroundState();
      final String oldToken = state.startSession(
        comicId: 'comicA',
        sourceKey: 'src',
        chapterKey: 'ep1',
      );
      state.setMode(ReaderBackgroundMode.unifiedChapter);
      expect(state.tryBeginAnalysis(oldToken, 'p1'), isTrue);

      // Reopen same chapter -> new session token
      final String reopenToken = state.startSession(
        comicId: 'comicA',
        sourceKey: 'src',
        chapterKey: 'ep1',
      );
      expect(reopenToken, isNot(oldToken));
      expect(
        state.commitAnalysisResult(
          sessionToken: oldToken,
          pageKey: 'p1',
          paperColor: 0xFFF0EFEA,
        ),
        isFalse,
      );
      expect(state.cachedPageCount, 0);
      expect(state.reliableSampleCount, 0);
      expect(state.resolveDisplayColor(), isNull);

      // Switch comic / chapter
      final String nextChapterToken = state.startSession(
        comicId: 'comicB',
        sourceKey: 'src',
        chapterKey: 'ep2',
      );
      expect(
        state.commitAnalysisResult(
          sessionToken: reopenToken,
          pageKey: 'p2',
          paperColor: 0xFFFFFFFF,
        ),
        isFalse,
      );
      expect(state.cachedPageCount, 0);
      expect(state.tryBeginAnalysis(nextChapterToken, 'p1'), isTrue);
    });

    test('mode 2 computes per-channel median, ignores unreliable pages, enforces hysteresis >= 4, deduplicates keys, and keeps converging past 8 pages', () {
      final ReaderBackgroundState state = ReaderBackgroundState();
      final String tok = state.startSession(comicId: 'c', sourceKey: 's', chapterKey: 'ch');
      state.setMode(ReaderBackgroundMode.unifiedChapter);

      // First reliable sample takes effect immediately
      state.commitAnalysisResult(sessionToken: tok, pageKey: 'p1', paperColor: 0xFFF0F0F0);
      expect(state.resolveDisplayColor(), 0xFFF0F0F0);

      // Unreliable null sample does not pollute statistics
      state.commitAnalysisResult(sessionToken: tok, pageKey: 'p2', paperColor: null);
      expect(state.reliableSampleCount, 1);
      expect(state.resolveDisplayColor(), 0xFFF0F0F0);

      // Add p3 = (242, 242, 242), p4 = (242, 242, 242) -> median becomes (242,242,242), delta=2 < 4 -> hysteresis keeps 0xFFF0F0F0
      state.commitAnalysisResult(sessionToken: tok, pageKey: 'p3', paperColor: 0xFFF2F2F2);
      state.commitAnalysisResult(sessionToken: tok, pageKey: 'p4', paperColor: 0xFFF2F2F2);
      expect(state.resolveDisplayColor(), 0xFFF0F0F0);

      // Duplicate pageKey report does not double-count weight
      state.commitAnalysisResult(sessionToken: tok, pageKey: 'p3', paperColor: 0xFFF2F2F2);
      expect(state.reliableSampleCount, 3);

      // Push beyond 8 pages with warmer/brighter pages (250, 248, 244) -> delta >= 4 triggers update & continuous convergence
      for (int i = 5; i <= 15; i++) {
        state.commitAnalysisResult(
          sessionToken: tok,
          pageKey: 'p$i',
          paperColor: 0xFFFAF8F4,
        );
      }
      expect(state.reliableSampleCount, 14);
      expect(state.resolveDisplayColor(), 0xFFFAF8F4);
    });
  });

  group('Continuous centered item helper', () {
    test('does not mistake top peeking edge for centered page and handles unsplit spread item', () {
      const List<ReaderViewportItemPosition> positions = <ReaderViewportItemPosition>[
        ReaderViewportItemPosition(index: 0, itemLeadingEdge: -1.0, itemTrailingEdge: -0.9),
        ReaderViewportItemPosition(index: 2, itemLeadingEdge: -0.90, itemTrailingEdge: 0.08),
        ReaderViewportItemPosition(index: 3, itemLeadingEdge: 0.08, itemTrailingEdge: 0.98),
        ReaderViewportItemPosition(index: 4, itemLeadingEdge: 0.98, itemTrailingEdge: 1.80),
      ];
      expect(resolveCenteredContinuousItemIndex(positions, 10), 3);

      // No item straddling 0.5 -> picks maximum visible overlap inside [0.0, 1.0]
      const List<ReaderViewportItemPosition> gapPositions = <ReaderViewportItemPosition>[
        ReaderViewportItemPosition(index: 1, itemLeadingEdge: -0.70, itemTrailingEdge: 0.25),
        ReaderViewportItemPosition(index: 2, itemLeadingEdge: 0.55, itemTrailingEdge: 1.30),
      ];
      expect(resolveCenteredContinuousItemIndex(gapPositions, 10), 2);
    });
  });

  group('Stage B1.1 fixes: abortAnalysis & non-finite crop guard', () {
    test('abortAnalysis releases in-flight lock without caching null, allowing retry and success', () {
      final ReaderBackgroundState state = ReaderBackgroundState();
      final String tok = state.startSession(comicId: 'c1', sourceKey: 's1', chapterKey: 'ch1');
      state.setMode(ReaderBackgroundMode.followCurrentPage);
      state.setActivePageKey('p1');

      expect(state.tryBeginAnalysis(tok, 'p1'), isTrue);
      // Duplicate scheduling while in-flight is blocked.
      expect(state.tryBeginAnalysis(tok, 'p1'), isFalse);

      // Simulate transient decode failure -> abortAnalysis instead of commitAnalysisResult(..., null).
      state.abortAnalysis(tok, 'p1');
      expect(state.hasCachedResult('p1'), isFalse);
      expect(state.cachedPageCount, 0);
      expect(state.reliableSampleCount, 0);

      // Subsequent revisit can retry and succeed.
      expect(state.tryBeginAnalysis(tok, 'p1'), isTrue);
      expect(
        state.commitAnalysisResult(
          sessionToken: tok,
          pageKey: 'p1',
          paperColor: 0xFFF5F3EE,
        ),
        isTrue,
      );
      expect(state.resolveDisplayColor(), 0xFFF5F3EE);
    });

    test('non-finite cropLeft/cropRight (NaN/Infinity) returns empty range and safe null', () {
      final Uint8List rgba = _makeRgba(200, 200);
      for (final (double l, double r) in <(double, double)>[
        (double.nan, 0.5),
        (0.0, double.nan),
        (double.infinity, 1.0),
        (0.0, double.negativeInfinity),
      ]) {
        final ReaderPageColumnMapping mapping = resolveReaderPageColumnMapping(
          imageWidth: 200,
          cropLeft: l,
          cropRight: r,
        );
        expect(mapping.colStart, 0);
        expect(mapping.colEnd, 0);
        expect(mapping.bindingSide, MarginBindingSide.none);

        expect(
          extractReliablePaperColor(
            rgba: rgba,
            width: 200,
            height: 200,
            cropLeft: l,
            cropRight: r,
          ),
          isNull,
        );
      }
    });
  });

  group('ReaderSettings CustomScrollView.slivers mount & scroll', () {
    late Directory tempDir;

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tempDir = await Directory.systemTemp.createTemp('reader_settings_sliver_');
      App.dataPath = tempDir.path;
      App.cachePath = '${tempDir.path}/cache';
      Directory(App.cachePath).createSync(recursive: true);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (MethodCall methodCall) async => tempDir.path,
      );

      await appdata.init();
      await AppTranslation.init();
    });

    tearDownAll(() {
      try {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    testWidgets('ReaderSettings mounts and scrolls to bottom without RenderViewport Sliver error', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReaderSettings(
              comicId: 'test_cid',
              comicSource: 'test_src',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      Future<void> reveal(String text) async {
        for (
          var i = 0;
          i < 40 && find.text(text).evaluate().isEmpty;
          i++
        ) {
          await tester.drag(
            find.byType(CustomScrollView).first,
            const Offset(0, -300),
          );
          await tester.pump();
        }
        expect(find.text(text), findsOneWidget, reason: text);
      }

      // Settings reorg: margin align is in Page Layout, background in
      // Display & Status (layout comes first in the grouped page).
      await reveal('Not effective (compatibility only)'.tl);
      await tester.tap(
        find.text('Not effective (compatibility only)'.tl).first,
      );
      await tester.pumpAndSettle();
      await reveal('Align page margins'.tl);
      await reveal('Reader background color'.tl);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('Stage B1 render & mode 0/1/2 switching regression', () {
    testWidgets('mode 0/1/2 switching renders reliable paper color, filters orange/dark fallback, and falls back when no reliable color exists', (tester) async {
      const Color darkSurface = Color(0xFF141218);
      final ReaderBackgroundState state = ReaderBackgroundState();
      final ValueNotifier<int?> colorNotifier = ValueNotifier<int?>(null);
      addTearDown(colorNotifier.dispose);
      ReaderBackgroundMode activeMode = ReaderBackgroundMode.off;

      final String tok = state.startSession(
        comicId: 'comic_1',
        sourceKey: 'src_1',
        chapterKey: 'ch_1',
      );

      // Build minimal render mirror of _wrapReaderAnimatedBackground with transparent child layer.
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: const ColorScheme.dark(surface: darkSurface),
          ),
          home: StatefulBuilder(
            builder: (context, setState) {
              return ValueListenableBuilder<int?>(
                valueListenable: colorNotifier,
                child: const ColoredBox(color: Colors.transparent),
                builder: (context, paperColorInt, builtChild) {
                  final bool isOff = activeMode == ReaderBackgroundMode.off;
                  final Color bgColor = (!isOff && paperColorInt != null)
                      ? Color(paperColorInt)
                      : Theme.of(context).colorScheme.surface;
                  return AnimatedContainer(
                    duration: isOff
                        ? Duration.zero
                        : const Duration(milliseconds: 200),
                    color: bgColor,
                    child: builtChild,
                  );
                },
              );
            },
          ),
        ),
      );

      Color currentRenderedColor() {
        final AnimatedContainer container = tester.widget<AnimatedContainer>(
          find.byType(AnimatedContainer),
        );
        return (container.decoration as BoxDecoration).color!;
      }

      // 1. Mode 0 (off) -> always darkSurface
      expect(currentRenderedColor(), darkSurface);

      // 2. Switch to mode 1 before any page completes -> no reliable color fallback (darkSurface)
      activeMode = ReaderBackgroundMode.followCurrentPage;
      state.setMode(activeMode);
      state.setActivePageKey('p_offwhite');
      colorNotifier.value = state.resolveDisplayColor();
      await tester.pumpAndSettle();
      expect(currentRenderedColor(), darkSurface);

      // 3. Reliable off-white page (245, 243, 238) -> extracts 0xFFF5F3EE and renders it
      final Uint8List offWhiteRgba = _makeRgba(240, 300, r: 245, g: 243, b: 238);
      _drawFramedComic(offWhiteRgba, 240, 300, left: 24, right: 215, top: 20, bottom: 279);
      final int? offWhiteColor = extractReliablePaperColor(
        rgba: offWhiteRgba,
        width: 240,
        height: 300,
      );
      expect(offWhiteColor, 0xFFF5F3EE);
      state.commitAnalysisResult(
        sessionToken: tok,
        pageKey: 'p_offwhite',
        paperColor: offWhiteColor,
      );
      colorNotifier.value = state.resolveDisplayColor();
      await tester.pumpAndSettle();
      expect(currentRenderedColor(), const Color(0xFFF5F3EE));

      // 4. Orange cover / colored page -> filtered by white-paper rule (null) -> falls back to darkSurface in mode 1
      final Uint8List orangeRgba = _makeRgba(240, 300, r: 241, g: 145, b: 9);
      _drawFramedComic(orangeRgba, 240, 300, left: 20, right: 219, top: 20, bottom: 279);
      final int? orangeColor = extractReliablePaperColor(
        rgba: orangeRgba,
        width: 240,
        height: 300,
      );
      expect(orangeColor, isNull);
      state.setActivePageKey('p_orange');
      state.commitAnalysisResult(
        sessionToken: tok,
        pageKey: 'p_orange',
        paperColor: orangeColor,
      );
      colorNotifier.value = state.resolveDisplayColor();
      await tester.pumpAndSettle();
      expect(currentRenderedColor(), darkSurface);

      // 5. Switch to mode 2 (unifiedChapter) -> ignores unreliable orange page, uses reliable off-white median
      activeMode = ReaderBackgroundMode.unifiedChapter;
      state.setMode(activeMode);
      colorNotifier.value = state.resolveDisplayColor();
      await tester.pumpAndSettle();
      expect(currentRenderedColor(), const Color(0xFFF5F3EE));

      // 6. Switch back to mode 0 (off) -> immediately reverts to darkSurface
      activeMode = ReaderBackgroundMode.off;
      state.setMode(activeMode);
      colorNotifier.value = state.resolveDisplayColor();
      await tester.pump();
      expect(currentRenderedColor(), darkSurface);
    });
  });
}
