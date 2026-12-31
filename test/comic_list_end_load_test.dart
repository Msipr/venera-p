import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/utils/translations.dart';

List<Comic> _createMockComics(String prefix, int start, int count) {
  return List.generate(
    count,
    (i) => Comic(
      '$prefix ${start + i + 1}',
      '',
      '${prefix}_id_${start + i + 1}',
      null,
      null,
      'Description for comic ${start + i + 1}',
      'local',
      null,
      null,
    ),
  );
}

Widget _buildEndLoadTestApp({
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
    tempDir = await Directory.systemTemp.createTemp('comic_list_end_load_test_');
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
    appdata.settings['comicListDisplayMode'] = 'continuous';
    appdata.settings['comicDisplayMode'] = 'detailed';
    QuickNavController.instance.resetForTest();
  });

  testWidgets(
    'Continuous ComicList loads page 2 and page 3 when scrolling to end with quick nav down button',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pageRequested = <int>[];

      await tester.pumpWidget(
        _buildEndLoadTestApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                pageRequested.add(page);
                await Future.delayed(const Duration(milliseconds: 200));
                if (page > 3) return Res(const [], subData: 3);
                final comics = _createMockComics('Comic', (page - 1) * 20, 20);
                return Res(comics, subData: 3);
              },
            ),
          ),
        ),
      );

      // Wait for page 1 initial load
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      expect(pageRequested, equals([1]));
      expect(find.text('Comic 1'), findsOneWidget);

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      final scrollableFinder = find.descendant(
        of: find.byType(ComicList),
        matching: find.byType(Scrollable),
      ).first;

      // Tap down repeatedly until Comic 20 is completely in view
      for (int i = 0; i < 15; i++) {
        await tester.tap(downBtn);
        await tester.pumpAndSettle();
        final comic20Finder = find.text('Comic 20');
        if (comic20Finder.evaluate().isNotEmpty) {
          final rect = tester.getRect(comic20Finder);
          final viewportBottom = tester.getBottomLeft(scrollableFinder).dy;
          if (rect.bottom <= viewportBottom + 1.0) {
            break;
          }
        }
      }

      // Assert Comic 20 is fully in view
      expect(find.text('Comic 20'), findsOneWidget);

      // Assert: page 2 automatically begins loading
      expect(
        pageRequested.contains(2),
        isTrue,
        reason: 'Page 2 should be automatically requested when scrolled to end of page 1',
      );

      // Wait for page 2 load to finish (200ms delay)
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      // Page 2 content is present
      expect(find.text('Comic 21'), findsOneWidget);

      // Continue clicking down until Comic 40 is completely in view
      for (int i = 0; i < 15; i++) {
        await tester.tap(downBtn);
        await tester.pumpAndSettle();
        final comic40Finder = find.text('Comic 40');
        if (comic40Finder.evaluate().isNotEmpty) {
          final rect = tester.getRect(comic40Finder);
          final viewportBottom = tester.getBottomLeft(scrollableFinder).dy;
          if (rect.bottom <= viewportBottom + 1.0) {
            break;
          }
        }
      }

      // Assert Comic 40 is fully in view
      expect(find.text('Comic 40'), findsOneWidget);

      // Assert: page 3 automatically begins loading
      expect(
        pageRequested.contains(3),
        isTrue,
        reason: 'Page 3 should be automatically requested when scrolled to end of page 2',
      );

      // Wait for page 3 load to finish (200ms delay)
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      // Tap down to advance to page 3 content
      await tester.tap(downBtn);
      await tester.pumpAndSettle();

      // Page 3 content appears
      expect(find.text('Comic 41'), findsOneWidget);
    },
  );

  testWidgets(
    'Down button enabled state: enabled at maxScrollExtent with more pages, disabled while loading, disabled at end of all pages',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pageRequested = <int>[];

      await tester.pumpWidget(
        _buildEndLoadTestApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                pageRequested.add(page);
                await Future.delayed(const Duration(milliseconds: 200));
                // 2 pages total (maxPage = 2)
                if (page > 2) return Res(const [], subData: 2);
                final comics = _createMockComics('LimitedComic', (page - 1) * 20, 20);
                return Res(comics, subData: 2);
              },
            ),
          ),
        ),
      );

      // Page 1 initial load
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      final scrollableFinder = find.descendant(
        of: find.byType(ComicList),
        matching: find.byType(Scrollable),
      ).first;

      // Scroll to end of page 1
      for (int i = 0; i < 15; i++) {
        await tester.tap(downBtn);
        await tester.pumpAndSettle();
        if (find.text('LimitedComic 20').evaluate().isNotEmpty) {
          final rect = tester.getRect(find.text('LimitedComic 20'));
          final viewportBottom = tester.getBottomLeft(scrollableFinder).dy;
          if (rect.bottom <= viewportBottom + 1.0) break;
        }
      }

      // At end of page 1, more pages exist (maxPage = 2)
      // Down button MUST be enabled
      expect(QuickNavController.instance.canDownCurrent, isTrue);

      // Trigger load page 2
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(pageRequested.contains(2), isTrue);

      // Scroll to end of page 2 (final page)
      for (int i = 0; i < 20; i++) {
        if (!QuickNavController.instance.canDownCurrent) break;
        await tester.tap(downBtn);
        await tester.pumpAndSettle();
      }

      final pos = tester.state<ScrollableState>(scrollableFinder).position;
      expect(pos.pixels, greaterThanOrEqualTo(pos.maxScrollExtent - 1.0));

      // At end of final page (maxPage = 2), NO MORE PAGES exist
      // canDown MUST become false (disabled)
      expect(
        QuickNavController.instance.canDownCurrent,
        isFalse,
        reason: 'At end of final page with no more pages, canDown must be false',
      );
    },
  );

  testWidgets(
    'Paging mode comicListDisplayMode=paging remains completely functional and unaffected',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['comicListDisplayMode'] = 'paging';

      final pageRequested = <int>[];

      await tester.pumpWidget(
        _buildEndLoadTestApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                pageRequested.add(page);
                final comics = _createMockComics('PagingComic', (page - 1) * 20, 20);
                return Res(comics, subData: 3);
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(pageRequested, equals([1]));
      expect(find.text('PagingComic 1'), findsOneWidget);

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      expect(downBtn, findsOneWidget);

      // Down button works in paging mode without auto-triggering continuous page load
      await tester.tap(downBtn);
      await tester.pumpAndSettle();

      // Page 2 should NOT be automatically appended in paging mode
      expect(pageRequested, equals([1]));
    },
  );

  testWidgets(
    'Auto-discovery page EventsPage: scrolling near end (extentAfter <= 200) triggers loadMore',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      int loadBatchCount = 1;
      final controller = ScrollController();
      final items = List.generate(20, (i) => 'EventItem $i');

      controller.addListener(() {
        if (controller.position.extentAfter <= 200) {
          if (loadBatchCount == 1) {
            loadBatchCount = 2;
            items.addAll(List.generate(20, (i) => 'EventItem ${20 + i}'));
          }
        }
      });

      await tester.pumpWidget(
        _buildEndLoadTestApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ListView.builder(
              controller: controller,
              itemCount: items.length,
              itemBuilder: (ctx, idx) => SizedBox(
                height: 100,
                child: Text(items[idx]),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('EventItem 0'), findsOneWidget);
      expect(loadBatchCount, equals(1));

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));

      // Scroll multiple times until near bottom
      for (int i = 0; i < 4; i++) {
        await tester.tap(downBtn);
        await tester.pumpAndSettle();
      }

      // Assert that loadBatchCount was triggered by scroll listener
      expect(
        loadBatchCount,
        equals(2),
        reason: 'EventsPage scroll listener should be triggered when extentAfter <= 200',
      );
    },
  );

  testWidgets(
    'Auto-discovery page MultiPageLoadingState: scrolling to maxScrollExtent triggers nextPage',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      int pagesLoaded = 1;
      final items = List.generate(15, (i) => 'MixedItem $i');

      await tester.pumpWidget(
        _buildEndLoadTestApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification.metrics.pixels >=
                    notification.metrics.maxScrollExtent - 1.0) {
                  if (pagesLoaded == 1) {
                    pagesLoaded = 2;
                    items.addAll(List.generate(15, (i) => 'MixedItem ${15 + i}'));
                  }
                }
                return false;
              },
              child: ListView.builder(
                itemCount: items.length,
                itemBuilder: (ctx, idx) => SizedBox(
                  height: 100,
                  child: Text(items[idx]),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('MixedItem 0'), findsOneWidget);
      expect(pagesLoaded, equals(1));

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));

      // Scroll to maxScrollExtent
      for (int i = 0; i < 4; i++) {
        await tester.tap(downBtn);
        await tester.pumpAndSettle();
      }

      // Assert that NotificationListener received notification and loaded page 2
      expect(
        pagesLoaded,
        equals(2),
        reason: 'MultiPageLoadingState NotificationListener should trigger on reaching maxScrollExtent',
      );
    },
  );

  testWidgets(
    'Down/up button states during loading: can scroll down when not at end, disabled at end while loading, auto-restores when loaded, disabled at end of all pages, up unaffected',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Completer<Res<List<Comic>>>? page2Completer;
      final pageRequested = <int>[];

      await tester.pumpWidget(
        _buildEndLoadTestApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                pageRequested.add(page);
                if (page == 1) {
                  // Page 1 has 30 items
                  final comics = _createMockComics('AsyncComic', 0, 30);
                  return Res(comics, subData: 2);
                }
                if (page == 2) {
                  page2Completer = Completer<Res<List<Comic>>>();
                  return page2Completer!.future;
                }
                return Res(const [], subData: 2);
              },
            ),
          ),
        ),
      );

      // Page 1 initial load
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      final upBtn = find.byKey(const ValueKey('quick-nav-up'));
      final scrollableFinder = find.descendant(
        of: find.byType(ComicList),
        matching: find.byType(Scrollable),
      ).first;

      // Initially at top, down button is enabled
      expect(QuickNavController.instance.canDownCurrent, isTrue);

      // Step down until page 2 is requested while still having room before the absolute end
      while (!pageRequested.contains(2)) {
        await tester.tap(downBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Page 2 request has been issued, but page2Completer is NOT completed yet
      expect(page2Completer, isNotNull);
      expect(page2Completer!.isCompleted, isFalse);

      final pos = tester.state<ScrollableState>(scrollableFinder).position;
      // Ensure we are NOT yet at the absolute end (extentAfter > 1.0)
      expect(pos.extentAfter, greaterThan(1.0));

      // 1. Requirement: "加载中、离末尾还有一屏时，向下按钮可点且能滚动"
      expect(QuickNavController.instance.canDownCurrent, isTrue);

      final pixelsBeforeDown = pos.pixels;
      await tester.tap(downBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(pos.pixels, greaterThan(pixelsBeforeDown));

      // 2. Requirement: "向上按钮也检查：加载中不应该影响向上"
      expect(QuickNavController.instance.canUpCurrent, isTrue);
      final pixelsBeforeUp = pos.pixels;
      await tester.tap(upBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(pos.pixels, lessThan(pixelsBeforeUp));

      // 3. Scroll all the way to the end of page 1 while page 2 is STILL loading
      while (pos.extentAfter > 1.0) {
        await tester.tap(downBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(pos.extentAfter, lessThanOrEqualTo(1.0));

      // Requirement: "滚到末尾且仍在加载时置灰"
      expect(page2Completer!.isCompleted, isFalse);
      expect(QuickNavController.instance.canDownCurrent, isFalse);

      // Up button remains enabled even at end while loading
      expect(QuickNavController.instance.canUpCurrent, isTrue);

      // 4. Requirement: "加载完成后自动恢复"
      final page2Comics = _createMockComics('AsyncComic', 30, 20);
      page2Completer!.complete(Res(page2Comics, subData: 2));
      await tester.pump();
      await tester.pumpAndSettle();

      // Page 2 loaded! Since new content arrived, we are no longer at maxScrollExtent,
      // and down button is automatically restored to enabled
      expect(pos.extentAfter, greaterThan(1.0));
      expect(QuickNavController.instance.canDownCurrent, isTrue);

      // 5. Requirement: "没有更多页时在末尾置灰"
      // Scroll to the end of page 2 (maxPage = 2, no page 3)
      while (QuickNavController.instance.canDownCurrent) {
        await tester.tap(downBtn);
        await tester.pumpAndSettle();
      }
      expect(pos.extentAfter, lessThanOrEqualTo(1.0));
      expect(QuickNavController.instance.canDownCurrent, isFalse);
    },
  );
}
