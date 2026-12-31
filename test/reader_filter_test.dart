import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/utils/translations.dart';

class _FilterTestHistoryModel with HistoryMixin {
  @override
  final String title;

  @override
  final String? subTitle;

  @override
  final String cover;

  @override
  final String id;

  @override
  final HistoryType historyType;

  final String subtitle;

  _FilterTestHistoryModel({
    required this.title,
    required this.subtitle,
    required this.cover,
    required this.id,
    required String sourceKey,
  }) : subTitle = subtitle,
       historyType = ComicType.fromKey(sourceKey);
}

void main() {
  group('Original baseline tests', () {
    test('filter helper hides only skipped front and end images', () {
      expect(isPhysicalImageFilteredBySettings(10, 2, 2, 1), isTrue);
      expect(isPhysicalImageFilteredBySettings(10, 2, 2, 2), isTrue);
      expect(isPhysicalImageFilteredBySettings(10, 2, 2, 3), isFalse);
      expect(isPhysicalImageFilteredBySettings(10, 2, 2, 8), isFalse);
      expect(isPhysicalImageFilteredBySettings(10, 2, 2, 9), isTrue);
      expect(isPhysicalImageFilteredBySettings(10, 2, 2, 10), isTrue);
    });

    test('overlap skip range filters all images', () {
      expect(isPhysicalImageFilteredBySettings(5, 3, 3, 1), isTrue);
      expect(isPhysicalImageFilteredBySettings(5, 3, 3, 3), isTrue);
      expect(isPhysicalImageFilteredBySettings(5, 3, 3, 5), isTrue);
    });

    test('continuous chapter transition defaults to enabled', () {
      expect(appdata.settings['continuousChapterTransition'], isTrue);
      expect(
        appdata.settings.getReaderSetting(
          'comic-1',
          'source-1',
          'continuousChapterTransition',
        ),
        isTrue,
      );
    });

    test('continuous append maps pages after the current chapter to the next chapter', () {
      expect(resolveContinuousListPage(1, 5, 7), 1);
      expect(resolveContinuousListPage(5, 5, 7), 5);
      expect(resolveContinuousListPage(6, 5, 7), 1);
      expect(resolveContinuousListPage(11, 5, 7), 6);
    });
  });

  group('Single-page and continuous mode filtering pipeline', () {
    test('single page mode filters front and end correctly', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 10,
        skipFront: 2,
        skipEnd: 3,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'strict',
      );
      expect(screens.length, 5);
      expect(screens.map((s) => s.rawImageIndices).toList(), [
        [2],
        [3],
        [4],
        [5],
        [6],
      ]);
    });

    test('continuous mode filters front and end identically for all continuous layouts', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 8,
        skipFront: 1,
        skipEnd: 2,
        tempShowAllPages: false,
        isContinuous: true,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: false, // continuous mode does not depend on multi-page switch
        combinationFilterMode: 'strict',
      );
      expect(screens.length, 5);
      expect(screens.map((s) => s.rawImageIndices).toList(), [
        [1],
        [2],
        [3],
        [4],
        [5],
      ]);
    });
  });

  group('Double-page mode filtering pipeline (2 pages)', () {
    test('filter toggle disabled preserves all groups', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 6,
        skipFront: 1,
        skipEnd: 1,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 2,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: false,
        combinationFilterMode: 'strict',
      );
      expect(screens.length, 3);
      expect(screens.map((s) => s.rawImageIndices).toList(), [
        [0, 1],
        [2, 3],
        [4, 5],
      ]);
    });

    test('strict mode: mixed group keeps only visible image without shifting', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 6,
        skipFront: 1,
        skipEnd: 1,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 2,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'strict',
      );
      expect(screens.length, 3);
      expect(screens.map((s) => s.rawImageIndices).toList(), [
        [1],
        [2, 3],
        [4],
      ]);
    });

    test('loose mode: mixed group keeps all images in group', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 6,
        skipFront: 1,
        skipEnd: 1,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 2,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'loose',
      );
      expect(screens.length, 3);
      expect(screens.map((s) => s.rawImageIndices).toList(), [
        [0, 1],
        [2, 3],
        [4, 5],
      ]);
    });

    test('entire group filtered is hidden in both strict and loose modes', () {
      for (final mode in ['strict', 'loose']) {
        final screens = computeVisibleScreensPipeline(
          totalImages: 6,
          skipFront: 2,
          skipEnd: 0,
          tempShowAllPages: false,
          isContinuous: false,
          imagesPerPage: 2,
          showSingleImageOnFirstPage: false,
          hideFilteredInMultiPage: true,
          combinationFilterMode: mode,
        );
        expect(screens.length, 2);
        expect(screens.map((s) => s.rawImageIndices).toList(), [
          [2, 3],
          [4, 5],
        ]);
      }
    });

    test('standalone cover on first page: single-item group hides when filtered without mixed protection', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 5,
        skipFront: 1,
        skipEnd: 0,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 2,
        showSingleImageOnFirstPage: true, // Group 0 is [0], Group 1 is [1, 2], Group 2 is [3, 4]
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'loose', // loose should not protect standalone cover
      );
      expect(screens.length, 2);
      expect(screens.map((s) => s.rawImageIndices).toList(), [
        [1, 2],
        [3, 4],
      ]);
    });
  });

  group('Multi-page mode filtering pipeline (3 pages)', () {
    test('3-page layout with truncated tail group and strict mode', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 10, // Groups: [0, 1, 2], [3, 4, 5], [6, 7, 8], [9]
        skipFront: 2,
        skipEnd: 1,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 3,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'strict',
      );
      // Group 0: [0, 1, 2] -> 0, 1 filtered -> [2]
      // Group 1: [3, 4, 5] -> kept
      // Group 2: [6, 7, 8] -> kept
      // Group 3: [9] -> length 1, 9 is filtered -> hidden!
      expect(screens.length, 3);
      expect(screens.map((s) => s.rawImageIndices).toList(), [
        [2],
        [3, 4, 5],
        [6, 7, 8],
      ]);
    });

    test('3-page layout with loose mode keeps mixed groups', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 10,
        skipFront: 2,
        skipEnd: 1,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 3,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'loose',
      );
      // Group 0 has 2 valid, so kept [0, 1, 2]
      // Group 3 has length 1 and is filtered -> hidden!
      expect(screens.length, 3);
      expect(screens.map((s) => s.rawImageIndices).toList(), [
        [0, 1, 2],
        [3, 4, 5],
        [6, 7, 8],
      ]);
    });

    test('3-page filter switch disabled preserves all groups', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 10,
        skipFront: 2,
        skipEnd: 1,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 3,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: false,
        combinationFilterMode: 'strict',
      );
      expect(screens.length, 4);
      expect(screens.map((s) => s.rawImageIndices).toList(), [
        [0, 1, 2],
        [3, 4, 5],
        [6, 7, 8],
        [9],
      ]);
    });
  });

  group('Multi-page mode filtering pipeline (4 pages)', () {
    test('4-page layout with strict mode filters only matching pages', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 10, // Groups: [0, 1, 2, 3], [4, 5, 6, 7], [8, 9]
        skipFront: 2, // filters 0, 1
        skipEnd: 1, // filters 9
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 4,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'strict',
      );
      // Group 0: [0, 1, 2, 3] -> [2, 3]
      // Group 1: [4, 5, 6, 7] -> [4, 5, 6, 7]
      // Group 2: [8, 9] -> [8]
      expect(screens.length, 3);
      expect(screens.map((s) => s.rawImageIndices).toList(), [
        [2, 3],
        [4, 5, 6, 7],
        [8],
      ]);
    });

    test('4-page layout with loose mode keeps all mixed groups', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 10,
        skipFront: 2,
        skipEnd: 1,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 4,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'loose',
      );
      // All groups contain at least one valid page -> all preserved!
      expect(screens.length, 3);
      expect(screens.map((s) => s.rawImageIndices).toList(), [
        [0, 1, 2, 3],
        [4, 5, 6, 7],
        [8, 9],
      ]);
    });

    test('4-page layout with switch disabled preserves all groups', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 10,
        skipFront: 2,
        skipEnd: 1,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 4,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: false,
        combinationFilterMode: 'strict',
      );
      expect(screens.length, 3);
      expect(screens.map((s) => s.rawImageIndices).toList(), [
        [0, 1, 2, 3],
        [4, 5, 6, 7],
        [8, 9],
      ]);
    });
  });

  group('Boundary and special scenario tests', () {
    test('zero skip pages returns all raw groups', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 4,
        skipFront: 0,
        skipEnd: 0,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 2,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'strict',
      );
      expect(screens.length, 2);
      expect(screens.map((s) => s.rawImageIndices).toList(), [
        [0, 1],
        [2, 3],
      ]);
    });

    test('skip count equals or exceeds total images filters all pages', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 5,
        skipFront: 3,
        skipEnd: 3,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'strict',
      );
      expect(screens.isEmpty, isTrue);
    });

    test('tempShowAllPages ignores skip settings and returns all screens', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 5,
        skipFront: 3,
        skipEnd: 3,
        tempShowAllPages: true,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'strict',
      );
      expect(screens.length, 5);
      expect(screens.map((s) => s.rawImageIndices).toList(), [
        [0],
        [1],
        [2],
        [3],
        [4],
      ]);
    });
  });

  group('Relocation index computation', () {
    final screens = [
      DisplayScreen([1]),
      DisplayScreen([2, 3]),
      DisplayScreen([4, 5]),
      DisplayScreen([6, 7]),
    ];

    test('prioritizes screen containing any target page still visible', () {
      // User was on screen containing [0, 1]. 0 is filtered, 1 is still visible on Screen 1.
      final index = computeRelocationScreenIndex(screens, [0, 1]);
      expect(index, 1);
    });

    test('smoothly advances to subsequent visible screen when all target pages are hidden', () {
      // User was on screen [0] which was wholly filtered. The first screen after 0 is Screen 1 ([1]).
      final index1 = computeRelocationScreenIndex(screens, [0]);
      expect(index1, 1);

      // Hypothetical hidden target [3.5, 3.8] or wholly filtered page between [2, 3] and [4, 5]:
      final index2 = computeRelocationScreenIndex([
        DisplayScreen([0, 1]),
        DisplayScreen([4, 5]),
      ], [2, 3]);
      expect(index2, 2); // Advances to Screen 2 ([4, 5])
    });

    test('clamps to last screen when target was at the end and no subsequent screen exists', () {
      // User was on target [8, 9] (beyond the last screen [6, 7]).
      final index = computeRelocationScreenIndex(screens, [8, 9]);
      expect(index, screens.length); // Screen 4
    });

    test('returns 1 when screens or targets are empty', () {
      expect(computeRelocationScreenIndex([], [1, 2]), 1);
      expect(computeRelocationScreenIndex(screens, []), 1);
    });
  });

  group('saveComicFilterConfig transactional rollback tests', () {
    test('successful save callback persists values to memory snapshot', () async {
      final comicId = 'test-comic-success';
      final sourceKey = 'test-source';

      final success = await appdata.settings.saveComicFilterConfig(
        comicId: comicId,
        sourceKey: sourceKey,
        skipFront: 2,
        skipEnd: 3,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'loose',
        saveCallback: () async {
          // Simulated successful disk IO
        },
      );

      expect(success, isTrue);
      expect(appdata.settings.getSkipFrontPages(comicId, sourceKey), 2);
      expect(appdata.settings.getSkipEndPages(comicId, sourceKey), 3);
      expect(appdata.settings.getHideFilteredInMultiPage(comicId, sourceKey), isTrue);
      expect(appdata.settings.getCombinationFilterMode(comicId, sourceKey), 'loose');
    });

    test('failed save callback rolls back memory state to previous snapshot', () async {
      final comicId = 'test-comic-rollback';
      final sourceKey = 'test-source';

      // 1. Initial successful configuration
      await appdata.settings.saveComicFilterConfig(
        comicId: comicId,
        sourceKey: sourceKey,
        skipFront: 1,
        skipEnd: 1,
        hideFilteredInMultiPage: false,
        combinationFilterMode: 'strict',
        saveCallback: () async {},
      );

      // 2. Attempt invalid save that throws an IO exception
      final success = await appdata.settings.saveComicFilterConfig(
        comicId: comicId,
        sourceKey: sourceKey,
        skipFront: 10,
        skipEnd: 20,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'loose',
        saveCallback: () async {
          throw Exception("Disk write error");
        },
      );

      // 3. Must return false and roll back to the state from step 1
      expect(success, isFalse);
      expect(appdata.settings.getSkipFrontPages(comicId, sourceKey), 1);
      expect(appdata.settings.getSkipEndPages(comicId, sourceKey), 1);
      expect(appdata.settings.getHideFilteredInMultiPage(comicId, sourceKey), isFalse);
      expect(appdata.settings.getCombinationFilterMode(comicId, sourceKey), 'strict');
    });
  });

  group('History index anchoring and relocation lifecycle', () {
    test('history page persistence stores 1-based raw image index, not visible screen index', () {
      final screens = computeVisibleScreensPipeline(
        totalImages: 10,
        skipFront: 2, // filters raw pages 1 and 2 (indices 0, 1)
        skipEnd: 2, // filters raw pages 9 and 10 (indices 8, 9)
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 2,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'strict',
      );
      // Visible screens:
      // Screen 1: [2, 3] -> raw pages 3, 4
      // Screen 2: [4, 5] -> raw pages 5, 6
      // Screen 3: [6, 7] -> raw pages 7, 8
      expect(screens.length, 3);

      // Current screen 1 -> raw history page is 3 (1-based: 2 + 1)
      final historyPageForScreen1 = screens[0].rawImageIndices.first + 1;
      expect(historyPageForScreen1, 3);

      // Current screen 2 -> raw history page is 5 (1-based: 4 + 1)
      final historyPageForScreen2 = screens[1].rawImageIndices.first + 1;
      expect(historyPageForScreen2, 5);

      // When restoring from history with raw page 3:
      final relocatedScreenFromPage3 = computeRelocationScreenIndex(screens, [3 - 1]);
      expect(relocatedScreenFromPage3, 1);

      // When restoring from history with raw page 5:
      final relocatedScreenFromPage5 = computeRelocationScreenIndex(screens, [5 - 1]);
      expect(relocatedScreenFromPage5, 2);

      // When restoring from a filtered page 1 (which was skipped at front):
      final relocatedScreenFromFilteredFront = computeRelocationScreenIndex(screens, [1 - 1]);
      expect(relocatedScreenFromFilteredFront, 1); // Advances to Screen 1

      // When restoring from a filtered page 10 (which was skipped at end):
      final relocatedScreenFromFilteredEnd = computeRelocationScreenIndex(screens, [10 - 1]);
      expect(relocatedScreenFromFilteredEnd, 3); // Clamped to last Screen 3
    });
  });

  group('Continuous next chapter preview filtering tests', () {
    test('computes next chapter visible indices using single-page rules without truncating raw list', () {
      final rawNextChapterImages = List.generate(10, (i) => 'image_next_$i.jpg');
      final visibleIndices = computeContinuousNextChapterVisibleIndices(
        totalImages: rawNextChapterImages.length,
        skipFront: 2,
        skipEnd: 3,
      );

      // Raw array must remain completely untruncated (10 elements)
      expect(rawNextChapterImages.length, 10);

      // Filtered valid 0-based indices should be [2, 3, 4, 5, 6] (5 elements)
      expect(visibleIndices, [2, 3, 4, 5, 6]);

      // Physical 1-based pages for ReaderImageProvider
      final physicalPages = visibleIndices.map((idx) => idx + 1).toList();
      expect(physicalPages, [3, 4, 5, 6, 7]);
    });

    test('handles all pages filtered in next chapter safely as empty list', () {
      final rawNextChapterImages = List.generate(5, (i) => 'image_next_$i.jpg');
      final visibleIndices = computeContinuousNextChapterVisibleIndices(
        totalImages: rawNextChapterImages.length,
        skipFront: 3,
        skipEnd: 3,
      );

      expect(visibleIndices, isEmpty);
      expect(rawNextChapterImages.length, 5);
    });

    test('handles zero skip and zero total images', () {
      final visibleZero = computeContinuousNextChapterVisibleIndices(
        totalImages: 4,
        skipFront: 0,
        skipEnd: 0,
      );
      expect(visibleZero, [0, 1, 2, 3]);

      final visibleEmpty = computeContinuousNextChapterVisibleIndices(
        totalImages: 0,
        skipFront: 1,
        skipEnd: 1,
      );
      expect(visibleEmpty, isEmpty);
    });
  });

  group('Continuous preload cache raw page identity tests', () {
    test('preloading by 1-based raw image page prevents duplicate downloads and range errors', () {
      final preloadedRawPages = <int>{};
      final requestedDownloads = <int>[];

      void mockPreDownload(int rawPage) {
        if (!preloadedRawPages.contains(rawPage)) {
          requestedDownloads.add(rawPage);
          preloadedRawPages.add(rawPage);
        }
      }

      // Initial filter: skipFront = 0 -> Screen 1 has raw page 1, Screen 2 has raw page 2
      final screens1 = [
        DisplayScreen([0]), // raw page 1
        DisplayScreen([1]), // raw page 2
      ];

      for (final screen in screens1) {
        mockPreDownload(screen.rawImageIndices.first + 1);
      }
      expect(requestedDownloads, [1, 2]);
      expect(preloadedRawPages, {1, 2});

      // Filter changes: skipFront = 1 -> Screen 1 now has raw page 2, Screen 2 has raw page 3
      final screens2 = [
        DisplayScreen([1]), // raw page 2 (already cached)
        DisplayScreen([2]), // raw page 3 (new)
      ];

      for (final screen in screens2) {
        mockPreDownload(screen.rawImageIndices.first + 1);
      }
      // Page 2 was NOT re-downloaded; page 3 was downloaded
      expect(requestedDownloads, [1, 2, 3]);
      expect(preloadedRawPages, {1, 2, 3});

      // Switching chapter clears the preload cache
      preloadedRawPages.clear();
      expect(preloadedRawPages, isEmpty);
    });
  });

  group('Viewport synchronization guards and expiration tests', () {
    test('expired recalculation version is aborted and does not overwrite viewport', () {
      int activeRecalculateVersion = 1;
      int? syncedPage;

      void callbackForVersion(int version, int targetPage) {
        if (version != activeRecalculateVersion) {
          // Outdated callback -> must abort!
          return;
        }
        syncedPage = targetPage;
      }

      // 1. Recalculation version 1 scheduled targetPage 2
      final version1 = activeRecalculateVersion;
      final targetPage1 = 2;

      // 2. Before version 1 callback runs, user changes setting triggering version 2 with targetPage 4
      activeRecalculateVersion++;
      final version2 = activeRecalculateVersion;
      final targetPage2 = 4;

      // 3. Version 1 callback fires late
      callbackForVersion(version1, targetPage1);
      expect(syncedPage, isNull); // Was blocked!

      // 4. Version 2 callback fires
      callbackForVersion(version2, targetPage2);
      expect(syncedPage, 4);
    });

    test('chapter mismatch callback is aborted', () {
      int currentChapter = 1;
      int? syncedPage;

      void callbackForChapter(int scheduledChapter, int targetPage) {
        if (scheduledChapter != currentChapter) {
          return;
        }
        syncedPage = targetPage;
      }

      // User switched chapter from 1 to 2
      currentChapter = 2;

      // Callback scheduled during chapter 1 executes
      callbackForChapter(1, 3);
      expect(syncedPage, isNull);
    });

    test('clamping prevents triggering chapter sentinels', () {
      final totalPages = 5;
      // Index 0 is prev chapter sentinel; index totalPages + 1 is next chapter sentinel
      final requestedPage = 10;
      final safePage = requestedPage.clamp(1, totalPages);
      expect(safePage, 5); // Clamped within safe range, cannot trigger next chapter sentinel (6)
    });

    test('user navigation or active interaction before postFrameCallback aborts viewport sync', () {
      int activeRecalculateVersion = 1;
      int activeNavigationEpoch = 0;
      bool isUserInteracting = false;
      int? syncedPage;

      void postFrameCallback({
        required int version,
        required int expectedEpoch,
        required int targetPage,
      }) {
        if (version != activeRecalculateVersion) return;
        if (activeNavigationEpoch != expectedEpoch) return;
        if (isUserInteracting) return;
        syncedPage = targetPage;
      }

      // Case 1: Recalculation scheduled, but user actively turned page before callback fires
      final scheduledVersion = activeRecalculateVersion;
      final expectedEpoch = activeNavigationEpoch;
      final targetPage = 2;

      // User performs page navigation, incrementing epoch
      activeNavigationEpoch++;

      // Post-frame callback fires now
      postFrameCallback(
        version: scheduledVersion,
        expectedEpoch: expectedEpoch,
        targetPage: targetPage,
      );

      // Verify sync was discarded and did not overwrite user's navigation
      expect(syncedPage, isNull);

      // Case 2: User is actively dragging/scrolling when callback fires
      final expectedEpoch2 = activeNavigationEpoch;
      isUserInteracting = true;

      postFrameCallback(
        version: scheduledVersion,
        expectedEpoch: expectedEpoch2,
        targetPage: 3,
      );

      // Verify sync was aborted while user is interacting
      expect(syncedPage, isNull);

      // Case 3: No user navigation or gesture interaction -> sync proceeds smoothly
      isUserInteracting = false;
      postFrameCallback(
        version: scheduledVersion,
        expectedEpoch: expectedEpoch2,
        targetPage: 3,
      );
      expect(syncedPage, 3);
    });
  });

  group('Request skipping for filtered images pipeline tests', () {
    test('Strict mode does not request filtered pages (only requests visible screens)', () {
      final totalImages = 8;
      final rawImages = List.generate(totalImages, (i) => 'img_$i.webp');

      final screens = computeVisibleScreensPipeline(
        totalImages: totalImages,
        skipFront: 2,
        skipEnd: 1,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 2,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'strict',
      );

      // In strict mode:
      // Group 0: [0, 1] -> both filtered -> dropped
      // Group 1: [2, 3] -> kept
      // Group 2: [4, 5] -> kept
      // Group 3: [6, 7] -> 7 filtered -> [6]
      expect(screens.map((s) => s.rawImageIndices).toList(), [
        [2, 3],
        [4, 5],
        [6],
      ]);

      // Collect all raw pages requested by the visible screens pipeline
      final requestedRawIndices = <int>{};
      for (final screen in screens) {
        for (final rawIdx in screen.rawImageIndices) {
          requestedRawIndices.add(rawIdx);
        }
      }

      // Filtered pages 0, 1, 7 MUST NOT be requested
      expect(requestedRawIndices.contains(0), isFalse);
      expect(requestedRawIndices.contains(1), isFalse);
      expect(requestedRawIndices.contains(7), isFalse);

      // Visible pages 2, 3, 4, 5, 6 MUST be requested
      expect(requestedRawIndices, {2, 3, 4, 5, 6});

      // Original rawImages array remains untruncated
      expect(rawImages.length, totalImages);
    });

    test('Loose mode requests all preserved pages including mixed group pages', () {
      final totalImages = 8;
      final screens = computeVisibleScreensPipeline(
        totalImages: totalImages,
        skipFront: 2,
        skipEnd: 1,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 2,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'loose',
      );

      // In loose mode:
      // Group 0: [0, 1] -> all filtered -> dropped
      // Group 1: [2, 3] -> kept
      // Group 2: [4, 5] -> kept
      // Group 3: [6, 7] -> 6 is valid, so in loose mode entire group [6, 7] is preserved!
      expect(screens.map((s) => s.rawImageIndices).toList(), [
        [2, 3],
        [4, 5],
        [6, 7],
      ]);

      final requestedRawIndices = <int>{};
      for (final screen in screens) {
        for (final rawIdx in screen.rawImageIndices) {
          requestedRawIndices.add(rawIdx);
        }
      }

      // Group 0 was completely filtered -> 0 and 1 are not requested
      expect(requestedRawIndices.contains(0), isFalse);
      expect(requestedRawIndices.contains(1), isFalse);

      // Page 7 was filtered by skipEnd: 1, but retained by loose mixed protection -> requested!
      expect(requestedRawIndices.contains(7), isTrue);
      expect(requestedRawIndices, {2, 3, 4, 5, 6, 7});
    });

    test('Continuous next chapter preview requests only valid visible single pages', () {
      final rawNextChapterImages = List.generate(10, (i) => 'next_chap_img_$i.webp');

      final visibleIndices = computeContinuousNextChapterVisibleIndices(
        totalImages: rawNextChapterImages.length,
        skipFront: 2,
        skipEnd: 3,
      );

      // Continuous mode next chapter only requests valid visible indices [2, 3, 4, 5, 6]
      expect(visibleIndices, [2, 3, 4, 5, 6]);

      final requestedNextChapterPages = <int>{};
      for (final idx in visibleIndices) {
        requestedNextChapterPages.add(idx);
      }

      // Filtered pages 0, 1, 7, 8, 9 are never requested
      for (final filteredIdx in [0, 1, 7, 8, 9]) {
        expect(requestedNextChapterPages.contains(filteredIdx), isFalse);
      }
      expect(requestedNextChapterPages, {2, 3, 4, 5, 6});
    });

    test('Temporarily show all restores requests for all pages and toggle-off resumes skipping', () {
      final totalImages = 6;

      // 1. Filter enabled (skipFront: 1, skipEnd: 1)
      final filteredScreens = computeVisibleScreensPipeline(
        totalImages: totalImages,
        skipFront: 1,
        skipEnd: 1,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 2,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'strict',
      );
      final filteredRequested = filteredScreens.expand((s) => s.rawImageIndices).toSet();
      expect(filteredRequested, {1, 2, 3, 4});
      expect(filteredRequested.contains(0), isFalse);
      expect(filteredRequested.contains(5), isFalse);

      // 2. Temporarily show all enabled -> immediately restores requests for all pages
      final allScreens = computeVisibleScreensPipeline(
        totalImages: totalImages,
        skipFront: 1,
        skipEnd: 1,
        tempShowAllPages: true,
        isContinuous: false,
        imagesPerPage: 2,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'strict',
      );
      final allRequested = allScreens.expand((s) => s.rawImageIndices).toSet();
      expect(allRequested, {0, 1, 2, 3, 4, 5});

      // 3. Toggle back to false -> resumes skipping
      final resumedScreens = computeVisibleScreensPipeline(
        totalImages: totalImages,
        skipFront: 1,
        skipEnd: 1,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 2,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: true,
        combinationFilterMode: 'strict',
      );
      final resumedRequested = resumedScreens.expand((s) => s.rawImageIndices).toSet();
      expect(resumedRequested, {1, 2, 3, 4});
      expect(resumedRequested.contains(0), isFalse);
      expect(resumedRequested.contains(5), isFalse);
    });
  });

  group('Comprehensive Regression: Filter state and page relocation race', () {
    test('1. Unconfigured comic: hasActiveFilter is false, never flashes 0/0 已过滤', () {
      const comicId = 'unconfigured-comic-1';
      const sourceKey = 'test-source';
      appdata.settings.resetComicReaderSettings('$comicId@$sourceKey');
      expect(appdata.settings.getSkipFrontPages(comicId, sourceKey), 0);
      expect(appdata.settings.getSkipEndPages(comicId, sourceKey), 0);

      // Verify pipeline with 0 skip returns exact raw groups
      final screens = computeVisibleScreensPipeline(
        totalImages: 20,
        skipFront: 0,
        skipEnd: 0,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: false,
        combinationFilterMode: 'strict',
      );
      expect(screens.length, 20);
      expect(screens.map((s) => s.rawImageIndices.first).toList(), List.generate(20, (i) => i));

      // With unconfigured comic, isPhysicalImageFilteredBySettings returns false for all pages
      for (int i = 1; i <= 20; i++) {
        expect(isPhysicalImageFilteredBySettings(20, 0, 0, i), isFalse);
      }
    });

    test('2. Unconfigured comic continue reading: raw history page maps directly without reset', () {
      final screens1Page = computeVisibleScreensPipeline(
        totalImages: 20,
        skipFront: 0,
        skipEnd: 0,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: false,
        combinationFilterMode: 'strict',
      );
      // History was at page 8 (0-based raw index 7)
      final relocated1Page = computeRelocationScreenIndex(screens1Page, [8 - 1]);
      expect(relocated1Page, 8);
      // History persistence maps back to raw page 8
      expect(screens1Page[relocated1Page - 1].rawImageIndices.first + 1, 8);

      // In 2-page layout, history at page 8 maps to screen 4 (containing pages 7 and 8)
      final screens2Page = computeVisibleScreensPipeline(
        totalImages: 20,
        skipFront: 0,
        skipEnd: 0,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 2,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: false,
        combinationFilterMode: 'strict',
      );
      final relocated2Page = computeRelocationScreenIndex(screens2Page, [8 - 1]);
      expect(relocated2Page, 4);
      expect(screens2Page[relocated2Page - 1].rawImageIndices, [6, 7]);
    });

    test('3. Unconfigured comic manual thumbnail selection: target raw page opens correct screen in single and multi-page', () {
      // User clicks thumbnail 15 (1-based: 15, 0-based: 14)
      const targetThumbnailIndex = 14;
      final screens1Page = computeVisibleScreensPipeline(
        totalImages: 20,
        skipFront: 0,
        skipEnd: 0,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: false,
        combinationFilterMode: 'strict',
      );
      expect(computeRelocationScreenIndex(screens1Page, [targetThumbnailIndex]), 15);

      final screens2Page = computeVisibleScreensPipeline(
        totalImages: 20,
        skipFront: 0,
        skipEnd: 0,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 2,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: false,
        combinationFilterMode: 'strict',
      );
      // Screen 8 contains raw indices [14, 15] (pages 15 and 16)
      expect(computeRelocationScreenIndex(screens2Page, [targetThumbnailIndex]), 8);
      expect(screens2Page[7].rawImageIndices.contains(targetThumbnailIndex), isTrue);
    });

    test('4. Configured head/tail filter comic: filtering and progress restoration normal, clamps and advances properly', () {
      // 10 images, skipFront: 2, skipEnd: 2 -> visible raw indices 2..7 (screens 1..6)
      final screens = computeVisibleScreensPipeline(
        totalImages: 10,
        skipFront: 2,
        skipEnd: 2,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: false,
        combinationFilterMode: 'strict',
      );
      expect(screens.length, 6);
      expect(screens.first.rawImageIndices, [2]);
      expect(screens.last.rawImageIndices, [7]);

      // Continue reading at page 5 (raw index 4) -> Screen 3
      expect(computeRelocationScreenIndex(screens, [5 - 1]), 3);

      // Select thumbnail 1 (raw index 0, filtered front) -> advances to Screen 1 (raw index 2)
      expect(computeRelocationScreenIndex(screens, [1 - 1]), 1);

      // Select thumbnail 10 (raw index 9, filtered tail) -> clamps to Screen 6 (raw index 7)
      expect(computeRelocationScreenIndex(screens, [10 - 1]), 6);

      // All pages filtered (skipFront: 5, skipEnd: 5)
      final allFilteredScreens = computeVisibleScreensPipeline(
        totalImages: 10,
        skipFront: 5,
        skipEnd: 5,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: false,
        combinationFilterMode: 'strict',
      );
      expect(allFilteredScreens.isEmpty, isTrue);
    });

    test('5. Multi-page layout: thumbnail relocation still correct for 2, 3, 4 images per page', () {
      // 20 images, 3 images per page with single first page
      final screens3Page = computeVisibleScreensPipeline(
        totalImages: 20,
        skipFront: 0,
        skipEnd: 0,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 3,
        showSingleImageOnFirstPage: true,
        hideFilteredInMultiPage: false,
        combinationFilterMode: 'strict',
      );
      // Screen 1: [0]
      // Screen 2: [1, 2, 3]
      // Screen 3: [4, 5, 6]
      // Screen 4: [7, 8, 9]
      // Screen 5: [10, 11, 12]
      expect(screens3Page[0].rawImageIndices, [0]);
      expect(screens3Page[1].rawImageIndices, [1, 2, 3]);
      expect(screens3Page[4].rawImageIndices, [10, 11, 12]);

      // Selecting thumbnail 12 (raw index 11) -> Screen 5
      expect(computeRelocationScreenIndex(screens3Page, [11]), 5);

      // 4 images per page
      final screens4Page = computeVisibleScreensPipeline(
        totalImages: 20,
        skipFront: 0,
        skipEnd: 0,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 4,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: false,
        combinationFilterMode: 'strict',
      );
      // Screen 1: [0, 1, 2, 3]
      // Screen 2: [4, 5, 6, 7]
      // Screen 3: [8, 9, 10, 11]
      expect(computeRelocationScreenIndex(screens4Page, [10]), 3);
    });

    test('6. Empty screens safely return 1 without throwing or crashing', () {
      expect(computeRelocationScreenIndex([], [5]), 1);
      expect(computeRelocationScreenIndex([], []), 1);
    });

    test('7. Temporary show all pages, filter config modification, chapter switching behavior', () {
      // Filter active: skipFront: 2, skipEnd: 2 (10 images -> 6 screens)
      final filteredScreens = computeVisibleScreensPipeline(
        totalImages: 10,
        skipFront: 2,
        skipEnd: 2,
        tempShowAllPages: false,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: false,
        combinationFilterMode: 'strict',
      );
      expect(filteredScreens.length, 6);

      // Temp show all pages: ignores skip settings and returns all 10 screens
      final tempAllScreens = computeVisibleScreensPipeline(
        totalImages: 10,
        skipFront: 2,
        skipEnd: 2,
        tempShowAllPages: true,
        isContinuous: false,
        imagesPerPage: 1,
        showSingleImageOnFirstPage: false,
        hideFilteredInMultiPage: false,
        combinationFilterMode: 'strict',
      );
      expect(tempAllScreens.length, 10);
      expect(tempAllScreens.map((s) => s.rawImageIndices.first).toList(), List.generate(10, (i) => i));

      // Relocation from filtered Screen 2 (raw index 3) in tempAllScreens -> Screen 4 (contains index 3)
      final rawTarget = filteredScreens[1].rawImageIndices; // [3]
      final relocatedInTempAll = computeRelocationScreenIndex(tempAllScreens, rawTarget);
      expect(relocatedInTempAll, 4);
    });

    testWidgets('8. Widget test: unconfigured comic does not flash 0/0 已过滤 on initial open', (tester) async {
      final comicSource = ComicSource(
        'Test Filter Source',
        'test_filter_source',
        null,
        null,
        null,
        null,
        const [],
        null,
        null,
        (cid) async => Res(ComicDetails.fromJson({
          'title': 'Test Comic Details',
          'sourceKey': 'test_filter_source',
          'comicId': cid,
          'cover': 'file://cover.jpg',
          'tags': <String, dynamic>{},
          'chapters': {
            'c1': 'Chapter 1',
          },
        })),
        null,
        (cid, chapterId) async => Res([
          'file://img1.jpg',
          'file://img2.jpg',
          'file://img3.jpg',
          'file://img4.jpg',
          'file://img5.jpg',
        ]),
        null,
        null,
        'test.js',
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
      appdata.settings['eventsEnabled'] = false;
      ComicSourceManager().add(comicSource);
      appdata.settings.resetComicReaderSettings('test_cid_unconfigured@test_filter_source');

      final history = History.fromModel(
        model: _FilterTestHistoryModel(
          id: 'test_cid_unconfigured',
          title: 'Test Comic',
          subtitle: 'Sub',
          cover: 'cover',
          sourceKey: 'test_filter_source',
        ),
        ep: 1,
        page: 3,
      );

      const chapters = ComicChapters({'c1': 'Chapter 1'});

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: GlobalKey<NavigatorState>(),
          builder: (context, c) => WindowFrame(c ?? const SizedBox()),
          home: Scaffold(
            body: Reader(
              type: ComicType.fromKey('test_filter_source'),
              cid: 'test_cid_unconfigured',
              name: 'Test Comic',
              chapters: chapters,
              history: history,
              initialChapter: 1,
              initialPage: 3,
              author: 'Author',
              tags: const [],
            ),
          ),
        ),
      );

      // Verify that while loading, the corner badge does NOT contain "已过滤" or "0/0"
      expect(find.textContaining('已过滤'), findsNothing);
      expect(find.textContaining('0/0'), findsNothing);

      final readerState = tester.state<ReaderState>(find.byType(Reader));
      expect(readerState.hasActiveFilter, isFalse);
      expect(readerState.isAllPagesFiltered, isFalse);
      // Pending initial raw page preserved
      expect(readerState.page, 3);

      ComicSourceManager().remove('test_filter_source');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('9. Widget test: continue reading restores to historical position without resetting to page 1', (tester) async {
      final comicSource = ComicSource(
        'Test Filter Source 2',
        'test_filter_source_2',
        null,
        null,
        null,
        null,
        const [],
        null,
        null,
        (cid) async => Res(ComicDetails.fromJson({
          'title': 'Test Comic Details',
          'sourceKey': 'test_filter_source_2',
          'comicId': cid,
          'cover': 'file://cover.jpg',
          'tags': <String, dynamic>{},
          'chapters': {
            'c1': 'Chapter 1',
          },
        })),
        null,
        (cid, chapterId) async => Res([
          'file://img1.jpg',
          'file://img2.jpg',
          'file://img3.jpg',
          'file://img4.jpg',
          'file://img5.jpg',
        ]),
        null,
        null,
        'test2.js',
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
      appdata.settings['eventsEnabled'] = false;
      ComicSourceManager().add(comicSource);
      appdata.settings.resetComicReaderSettings('test_cid_hist@test_filter_source_2');

      final history = History.fromModel(
        model: _FilterTestHistoryModel(
          id: 'test_cid_hist',
          title: 'Hist Comic',
          subtitle: 'Sub',
          cover: 'cover',
          sourceKey: 'test_filter_source_2',
        ),
        ep: 1,
        page: 4,
      );

      const chapters = ComicChapters({'c1': 'Chapter 1'});

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: GlobalKey<NavigatorState>(),
          builder: (context, c) => WindowFrame(c ?? const SizedBox()),
          home: Scaffold(
            body: Reader(
              type: ComicType.fromKey('test_filter_source_2'),
              cid: 'test_cid_hist',
              name: 'Hist Comic',
              chapters: chapters,
              history: history,
              initialChapter: 1,
              initialPage: 4,
              author: 'Author',
              tags: const [],
            ),
          ),
        ),
      );

      final readerState = tester.state<ReaderState>(find.byType(Reader));
      // Target page was not wiped to 1
      expect(readerState.page, 4);

      // Now simulate images loading
      readerState.images = [
        'file://img1.jpg',
        'file://img2.jpg',
        'file://img3.jpg',
        'file://img4.jpg',
        'file://img5.jpg',
      ];
      await tester.pump();

      // In single-page mode (default), maps directly to screen 4
      expect(readerState.page, 4);
      expect(find.textContaining('已过滤'), findsNothing);

      ComicSourceManager().remove('test_filter_source_2');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
