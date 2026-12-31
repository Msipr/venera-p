import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_filter.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/utils/translations.dart';

List<Comic> _createMockComicsWithFilter(
  String prefix,
  int start,
  int count,
  int visibleCount,
) {
  return List.generate(
    count,
    (i) {
      final isFiltered = i >= visibleCount;
      final title = isFiltered
          ? '$prefix Filtered ${start + i + 1}'
          : '$prefix ${start + i + 1}';
      return Comic(
        title,
        '',
        '${prefix}_id_${start + i + 1}',
        null,
        null,
        'Description for comic ${start + i + 1}',
        'local',
        null,
        null,
      );
    },
  );
}

Widget _buildTestApp({
  required Widget child,
  required Size size,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Row(
        children: [
          SizedBox(
            width: 116,
            child: NaviPane(
              paneItems: [
                PaneItemEntry(
                  label: 'Home',
                  icon: Icons.home_outlined,
                  activeIcon: Icons.home,
                ),
              ],
              paneActions: const [],
              pageBuilder: (_) => const SizedBox.shrink(),
              observer: NaviObserver(),
              navigatorKey: GlobalKey<NavigatorState>(),
              navPosition: 'left',
              navBehavior: 'labeled',
            ),
          ),
          Expanded(
            child: child,
          ),
        ],
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir =
        await Directory.systemTemp.createTemp('small_page_prefetch_test_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async {
        return tempDir.path;
      },
    );

    await appdata.init();
    HistoryManager.cache = null;
    await HistoryManager().init();
    LocalFavoritesManager.cache = null;
    await LocalFavoritesManager().init();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
    await AppTranslation.init();
  });

  tearDownAll(() {
    try {
      LocalManager().dispose();
    } catch (_) {}
    HistoryManager.cache = null;
    LocalFavoritesManager.cache = null;
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  setUp(() {
    appdata.settings['quickNavEnabled'] = true;
    appdata.settings['quickNavPreloadScreens'] = 0;
    appdata.settings['quickNavPrefetchPages'] = 1;
    appdata.settings['comicListDisplayMode'] = 'continuous';
    appdata.settings['comicDisplayMode'] = 'detailed';
    QuickNavController.instance.resetForTest();

    ComicFilter.instance.invalidate();
    appdata.settings['comicFilterEnabled'] = true;
    appdata.settings['comicFilterRules'] = [
      {
        'id': 'test_hide_filtered',
        'type': 'keyword',
        'mode': 'exclude',
        'pattern': 'Filtered',
        'enabled': true,
      },
    ];
    ComicFilter.instance.invalidate();
    ComicFilter.instance.notifyListeners();
  });

  tearDown(() {
    appdata.settings['comicFilterRules'] = [];
    ComicFilter.instance.invalidate();
    ComicFilter.instance.notifyListeners();
  });

  // =========================================================================
  // Requirement A: 换算表测试 (Unit Test)
  // =========================================================================
  test('A. computeViewedPageFromFilteredCounts conversion table test', () {
    final filteredCounts = [8, 10, 11, 11, 9, 7];

    expect(computeViewedPageFromFilteredCounts(0, filteredCounts), equals(1));
    expect(computeViewedPageFromFilteredCounts(7, filteredCounts), equals(1));
    expect(computeViewedPageFromFilteredCounts(8, filteredCounts), equals(2));
    expect(computeViewedPageFromFilteredCounts(17, filteredCounts), equals(2));
    expect(computeViewedPageFromFilteredCounts(18, filteredCounts), equals(3));
    expect(computeViewedPageFromFilteredCounts(28, filteredCounts), equals(3));
    expect(computeViewedPageFromFilteredCounts(29, filteredCounts), equals(4));
    expect(computeViewedPageFromFilteredCounts(39, filteredCounts), equals(4));
    expect(computeViewedPageFromFilteredCounts(40, filteredCounts), equals(5));
    // Index 45 must be page 5 as specified by user
    expect(computeViewedPageFromFilteredCounts(45, filteredCounts), equals(5));
  });

  // =========================================================================
  // Requirement B: 初始加载后不滚动，屏幕下方内容在若干次加载后达到至少 2 屏
  // =========================================================================
  for (final visibleCount in [10, 8]) {
    testWidgets(
      'B. Initial load reaches >= 2 screens buffer without scrolling (25 raw, $visibleCount visible)',
      (tester) async {
        tester.view.physicalSize = const Size(1216, 733);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        appdata.settings['quickNavPrefetchPages'] = 1;

        final requestedPages = <int>[];

        await tester.pumpWidget(
          _buildTestApp(
            size: const Size(1216, 733),
            child: PaneScope(
              pane: QuickNavPane.single,
              child: ComicList(
                loadPage: (page) async {
                  requestedPages.add(page);
                  await Future.delayed(const Duration(milliseconds: 300));
                  final comics = _createMockComicsWithFilter(
                    'Comic',
                    (page - 1) * 25,
                    25,
                    visibleCount,
                  );
                  return Res(comics, subData: 50);
                },
              ),
            ),
          ),
        );

        // Initial page 1 load
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();

        expect(requestedPages.contains(1), isTrue);

        // Allow prefetch loop to chain with 400ms interval + 300ms load delay
        for (int i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 450));
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pumpAndSettle();
        }

        final scrollableFinder = find.descendant(
          of: find.byType(ComicList),
          matching: find.byType(Scrollable),
        ).first;
        final pos = tester.state<ScrollableState>(scrollableFinder).position;
        final extentRatio = pos.extentAfter / pos.viewportDimension;

        print(
          '=== TEST B RESULT (visibleCount=$visibleCount): '
          'loadedPages=${requestedPages.length}, extentAfterRatio=${extentRatio.toStringAsFixed(2)} ===',
        );

        // Target buffer = N + 1 = 2 screens
        expect(
          extentRatio >= 2.0,
          isTrue,
          reason:
              'Content below viewport should reach at least 2 screens (actual: ${extentRatio.toStringAsFixed(2)})',
        );
        expect(requestedPages.length >= 3, isTrue);

        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
      },
    );
  }

  // =========================================================================
  // Requirement C: 每秒点一次向下连续 15 次 (延迟 300ms)，预取跟随且记录置灰统计
  // =========================================================================
  testWidgets(
    'C. Continuous mode: 15 down clicks (1 click/sec, delay 300ms), prefetch follows and record greyout stats',
    (tester) async {
      tester.view.physicalSize = const Size(1216, 733);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavPrefetchPages'] = 1;

      final requestedPages = <int>[];

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(1216, 733),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                requestedPages.add(page);
                await Future.delayed(const Duration(milliseconds: 300));
                final comics = _createMockComicsWithFilter(
                  'Comic',
                  (page - 1) * 25,
                  25,
                  10, // 25 raw, 10 visible
                );
                return Res(comics, subData: 50);
              },
            ),
          ),
        ),
      );

      // Initial load
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      final scrollableFinder = find.descendant(
        of: find.byType(ComicList),
        matching: find.byType(Scrollable),
      ).first;

      int greyoutCount = 0;
      int totalGreyoutDurationMs = 0;

      for (int step = 0; step < 15; step++) {
        final pos = tester.state<ScrollableState>(scrollableFinder).position;
        final extentRatio = pos.viewportDimension > 0
            ? pos.extentAfter / pos.viewportDimension
            : 0.0;
        final canDown = QuickNavController.instance.canDownCurrent;

        if (!canDown) {
          greyoutCount++;
          totalGreyoutDurationMs += 300;
        }

        if (canDown) {
          await tester.tap(downBtn);
        }

        // Wait 1 second (1000ms) per user click specification
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pump();
      }

      print(
        '=== TEST C STATS (delay 300ms): '
        'requestedPages=${requestedPages.length}, greyoutCount=$greyoutCount, totalGreyoutDuration=${totalGreyoutDurationMs}ms ===',
      );

      // Assert prefetch was NOT halted by viewedPage calculation bugs
      expect(
        requestedPages.length >= 10,
        isTrue,
        reason:
            'Prefetch should keep following user scroll and load pages (loaded: ${requestedPages.length})',
      );

      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    },
  );

  // =========================================================================
  // Requirement D: 加载延迟 3000ms 的情况，记录置灰统计
  // =========================================================================
  testWidgets(
    'D. Continuous mode: 15 down clicks (1 click/sec, delay 3000ms slow network), record greyout stats',
    (tester) async {
      tester.view.physicalSize = const Size(1216, 733);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavPrefetchPages'] = 1;

      final requestedPages = <int>[];

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(1216, 733),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                requestedPages.add(page);
                await Future.delayed(const Duration(milliseconds: 3000));
                final comics = _createMockComicsWithFilter(
                  'Comic',
                  (page - 1) * 25,
                  25,
                  10,
                );
                return Res(comics, subData: 50);
              },
            ),
          ),
        ),
      );

      // Initial load (3000ms)
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 3100));
      await tester.pumpAndSettle();

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      final scrollableFinder = find.descendant(
        of: find.byType(ComicList),
        matching: find.byType(Scrollable),
      ).first;

      int greyoutCount = 0;
      int totalGreyoutDurationMs = 0;

      for (int step = 0; step < 15; step++) {
        final pos = tester.state<ScrollableState>(scrollableFinder).position;
        final extentRatio = pos.viewportDimension > 0
            ? pos.extentAfter / pos.viewportDimension
            : 0.0;
        final canDown = QuickNavController.instance.canDownCurrent;

        if (!canDown) {
          greyoutCount++;
          totalGreyoutDurationMs += 1000;
        }

        if (canDown) {
          await tester.tap(downBtn);
        }

        // Advance by 1 second
        await tester.pump(const Duration(milliseconds: 1000));
        await tester.pump();
      }

      print(
        '=== TEST D STATS (delay 3000ms): '
        'requestedPages=${requestedPages.length}, greyoutCount=$greyoutCount, totalGreyoutDuration=${totalGreyoutDurationMs}ms ===',
      );

      // In 3000ms network, loading is slower than 1s clicks, so greyout is recorded
      expect(requestedPages.isNotEmpty, isTrue);

      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    },
  );

  // =========================================================================
  // Requirement E: 请求间隔：连续预取的两次请求发出时间间隔不小于 400 毫秒
  // =========================================================================
  testWidgets(
    'E. Continuous prefetch: consecutive requests are separated by >= 400ms from last load completion',
    (tester) async {
      tester.view.physicalSize = const Size(1216, 733);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavPrefetchPages'] = 1;

      final requestedPages = <int>[];

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(1216, 733),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                requestedPages.add(page);
                await Future.delayed(const Duration(milliseconds: 100));
                final comics = _createMockComicsWithFilter(
                  'Comic',
                  (page - 1) * 50,
                  50,
                  50,
                );
                return Res(comics, subData: 50);
              },
            ),
          ),
        ),
      );

      // Page 1 starts
      await tester.pump();
      expect(requestedPages, equals([1]));

      // Complete page 1 load (100ms)
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();

      // At this point, page 1 has completed and rate limiter timer (400ms) is active.
      // Advance by 250ms (< 400ms): page 2 must NOT have been requested yet!
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        requestedPages.contains(2),
        isFalse,
        reason: 'Page 2 should NOT be requested before 400ms cooldown has elapsed',
      );

      // Advance by another 200ms (total 450ms > 400ms cooldown): page 2 should now be requested!
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        requestedPages.contains(2),
        isTrue,
        reason: 'Page 2 should be requested after 400ms cooldown has elapsed',
      );

      // Complete page 2 load
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
    },
  );

  // =========================================================================
  // Requirement F: 预取量为 0 或总开关关闭时不预取
  // =========================================================================
  testWidgets(
    'F. Prefetch amount = 0 or quickNavEnabled = false does NOT prefetch',
    (tester) async {
      tester.view.physicalSize = const Size(1216, 733);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. Prefetch amount = 0
      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavPrefetchPages'] = 0;

      final requestedPages0 = <int>[];

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(1216, 733),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                requestedPages0.add(page);
                await Future.delayed(const Duration(milliseconds: 100));
                // Provide enough visible items to fill screen so default autoFill is not triggered
                final comics = _createMockComicsWithFilter(
                  'Comic',
                  (page - 1) * 50,
                  50,
                  50,
                );
                return Res(comics, subData: 50);
              },
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();

      expect(requestedPages0, equals([1]));

      // 2. quickNavEnabled = false
      appdata.settings['quickNavEnabled'] = false;
      appdata.settings['quickNavPrefetchPages'] = 2;

      final requestedPagesDisabled = <int>[];

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(1216, 733),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                requestedPagesDisabled.add(page);
                await Future.delayed(const Duration(milliseconds: 100));
                // Provide enough visible items to fill screen so default autoFill is not triggered
                final comics = _createMockComicsWithFilter(
                  'Comic',
                  (page - 1) * 50,
                  50,
                  50,
                );
                return Res(comics, subData: 50);
              },
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();

      expect(requestedPagesDisabled, equals([1]));
    },
  );

  // =========================================================================
  // Requirement G: 横向嵌套滚动区的滚动不触发预取
  // =========================================================================
  testWidgets(
    'G. Horizontal nested scroll does NOT trigger continuous prefetch',
    (tester) async {
      tester.view.physicalSize = const Size(1216, 733);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavPrefetchPages'] = 1;

      final requestedPages = <int>[];

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(1216, 733),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              leadingSliver: SliverToBoxAdapter(
                child: SizedBox(
                  height: 120,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: 20,
                    itemBuilder: (context, i) => Container(
                      width: 150,
                      color: Colors.blue.withAlpha(50),
                      child: Text('Horizontal Item $i'),
                    ),
                  ),
                ),
              ),
              loadPage: (page) async {
                requestedPages.add(page);
                await Future.delayed(const Duration(milliseconds: 100));
                // Provide enough items so initial buffer >= 2 screens
                final comics = _createMockComicsWithFilter(
                  'Comic',
                  (page - 1) * 50,
                  50,
                  50,
                );
                return Res(comics, subData: 50);
              },
            ),
          ),
        ),
      );

      // Initial load and wait for initial prefetch to finish and settle
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      final initialRequestedCount = requestedPages.length;

      // Scroll horizontal list
      final horizontalFinder = find.byType(ListView);
      expect(horizontalFinder, findsOneWidget);

      await tester.drag(horizontalFinder, const Offset(-300, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();

      // Assert no additional page was triggered by horizontal scroll
      expect(
        requestedPages.length,
        equals(initialRequestedCount),
        reason: 'Horizontal scroll should not trigger prefetching',
      );
    },
  );

  // =========================================================================
  // Requirement H: 加载新页后，已构建卡片没有被销毁重建（Element 保持不变，未整页销毁重建）
  // =========================================================================
  testWidgets(
    'H. After loading a new page via prefetch, existing cards are NOT destroyed and recreated',
    (tester) async {
      tester.view.physicalSize = const Size(1216, 733);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavPrefetchPages'] = 1;

      final requestedPages = <int>[];

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(1216, 733),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                requestedPages.add(page);
                await Future.delayed(const Duration(milliseconds: 100));
                final comics = _createMockComicsWithFilter(
                  'Comic',
                  (page - 1) * 20,
                  20,
                  20,
                );
                return Res(comics, subData: 10);
              },
            ),
          ),
        ),
      );

      // Load page 1
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();

      expect(requestedPages.contains(1), isTrue);

      // Grab elements of cards on page 1
      final comic1Finder = find.text('Comic 1');
      expect(comic1Finder, findsOneWidget);
      final comic1Element = tester.element(comic1Finder);
      expect(comic1Element.mounted, isTrue);

      final comicTileFinder = find.byType(ComicTile).first;
      final comicTileElement = tester.element(comicTileFinder);
      expect(comicTileElement.mounted, isTrue);

      // Trigger prefetch of page 2
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();

      expect(requestedPages.contains(2), isTrue);

      // Verify that comic 1 element is still mounted and identical (NOT destroyed/recreated)
      expect(comic1Element.mounted, isTrue);
      expect(comicTileElement.mounted, isTrue);

      final comic1ElementAfter = tester.element(find.text('Comic 1'));
      final comicTileElementAfter = tester.element(find.byType(ComicTile).first);

      expect(
        identical(comic1Element, comic1ElementAfter),
        isTrue,
        reason: 'Comic 1 text element must be preserved without recreation',
      );
      expect(
        identical(comicTileElement, comicTileElementAfter),
        isTrue,
        reason: 'ComicTile element must be preserved without destruction',
      );
    },
  );
}
