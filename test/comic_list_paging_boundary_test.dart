import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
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
import 'package:venera/foundation/list_scroll_direction.dart';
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

Widget _buildPagingApp({
  required Widget child,
  required Size size,
}) {
  return MaterialApp(
    navigatorKey: App.rootNavigatorKey,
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
    tempDir = await Directory.systemTemp.createTemp('comic_list_paging_test_');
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
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  setUp(() {
    QuickNavController.instance.resetForTest();
    appdata.settings['quickNavEnabled'] = true;
    appdata.settings['comicListDisplayMode'] = 'paging';
    appdata.settings['quickNavPageBoundary'] = 'off';
    appdata.settings['comicDisplayMode'] = 'detailed';
  });

  group('Paging boundary navigation matrix (heights x tile modes)', () {
    const testHeights = [600.0, 733.0, 900.0];
    const testModes = ['detailed', 'brief'];

    for (final height in testHeights) {
      for (final mode in testModes) {
        testWidgets(
          'Paging boundary: height=$height, mode=$mode: explicit click flips even when scroll-boundary off, clamps at 3, reverses to page 1',
          (tester) async {
            tester.view.physicalSize = Size(800, height);
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);

            appdata.settings['comicListDisplayMode'] = 'paging';
            appdata.settings['comicDisplayMode'] = mode;
            appdata.settings['quickNavPageBoundary'] = 'off';

            final pageRequested = <int>[];

            await tester.pumpWidget(
              _buildPagingApp(
                size: Size(800, height),
                child: PaneScope(
                  pane: QuickNavPane.single,
                  child: ComicList(
                    loadPage: (page) async {
                      pageRequested.add(page);
                      await Future.delayed(const Duration(milliseconds: 20));
                      if (page > 3) return Res(const [], subData: 3);
                      final comics = _createMockComics('Comic', (page - 1) * 20, 20);
                      return Res(comics, subData: 3);
                    },
                  ),
                ),
              ),
            );

            // Wait for Page 1 initial load
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));
            await tester.pumpAndSettle();

            final downBtn = find.byKey(const ValueKey('quick-nav-down'));
            final upBtn = find.byKey(const ValueKey('quick-nav-up'));
            final scrollableFinder = find.descendant(
              of: find.byType(ComicList),
              matching: find.byType(Scrollable),
            ).first;

            // Page 1 is displayed
            expect(find.text('Page 1 / 3'), findsWidgets);
            // On page 1 at top: up button is disabled
            expect(QuickNavController.instance.canUpCurrent, isFalse);

            // --- 1. Test quickNavPageBoundary = 'off' ---
            // Scroll to end of page 1
            for (int i = 0; i < 20; i++) {
              final pos = tester.state<ScrollableState>(scrollableFinder).position;
              if (pos.extentAfter <= 1.0) break;
              await tester.tap(downBtn);
              await tester.pumpAndSettle();
            }

            final posP1End = tester.state<ScrollableState>(scrollableFinder).position;
            expect(posP1End.extentAfter, lessThanOrEqualTo(1.0));

            // Setting 'off' only disables scroll-triggered flipping; an
            // explicit down-button click at the bottom still flips to page 2.
            await tester.tap(downBtn);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));
            await tester.pumpAndSettle();
            expect(find.text('Page 2 / 3'), findsWidgets);
            expect(pageRequested.contains(2), isTrue);
            // Explicit up click at top flips back to page 1 (bottom).
            await tester.tap(upBtn);
            await tester.pumpAndSettle();
            expect(find.text('Page 1 / 3'), findsWidgets);

            // --- 2. Switch setting to 'down' ---
            appdata.settings['quickNavPageBoundary'] = 'down';
            QuickNavController.instance.notifyListeners();
            await tester.pumpAndSettle();

            // At bottom of page 1 with 'down' setting: tooltip becomes "Next page".tl
            final resolvedDown = QuickNavController.instance.resolve();
            expect(resolvedDown.downLabel, equals('Next page'.tl));
            expect(QuickNavController.instance.canDownCurrent, isTrue);

            // Tap down: flips to page 2!
            await tester.tap(downBtn);
            // Allow page 2 async load to resolve
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));
            await tester.pumpAndSettle();

            // Page 2 is now active
            expect(find.text('Page 2 / 3'), findsWidgets);
            final posP2 = tester.state<ScrollableState>(scrollableFinder).position;
            expect(posP2.pixels, equals(0.0)); // Top of page 2
            expect(find.text('Comic 21'), findsOneWidget); // First comic is in view

            // On page 2 at top: explicit up click flips back to page 1,
            // then explicit down click at its bottom returns to page 2.
            await tester.tap(upBtn);
            await tester.pumpAndSettle();
            expect(find.text('Page 1 / 3'), findsWidgets);
            await tester.tap(downBtn);
            await tester.pumpAndSettle();
            expect(find.text('Page 2 / 3'), findsWidgets);

            // --- 3. Switch setting to 'both' ---
            appdata.settings['quickNavPageBoundary'] = 'both';
            QuickNavController.instance.notifyListeners();
            await tester.pumpAndSettle();

            // On page 2 at top with setting 'both': up tooltip becomes "Previous page".tl
            final resolvedUp = QuickNavController.instance.resolve();
            expect(resolvedUp.upLabel, equals('Previous page'.tl));
            expect(QuickNavController.instance.canUpCurrent, isTrue);

            // Tap up: flips back to page 1!
            await tester.tap(upBtn);
            await tester.pumpAndSettle();

            // Page 1 is active again, positioned at maxScrollExtent (bottom)
            expect(find.text('Page 1 / 3'), findsWidgets);
            final posP1Reversed = tester.state<ScrollableState>(scrollableFinder).position;
            expect(posP1Reversed.pixels, greaterThanOrEqualTo(posP1Reversed.maxScrollExtent - 1.0));
            expect(find.text('Comic 20'), findsOneWidget); // Last comic of page 1 is visible

            // Advance through page 2 and page 3 to test end boundary
            // Flip to page 2:
            await tester.tap(downBtn);
            await tester.pumpAndSettle();
            expect(find.text('Page 2 / 3'), findsWidgets);

            // Scroll to end of page 2
            for (int i = 0; i < 20; i++) {
              final pos = tester.state<ScrollableState>(scrollableFinder).position;
              if (pos.extentAfter <= 1.0) break;
              await tester.tap(downBtn);
              await tester.pumpAndSettle();
            }

            // Flip to page 3 (last page)
            await tester.tap(downBtn);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 50));
            await tester.pumpAndSettle();
            expect(find.text('Page 3 / 3'), findsWidgets);

            // Scroll to end of page 3
            for (int i = 0; i < 20; i++) {
              final pos = tester.state<ScrollableState>(scrollableFinder).position;
              if (pos.extentAfter <= 1.0) break;
              await tester.tap(downBtn);
              await tester.pumpAndSettle();
            }

            // At end of final page (page 3 / 3): down button MUST be disabled (canDown == false)
            expect(
              QuickNavController.instance.canDownCurrent,
              isFalse,
              reason: 'At end of final page, down button must be disabled',
            );
          },
        );
      }
    }
  });

  testWidgets(
    'Async loading during page flip: buttons disabled while loading, rapid double click flips once, restores when loaded',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['comicListDisplayMode'] = 'paging';
      appdata.settings['quickNavPageBoundary'] = 'both';

      Completer<Res<List<Comic>>>? page2Completer;
      int page2RequestCount = 0;

      await tester.pumpWidget(
        _buildPagingApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                if (page == 1) {
                  return Res(_createMockComics('AsyncComic', 0, 20), subData: 3);
                }
                if (page == 2) {
                  page2RequestCount++;
                  page2Completer = Completer<Res<List<Comic>>>();
                  return page2Completer!.future;
                }
                return Res(_createMockComics('AsyncComic', 40, 20), subData: 3);
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('Page 1 / 3'), findsWidgets);

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      final scrollableFinder = find.descendant(
        of: find.byType(ComicList),
        matching: find.byType(Scrollable),
      ).first;

      // Scroll to bottom of page 1
      for (int i = 0; i < 20; i++) {
        final pos = tester.state<ScrollableState>(scrollableFinder).position;
        if (pos.extentAfter <= 1.0) break;
        await tester.tap(downBtn);
        await tester.pumpAndSettle();
      }

      // Tap down to trigger page 2 flip
      await tester.tap(downBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(page2Completer, isNotNull);
      expect(page2Completer!.isCompleted, isFalse);
      expect(page2RequestCount, equals(1));

      // While page 2 is loading: both buttons MUST be disabled
      expect(QuickNavController.instance.canDownCurrent, isFalse);
      expect(QuickNavController.instance.canUpCurrent, isFalse);

      // Rapid consecutive tap while loading must NOT initiate another page load
      await tester.tap(downBtn);
      await tester.pump(const Duration(milliseconds: 50));
      expect(page2RequestCount, equals(1));

      // Complete page 2 loading
      page2Completer!.complete(Res(_createMockComics('AsyncComic', 20, 20), subData: 3));
      await tester.pump();
      await tester.pumpAndSettle();

      // Page 2 is now loaded and buttons restored
      expect(find.text('Page 2 / 3'), findsWidgets);
      expect(QuickNavController.instance.canDownCurrent, isTrue);
      expect(QuickNavController.instance.canUpCurrent, isTrue);
    },
  );

  testWidgets(
    'Target page load failure: stays on current page, page number unchanged, does not scroll, renders error interface',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['comicListDisplayMode'] = 'paging';
      appdata.settings['quickNavPageBoundary'] = 'both';

      await tester.pumpWidget(
        _buildPagingApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                if (page == 1) {
                  return Res(_createMockComics('FailComic', 0, 20), subData: 3);
                }
                // Page 2 fails
                return Res.error('Mock Network Error 500');
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('Page 1 / 3'), findsWidgets);

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      final scrollableFinder = find.descendant(
        of: find.byType(ComicList),
        matching: find.byType(Scrollable),
      ).first;

      // Scroll to bottom of page 1
      for (int i = 0; i < 20; i++) {
        final pos = tester.state<ScrollableState>(scrollableFinder).position;
        if (pos.extentAfter <= 1.0) break;
        await tester.tap(downBtn);
        await tester.pumpAndSettle();
      }

      // Trigger flip to page 2 (which fails)
      await tester.tap(downBtn);
      await tester.pump();
      await tester.pumpAndSettle();

      // Requirement: "留在当前页，页码不变，不滚动，出现原版的错误界面"
      expect(find.text('Page 1 / 3'), findsWidgets); // Page number unchanged
      expect(find.text('Mock Network Error 500'), findsOneWidget); // Original error UI
    },
  );

  testWidgets(
    'Continuous mode is completely unaffected by quickNavPageBoundary setting',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['comicListDisplayMode'] = 'continuous';
      appdata.settings['quickNavPageBoundary'] = 'both';

      final pageRequested = <int>[];

      await tester.pumpWidget(
        _buildPagingApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                pageRequested.add(page);
                return Res(_createMockComics('ContComic', (page - 1) * 20, 20), subData: 3);
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(pageRequested.contains(1), isTrue);

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      final scrollableFinder = find.descendant(
        of: find.byType(ComicList),
        matching: find.byType(Scrollable),
      ).first;

      // In continuous mode, scroll to bottom until page 2 is requested
      for (int i = 0; i < 20; i++) {
        await tester.tap(downBtn);
        await tester.pumpAndSettle();
        if (pageRequested.contains(2)) break;
      }

      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      // Page 2 is loaded continuously, NOT by page boundary flip
      expect(pageRequested.contains(2), isTrue);

      // Tap down to advance into page 2 content
      for (int i = 0; i < 10; i++) {
        if (find.text('ContComic 21').evaluate().isNotEmpty) break;
        await tester.tap(downBtn);
        await tester.pumpAndSettle();
      }
      expect(find.text('ContComic 21'), findsOneWidget);
    },
  );

  testWidgets(
    'When quickNavEnabled is false, boundary page turn is disabled',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['comicListDisplayMode'] = 'paging';
      appdata.settings['quickNavPageBoundary'] = 'both';
      appdata.settings['quickNavEnabled'] = false; // Master switch OFF

      final pageRequested = <int>[];

      await tester.pumpWidget(
        _buildPagingApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                pageRequested.add(page);
                return Res(_createMockComics('DisabledComic', (page - 1) * 20, 20), subData: 3);
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('Page 1 / 3'), findsWidgets);

      final scrollableFinder = find.descendant(
        of: find.byType(ComicList),
        matching: find.byType(Scrollable),
      ).first;

      // Scroll to bottom manually
      final scrollableState = tester.state<ScrollableState>(scrollableFinder);
      scrollableState.position.jumpTo(scrollableState.position.maxScrollExtent);
      await tester.pumpAndSettle();

      // QuickNavController should not have active boundary flip since master switch is false
      expect(QuickNavController.instance.canDownCurrent, isFalse);
    },
  );

  testWidgets(
    'Outer NotificationListener receives scroll notifications without interruption',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final receivedNotifications = <ScrollNotification>[];

      await tester.pumpWidget(
        _buildPagingApp(
          size: const Size(800, 600),
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              receivedNotifications.add(notification);
              return false;
            },
            child: PaneScope(
              pane: QuickNavPane.single,
              child: ComicList(
                loadPage: (page) async {
                  return Res(_createMockComics('NotifComic', 0, 20), subData: 3);
                },
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      await tester.tap(downBtn);
      await tester.pumpAndSettle();

      // Outer listener must receive scroll notifications
      expect(receivedNotifications, isNotEmpty);
      expect(
        receivedNotifications.any((n) => n is ScrollUpdateNotification),
        isTrue,
        reason: 'Outer NotificationListener must receive ScrollUpdateNotification',
      );
    },
  );

  group('Original PageSelector regression and boundary independence tests', () {
    testWidgets(
      'Paging mode: PageSelector Next and Back restore scroll position via PageStorage when quickNavPageBoundary is off',
      (tester) async {
        appdata.settings['quickNavPageBoundary'] = 'off';
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _buildPagingApp(
            size: const Size(800, 600),
            child: PaneScope(
              pane: QuickNavPane.single,
              child: ComicList(
                enablePageStorage: true,
                loadPage: (page) async {
                  return Res(_createMockComics('Page$page', 0, 20), subData: 3);
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Page 1 / 3'), findsOneWidget);
        expect(find.text('Page1 1'), findsOneWidget);

        final scrollableFinder = find.descendant(
          of: find.byType(ComicList),
          matching: find.byType(Scrollable),
        ).first;

        // Scroll to 20.0 on page 1 (an intermediate position, not 0 and not bottom)
        final scrollableState1 = tester.state<ScrollableState>(scrollableFinder);
        scrollableState1.position.jumpTo(20.0);
        await tester.pumpAndSettle();
        expect(tester.state<ScrollableState>(scrollableFinder).position.pixels, equals(20.0));

        final nextBtn = find.widgetWithText(FilledButton, 'Next'.tl).first;
        await tester.tap(nextBtn);
        await tester.pumpAndSettle();

        expect(find.text('Page 2 / 3'), findsOneWidget);
        expect(find.text('Page2 1'), findsOneWidget);

        // Scroll to 25.0 on page 2 (intermediate position, not 0 and not bottom)
        final scrollableState2 = tester.state<ScrollableState>(scrollableFinder);
        scrollableState2.position.jumpTo(25.0);
        await tester.pumpAndSettle();

        // Tap in-page selector "Back" (center of top selector button is at y = 3.0, visible in viewport)
        final backBtn = find.widgetWithText(FilledButton, 'Back'.tl).first;
        await tester.tap(backBtn);
        await tester.pumpAndSettle();

        expect(find.text('Page 1 / 3'), findsOneWidget);
        // Restored by PageStorage to exactly 20.0, NOT 0.0 and NOT maxScrollExtent!
        final p1Restored = tester.state<ScrollableState>(scrollableFinder).position.pixels;
        expect(p1Restored, equals(20.0));
        expect(p1Restored, isNot(equals(0.0)));
        expect(p1Restored, isNot(equals(tester.state<ScrollableState>(scrollableFinder).position.maxScrollExtent)));

        // Tap in-page selector "Next" again to return to page 2
        await tester.tap(find.widgetWithText(FilledButton, 'Next'.tl).first);
        await tester.pumpAndSettle();

        expect(find.text('Page 2 / 3'), findsOneWidget);
        // Restored by PageStorage to exactly 25.0
        final p2Restored = tester.state<ScrollableState>(scrollableFinder).position.pixels;
        expect(p2Restored, equals(25.0));
        expect(p2Restored, isNot(equals(0.0)));
        expect(p2Restored, isNot(equals(tester.state<ScrollableState>(scrollableFinder).position.maxScrollExtent)));
      },
    );

    testWidgets(
      'Paging mode: PageSelector Back restores offset without PageStorage (category/ranking/search)',
      (tester) async {
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(_buildPagingApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              // enablePageStorage defaults false, as on
              // category/ranking/search surfaces.
              loadPage: (page) async =>
                  Res(_createMockComics('Page$page', 0, 20), subData: 3),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        final scrollableFinder = find.descendant(
          of: find.byType(ComicList),
          matching: find.byType(Scrollable),
        ).first;
        tester.state<ScrollableState>(scrollableFinder).position.jumpTo(20.0);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Next'.tl).first);
        await tester.pumpAndSettle();
        expect(find.text('Page 2 / 3'), findsOneWidget);
        expect(
            tester.state<ScrollableState>(scrollableFinder).position.pixels,
            equals(0.0));
        await tester.tap(find.widgetWithText(FilledButton, 'Back'.tl).first);
        await tester.pumpAndSettle();
        expect(find.text('Page 1 / 3'), findsOneWidget);
        expect(
            tester.state<ScrollableState>(scrollableFinder).position.pixels,
            equals(20.0));
      },
    );

    testWidgets(
      'Paging mode: PageSelector Jump dialog navigates to specific page correctly',
      (tester) async {
        appdata.settings['quickNavPageBoundary'] = 'off';
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _buildPagingApp(
            size: const Size(800, 600),
            child: PaneScope(
              pane: QuickNavPane.single,
              child: ComicList(
                loadPage: (page) async {
                  return Res(_createMockComics('Jump$page', 0, 20), subData: 5);
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Page 1 / 5'), findsOneWidget);

        // Tap "Page 1 / 5" to open Jump dialog
        await tester.tap(find.text('Page 1 / 5').first);
        await tester.pumpAndSettle();

        expect(find.byType(ContentDialog), findsOneWidget);
        expect(find.text('Jump to page'.tl), findsOneWidget);

        // Enter "4"
        await tester.enterText(find.byType(TextField), '4');
        await tester.pumpAndSettle();

        // Tap "Jump"
        await tester.tap(find.widgetWithText(Button, 'Jump'.tl));
        await tester.pumpAndSettle();

        expect(find.text('Page 4 / 5'), findsOneWidget);
        expect(find.text('Jump4 1'), findsOneWidget);
      },
    );

    testWidgets(
      'Paging mode: PageSelector clears error state on page switch and recovers',
      (tester) async {
        appdata.settings['quickNavPageBoundary'] = 'off';
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        bool failPage1 = true;

        await tester.pumpWidget(
          _buildPagingApp(
            size: const Size(800, 600),
            child: PaneScope(
              pane: QuickNavPane.single,
              child: ComicList(
                loadPage: (page) async {
                  if (page == 1 && failPage1) {
                    return Res.error('Mock Network Failure');
                  }
                  return Res(_createMockComics('Err$page', 0, 20), subData: 3);
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Error message is displayed with NetworkError
        expect(find.byType(NetworkError), findsOneWidget);
        expect(find.text('Mock Network Failure'), findsOneWidget);

        // In-page selector is rendered above error
        final nextBtn = find.widgetWithText(FilledButton, 'Next'.tl);
        expect(nextBtn, findsOneWidget);

        // Tap "Next"
        await tester.tap(nextBtn);
        await tester.pumpAndSettle();

        // Error is cleared, navigated to page 2
        expect(find.byType(NetworkError), findsNothing);
        expect(find.text('Page 2 / 3'), findsOneWidget);
        expect(find.text('Err2 1'), findsOneWidget);
      },
    );

    testWidgets(
      'Paging mode: PageSelector buttons do not lock during rapid clicks (matches original behavior)',
      (tester) async {
        appdata.settings['quickNavPageBoundary'] = 'off';
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // Load page 1
        await tester.pumpWidget(
          _buildPagingApp(
            size: const Size(800, 600),
            child: PaneScope(
              pane: QuickNavPane.single,
              child: ComicList(
                loadPage: (page) async {
                  return Res(_createMockComics('Rapid$page', 0, 20), subData: 5);
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Visit page 2 to cache it, then back to 1
        await tester.tap(find.widgetWithText(FilledButton, 'Next'.tl).first);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Back'.tl).first);
        await tester.pumpAndSettle();

        expect(find.text('Page 1 / 5'), findsOneWidget);

        // When page 2 is cached, tapping Next quickly twice advances past page 2 to page 3,
        // proving there is no _isPageTurning lock on the page selector buttons.
        final nextBtn = find.widgetWithText(FilledButton, 'Next'.tl).first;
        await tester.tap(nextBtn);
        await tester.pump(); // frame to render page 2
        await tester.tap(find.widgetWithText(FilledButton, 'Next'.tl).first);
        await tester.pumpAndSettle();

        expect(find.text('Page 3 / 5'), findsOneWidget);
      },
    );

    testWidgets(
      'Paging mode: PageSelector in-page buttons behave identically under down and both boundary settings',
      (tester) async {
        for (final boundaryMode in ['down', 'both']) {
          appdata.settings['quickNavPageBoundary'] = boundaryMode;
          tester.view.physicalSize = const Size(800, 600);
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            _buildPagingApp(
              size: const Size(800, 600),
              child: PaneScope(
                pane: QuickNavPane.single,
                child: ComicList(
                  enablePageStorage: true,
                  loadPage: (page) async {
                    return Res(_createMockComics('Mode$page', 0, 20), subData: 3);
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final scrollableFinder = find.descendant(
            of: find.byType(ComicList),
            matching: find.byType(Scrollable),
          ).first;

          // Scroll to 20.0 on page 1 (an intermediate position, not 0 and not bottom)
          tester.state<ScrollableState>(scrollableFinder).position.jumpTo(20.0);
          await tester.pumpAndSettle();

          // Click in-page Next
          await tester.tap(find.widgetWithText(FilledButton, 'Next'.tl).first);
          await tester.pumpAndSettle();
          expect(find.text('Page 2 / 3'), findsOneWidget);

          // Click in-page Back
          await tester.tap(find.widgetWithText(FilledButton, 'Back'.tl).first);
          await tester.pumpAndSettle();
          expect(find.text('Page 1 / 3'), findsOneWidget);

          // Page 1 scroll position must be restored by PageStorage (20.0), NOT 0.0 or bottom
          final restored = tester.state<ScrollableState>(scrollableFinder).position.pixels;
          expect(restored, equals(20.0));
          expect(restored, isNot(equals(0.0)));
          expect(restored, isNot(equals(tester.state<ScrollableState>(scrollableFinder).position.maxScrollExtent)));
        }
      },
    );

    testWidgets(
      'Continuous mode: Outer NotificationListener receives scroll notifications without interruption',
      (tester) async {
        appdata.settings['comicListDisplayMode'] = 'continuous';
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final receivedNotifications = <ScrollNotification>[];

        await tester.pumpWidget(
          _buildPagingApp(
            size: const Size(800, 600),
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                receivedNotifications.add(notification);
                return false;
              },
              child: PaneScope(
                pane: QuickNavPane.single,
                child: ComicList(
                  loadPage: (page) async {
                    return Res(_createMockComics('ContNotif', (page - 1) * 20, 20), subData: 3);
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap quick nav down button to trigger continuous scrolling
        final downBtn = find.byKey(const ValueKey('quick-nav-down'));
        await tester.tap(downBtn);
        await tester.pumpAndSettle();

        // Outer listener must receive scroll notifications in continuous mode as well
        expect(receivedNotifications, isNotEmpty);
        expect(
          receivedNotifications.any((n) => n is ScrollUpdateNotification),
          isTrue,
          reason: 'Outer NotificationListener must receive ScrollUpdateNotification in continuous mode',
        );
      },
    );
  });

  testWidgets(
    'mouse wheel to last comic does not auto-flip data page',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      appdata.settings['quickNavPageBoundary'] = 'both';
      final requested = <int>[];
      await tester.pumpWidget(_buildPagingApp(
        size: const Size(800, 600),
        child: PaneScope(
          pane: QuickNavPane.single,
          child: ComicList(loadPage: (page) async {
            requested.add(page);
            return Res(_createMockComics('WheelComic', (page - 1) * 20, 20),
                subData: 3);
          }),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Page 1 / 3'), findsWidgets);
      // Wheel-scroll far past the bottom in several notches.
      for (var i = 0; i < 12; i++) {
        await tester.sendEventToBinding(PointerScrollEvent(
          position: const Offset(500, 300),
          scrollDelta: const Offset(0, 600),
        ));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
      expect(find.text('Page 1 / 3'), findsWidgets,
          reason: 'manual wheel must not auto-flip');
      expect(requested.where((p) => p == 2), isEmpty);
      // Trackpad PanZoom to bottom also must not flip.
      await tester.sendEventToBinding(PointerPanZoomStartEvent(
          position: const Offset(500, 300)));
      await tester.sendEventToBinding(PointerPanZoomUpdateEvent(
          position: const Offset(500, 300),
          pan: const Offset(0, -2000), panDelta: const Offset(0, -2000)));
      await tester.sendEventToBinding(PointerPanZoomEndEvent(
          position: const Offset(500, 300)));
      await tester.pumpAndSettle();
      expect(find.text('Page 1 / 3'), findsWidgets,
          reason: 'panzoom must not auto-flip');
      // A real drag right after wheel input flips immediately
      // (source-based, no 600ms time gate killing it).
      await tester.drag(find.byType(CustomScrollView).last,
          const Offset(0, 500));
      await tester.pumpAndSettle();
      await tester.fling(find.byType(CustomScrollView).last,
          const Offset(0, -1200), 3000);
      await tester.pumpAndSettle();
      expect(find.text('Page 2 / 3'), findsWidgets,
          reason: 'drag after wheel still auto-flips at bottom');
    },
  );

  group('refresh concurrency', () {
    void refreshSettings() {
      appdata.settings['comicListDisplayMode'] = 'paging';
      appdata.settings['quickNavEnabled'] = false;
      appdata.settings['quickNavPrefetchPages'] = 0;
      appdata.settings[ListScrollDirectionPrefs.key] = null;
    }

    testWidgets(
        'refresh during optimistic flip: stale failure must not roll back over refresh',
        (tester) async {
      refreshSettings();
      final key = GlobalKey<ComicListState>();
      Completer<Res<List<Comic>>>? page2;
      var page1Loads = 0;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ComicList(
        key: key,
        loadPage: (page) {
          if (page == 2) {
            page2 = Completer<Res<List<Comic>>>();
            return page2!.future;
          }
          page1Loads++;
          return Future.value(Res(
              _createMockComics(page1Loads == 1 ? 'Old' : 'Fresh', 0, 20),
              subData: 3));
        },
      ))));
      await tester.pumpAndSettle();
      expect(find.text('Old 1'), findsWidgets);
      // Optimistic flip to page 2, load still in flight.
      final flip = key.currentState!.boundaryNextPage();
      await tester.pump();
      expect(key.currentState!.page, 2);
      expect(key.currentState!.isPageTurning, isTrue);
      // Refresh supersedes the turn and reloads page 1.
      key.currentState!.refresh();
      await tester.pumpAndSettle();
      expect(key.currentState!.page, 1);
      expect(find.text('Fresh 1'), findsWidgets);
      // The stale page-2 load now fails: no rollback, no error stamp.
      page2!.complete(Res.error('stale failure'));
      expect(await flip, isFalse);
      await tester.pumpAndSettle();
      expect(key.currentState!.page, 1,
          reason: 'stale rollback must not overwrite refresh');
      expect(key.currentState!.errorMessage, isNull);
      expect(key.currentState!.failedPageTarget, isNull);
      expect(find.byType(NetworkError), findsNothing);
      expect(find.text('Fresh 1'), findsWidgets);
      expect(key.currentState!.data.keys, [1]);
    });

    testWidgets(
        'refresh during optimistic flip: stale success must not insert or move page',
        (tester) async {
      refreshSettings();
      final key = GlobalKey<ComicListState>();
      Completer<Res<List<Comic>>>? page2;
      var page1Loads = 0;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ComicList(
        key: key,
        loadPage: (page) {
          if (page == 2) {
            page2 = Completer<Res<List<Comic>>>();
            return page2!.future;
          }
          page1Loads++;
          return Future.value(Res(
              _createMockComics(page1Loads == 1 ? 'Old' : 'Fresh', 0, 20),
              subData: 3));
        },
      ))));
      await tester.pumpAndSettle();
      final flip = key.currentState!.boundaryNextPage();
      await tester.pump();
      key.currentState!.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Fresh 1'), findsWidgets);
      page2!.complete(Res(_createMockComics('Stale', 20, 20), subData: 3));
      expect(await flip, isFalse);
      await tester.pumpAndSettle();
      expect(key.currentState!.page, 1);
      expect(key.currentState!.data.keys, [1],
          reason: 'stale page must not enter refreshed data');
      expect(find.text('Fresh 1'), findsWidgets);
      // A new turn after refresh still works (flag not stuck/cleared).
      final flip2 = key.currentState!.boundaryNextPage();
      await tester.pump();
      page2!.complete(Res(_createMockComics('Fresh2', 20, 20), subData: 3));
      await tester.pumpAndSettle();
      expect(await flip2, isTrue);
      expect(key.currentState!.page, 2);
    });

    testWidgets(
        'refresh clears stale failed target: Retry retries refreshed page 1',
        (tester) async {
      refreshSettings();
      final key = GlobalKey<ComicListState>();
      final requested = <int>[];
      var failPage1 = false;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ComicList(
        key: key,
        loadPage: (page) async {
          requested.add(page);
          if (page == 2) return Res.error('page2 down');
          if (failPage1) return Res.error('page1 down');
          return Res(_createMockComics('RetryComic', 0, 20), subData: 3);
        },
      ))));
      await tester.pumpAndSettle();
      // Flip to page 2 fails and rolls back with failed target 2.
      expect(await key.currentState!.boundaryNextPage(), isFalse);
      await tester.pumpAndSettle();
      expect(key.currentState!.failedPageTarget, 2);
      expect(find.text('page2 down'), findsOneWidget);
      // Refresh, and the refreshed page 1 fails instead.
      failPage1 = true;
      key.currentState!.refresh();
      await tester.pumpAndSettle();
      expect(key.currentState!.failedPageTarget, isNull,
          reason: 'refresh must clear the stale failed target');
      expect(find.text('page1 down'), findsOneWidget);
      // Retry must retry page 1, not jump to the old page 2.
      failPage1 = false;
      requested.clear();
      await tester.tap(find.widgetWithText(FilledButton, 'Retry'.tl));
      await tester.pumpAndSettle();
      expect(requested, [1]);
      expect(key.currentState!.page, 1);
      expect(find.text('RetryComic 1'), findsWidgets);
    });

    testWidgets('refresh invalidates PageStorage offset, reload returns top',
        (tester) async {
      refreshSettings();
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey<ComicListState>();
      var loads = 0;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ComicList(
        key: key,
        enablePageStorage: true,
        loadPage: (page) async {
          loads++;
          return Res(
              _createMockComics('Stored$page', (page - 1) * 20, 20),
              subData: 3);
        },
      ))));
      await tester.pumpAndSettle();
      final scrollable = find
          .descendant(
              of: find.byType(ComicList), matching: find.byType(Scrollable))
          .first;
      double pixels() =>
          tester.state<ScrollableState>(scrollable).position.pixels;
      // Store a page-1 offset, then move to page 2 and scroll there.
      tester.state<ScrollableState>(scrollable).position.jumpTo(200);
      await tester.pumpAndSettle();
      expect(await key.currentState!.boundaryNextPage(), isTrue);
      await tester.pumpAndSettle();
      expect(key.currentState!.page, 2);
      tester.state<ScrollableState>(scrollable).position.jumpTo(150);
      await tester.pumpAndSettle();
      expect(pixels(), 150);
      // Refresh reloads page 1 at the top, not at the stored 200.
      key.currentState!.refresh();
      await tester.pumpAndSettle();
      expect(key.currentState!.page, 1);
      expect(loads, greaterThan(2));
      expect(pixels(), 0.0,
          reason: 'refresh must invalidate the PageStorage offset');
      expect(find.text('Stored1 1'), findsWidgets);
    });

    testWidgets(
        'refresh during cursor load: stale cursor page must not overwrite',
        (tester) async {
      refreshSettings();
      final key = GlobalKey<ComicListState>();
      Completer<Res<List<Comic>>>? staleNext;
      var firstLoads = 0;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ComicList(
        key: key,
        loadNext: (cursor) {
          if (cursor == null) {
            firstLoads++;
            return Future.value(Res(
                _createMockComics(
                    firstLoads == 1 ? 'CursorOld' : 'CursorFresh', 0, 20),
                subData: 'cursor2'));
          }
          staleNext = Completer<Res<List<Comic>>>();
          return staleNext!.future;
        },
      ))));
      await tester.pumpAndSettle();
      expect(find.text('CursorOld 1'), findsWidgets);
      final flip = key.currentState!.boundaryNextPage();
      await tester.pump();
      expect(staleNext, isNotNull);
      key.currentState!.refresh();
      await tester.pumpAndSettle();
      expect(find.text('CursorFresh 1'), findsWidgets);
      expect(key.currentState!.nextUrl, 'cursor2');
      staleNext!.complete(
          Res(_createMockComics('CursorStale', 20, 20), subData: 'cursor3'));
      expect(await flip, isFalse);
      await tester.pumpAndSettle();
      expect(key.currentState!.page, 1);
      expect(key.currentState!.data.keys, [1],
          reason: 'stale cursor page must not enter refreshed data');
      expect(key.currentState!.nextUrl, 'cursor2',
          reason: 'stale cursor must not replace refreshed cursor');
      expect(key.currentState!.errorMessage, isNull);
    });
  });
}
