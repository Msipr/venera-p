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

List<Comic> _createMockComics(String prefix, int start, int count) {
  return List.generate(
    count,
    (i) => Comic(
      '$prefix ${start + i}',
      '',
      '${prefix}_id_${start + i}',
      null,
      null,
      'Description for comic ${start + i}',
      'local',
      null,
      null,
    ),
  );
}

Widget _buildSnapTestApp({
  required Widget child,
  required Size size,
}) {
  return MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: size.width,
        height: size.height,
        child: NaviPane(
          paneItems: [
            PaneItemEntry(
              label: 'Home',
              icon: Icons.home_outlined,
              activeIcon: Icons.home,
            ),
          ],
          paneActions: const [],
          pageBuilder: (_) => child,
          observer: NaviObserver(),
          navigatorKey: GlobalKey<NavigatorState>(),
          navPosition: 'left',
          navBehavior: 'labeled',
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('quick_nav_snap_test_');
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
    appdata.settings['comicFilterEnabled'] = false;
    appdata.settings['showFavoriteStatusOnTile'] = false;
    appdata.settings['showHistoryStatusOnTile'] = false;
    appdata.settings['tabletDualPaneEnabled'] = false;
    QuickNavController.instance.resetForTest();
  });

  group('Item-edge snapping scroll with real ComicList (Detailed List & Grid modes)', () {
    const testHeights = [600.0, 733.0, 900.0];

    for (final height in testHeights) {
      testWidgets('ComicList detailed mode at height $height: cut-item to top, 6 down contiguous, 6 up 1-to-1 reverse', (tester) async {
        tester.view.physicalSize = Size(1200, height);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        appdata.settings['comicDisplayMode'] = 'detailed';
        appdata.settings['comicListDisplayMode'] = 'continuous';

        final comics = _createMockComics('DetailComic', 0, 300);
        await tester.pumpWidget(
          _buildSnapTestApp(
            size: Size(1200, height),
            child: PaneScope(
              pane: QuickNavPane.single,
              child: ComicList(
                loadPage: (page) async => Res(comics),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();

        final downBtn = find.byKey(const ValueKey('quick-nav-down'));
        final upBtn = find.byKey(const ValueKey('quick-nav-up'));
        expect(downBtn, findsOneWidget);
        expect(upBtn, findsOneWidget);

        final scrollable = tester.state<ScrollableState>(
          find.descendant(of: find.byType(ComicList), matching: find.byType(Scrollable)).first,
        );
        final position = scrollable.position;

        final downOffsets = <double>[position.pixels];
        final seenItems = <String>{};

        void collectVisibleItems() {
          for (int i = 0; i < 300; i++) {
            final f = find.text('DetailComic $i');
            if (f.evaluate().isNotEmpty) {
              final rect = tester.getRect(f);
              if (rect.bottom > 0 && rect.top < height) {
                seenItems.add('DetailComic $i');
              }
            }
          }
        }

        collectVisibleItems();

        // 6 consecutive clicks DOWN
        for (int step = 0; step < 6; step++) {
          // Identify the item currently cut in half by the bottom of the viewport
          String? cutItemText;
          for (int i = 0; i < 300; i++) {
            final f = find.text('DetailComic $i');
            if (f.evaluate().isNotEmpty) {
              final card = find.ancestor(of: f, matching: find.byType(InkWell)).first;
              final top = tester.getTopLeft(card).dy;
              final bottom = tester.getBottomLeft(card).dy;
              if (top < height && bottom > height) {
                cutItemText = 'DetailComic $i';
                break;
              }
            }
          }

          final offsetBefore = position.pixels;
          await tester.tap(downBtn);
          await tester.pumpAndSettle();

          expect(position.pixels, greaterThan(offsetBefore),
              reason: 'Step $step: position should move forward');
          downOffsets.add(position.pixels);

          // If there was a cut item, after scrolling down it must appear at the top of the viewport
          if (cutItemText != null) {
            final cutFinder = find.text(cutItemText);
            expect(cutFinder, findsOneWidget,
                reason: 'Cut item $cutItemText should be visible at top after click down');
            final card = find.ancestor(of: cutFinder, matching: find.byType(InkWell)).first;
            final newTop = tester.getTopLeft(card).dy;
            expect(newTop.abs(), lessThanOrEqualTo(0.5),
                reason: 'Step $step: Cut item $cutItemText should align with viewport top (within 0.5px), actual: $newTop');
          }

          collectVisibleItems();
        }

        // Verify contiguity: all items between index 0 and the latest seen index have been seen
        final seenIndices = seenItems.map((e) => int.parse(e.split(' ').last)).toList()..sort();
        final maxIndex = seenIndices.last;
        for (int i = 0; i <= maxIndex; i++) {
          expect(seenIndices.contains(i), isTrue,
              reason: 'Item DetailComic $i was skipped during 6 down scrolls!');
        }

        // 6 consecutive clicks UP: new rule aligns top-cut item's bottom to viewport bottom
        for (int step = 0; step < 6; step++) {
          if (position.pixels <= 0) break;
          String? topCutItemText;
          for (int i = 0; i < 300; i++) {
            final f = find.text('DetailComic $i');
            if (f.evaluate().isNotEmpty) {
              final card = find.ancestor(of: f, matching: find.byType(InkWell)).first;
              final bottom = tester.getBottomLeft(card).dy;
              if (bottom >= -0.5 && bottom < height - 0.5) {
                topCutItemText = 'DetailComic $i';
                break;
              }
            }
          }

          final offsetBefore = position.pixels;
          await tester.tap(upBtn);
          await tester.pumpAndSettle();

          expect(position.pixels, lessThan(offsetBefore),
              reason: 'Step $step UP: position should move backward');

          if (topCutItemText != null && position.pixels > 0) {
            final cutFinder = find.text(topCutItemText);
            if (cutFinder.evaluate().isNotEmpty) {
              final card = find.ancestor(of: cutFinder, matching: find.byType(InkWell)).first;
              final bottom = tester.getBottomLeft(card).dy;
              expect((bottom - height).abs(), lessThanOrEqualTo(0.5),
                  reason: 'Step $step UP: $topCutItemText bottom should align with viewport bottom ($height), actual: $bottom');
            }
          }
        }

        while (position.pixels > 0) {
          await tester.tap(upBtn);
          await tester.pumpAndSettle();
        }
        expect(position.pixels, equals(0.0), reason: 'Should return to exactly 0.0');
      });

      testWidgets('ComicList grid mode at height $height: cut row to top, 6 down contiguous, 6 up 1-to-1 reverse', (tester) async {
        tester.view.physicalSize = Size(1200, height);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        appdata.settings['comicDisplayMode'] = 'brief';
        appdata.settings['comicListDisplayMode'] = 'continuous';

        final comics = _createMockComics('GridComic', 0, 300);
        await tester.pumpWidget(
          _buildSnapTestApp(
            size: Size(1200, height),
            child: PaneScope(
              pane: QuickNavPane.single,
              child: ComicList(
                loadPage: (page) async => Res(comics),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();

        final downBtn = find.byKey(const ValueKey('quick-nav-down'));
        final upBtn = find.byKey(const ValueKey('quick-nav-up'));

        final scrollable = tester.state<ScrollableState>(
          find.descendant(of: find.byType(ComicList), matching: find.byType(Scrollable)).first,
        );
        final position = scrollable.position;

        final downOffsets = <double>[position.pixels];
        final seenItems = <String>{};

        void collectVisibleItems() {
          for (int i = 0; i < 300; i++) {
            final f = find.text('GridComic $i');
            if (f.evaluate().isNotEmpty) {
              final rect = tester.getRect(f);
              if (rect.bottom > 0 && rect.top < height) {
                seenItems.add('GridComic $i');
              }
            }
          }
        }

        collectVisibleItems();

        // 6 consecutive clicks DOWN
        for (int step = 0; step < 6; step++) {
          String? cutItemText;
          for (int i = 0; i < 300; i++) {
            final f = find.text('GridComic $i');
            if (f.evaluate().isNotEmpty) {
              final card = find.ancestor(of: f, matching: find.byType(InkWell)).first;
              final top = tester.getTopLeft(card).dy;
              final bottom = tester.getBottomLeft(card).dy;
              if (top < height && bottom > height) {
                cutItemText = 'GridComic $i';
                break;
              }
            }
          }

          final offsetBefore = position.pixels;
          await tester.tap(downBtn);
          await tester.pumpAndSettle();

          expect(position.pixels, greaterThan(offsetBefore));
          downOffsets.add(position.pixels);

          if (cutItemText != null) {
            final cutFinder = find.text(cutItemText);
            expect(cutFinder, findsOneWidget);
            final card = find.ancestor(of: cutFinder, matching: find.byType(InkWell)).first;
            final newTop = tester.getTopLeft(card).dy;
            expect(newTop.abs(), lessThanOrEqualTo(0.5),
                reason: 'Grid row item $cutItemText top should align with viewport top (within 0.5px), actual: $newTop');
          }

          collectVisibleItems();
        }

        // Verify contiguity
        final seenIndices = seenItems.map((e) => int.parse(e.split(' ').last)).toList()..sort();
        final maxIndex = seenIndices.last;
        for (int i = 0; i <= maxIndex; i++) {
          expect(seenIndices.contains(i), isTrue,
              reason: 'Item GridComic $i was skipped during 6 down scrolls!');
        }

        // 6 consecutive clicks UP: new rule aligns top-cut row's bottom to viewport bottom
        for (int step = 0; step < 6; step++) {
          if (position.pixels <= 0) break;
          String? topCutItemText;
          for (int i = 0; i < 300; i++) {
            final f = find.text('GridComic $i');
            if (f.evaluate().isNotEmpty) {
              final card = find.ancestor(of: f, matching: find.byType(InkWell)).first;
              final bottom = tester.getBottomLeft(card).dy;
              if (bottom >= -0.5 && bottom < height - 0.5) {
                topCutItemText = 'GridComic $i';
                break;
              }
            }
          }

          final offsetBefore = position.pixels;
          await tester.tap(upBtn);
          await tester.pumpAndSettle();

          expect(position.pixels, lessThan(offsetBefore),
              reason: 'Grid step $step UP: position should move backward');

          if (topCutItemText != null && position.pixels > 0) {
            final cutFinder = find.text(topCutItemText);
            if (cutFinder.evaluate().isNotEmpty) {
              final card = find.ancestor(of: cutFinder, matching: find.byType(InkWell)).first;
              final bottom = tester.getBottomLeft(card).dy;
              expect((bottom - height).abs(), lessThanOrEqualTo(0.5),
                  reason: 'Grid step $step UP: $topCutItemText bottom should align with viewport bottom ($height), actual: $bottom');
            }
          }
        }

        while (position.pixels > 0) {
          await tester.tap(upBtn);
          await tester.pumpAndSettle();
        }
        expect(position.pixels, equals(0.0));
      });
    }

    testWidgets('Scroll to list end: clamps at maxScrollExtent and repeated down click stays clamped', (tester) async {
      tester.view.physicalSize = const Size(1200, 733);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['comicDisplayMode'] = 'detailed';
      appdata.settings['comicListDisplayMode'] = 'continuous';

      final comics = _createMockComics('EndComic', 0, 15);
      await tester.pumpWidget(
        _buildSnapTestApp(
          size: const Size(1200, 733),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                if (page > 1) return Res([]);
                return Res(comics);
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: find.byType(ComicList), matching: find.byType(Scrollable)).first,
      );
      final position = scrollable.position;

      // Scroll multiple times until end
      for (int i = 0; i < 5; i++) {
        await tester.tap(downBtn);
        await tester.pumpAndSettle();
      }

      final maxExtent = position.maxScrollExtent;
      expect(position.pixels, equals(maxExtent));

      // Repeated click down stays clamped at maxScrollExtent without error
      await tester.tap(downBtn);
      await tester.pumpAndSettle();
      expect(position.pixels, equals(maxExtent));
    });

    testWidgets('Non-uniform item heights list: down snaps cut item to top, up scrolls reversibly', (tester) async {
      tester.view.physicalSize = const Size(1200, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Pre-calculated deterministic pseudo-random heights between 80px and 220px
      final heights = List.generate(80, (i) => 80.0 + ((i * 37 + 13) % 141));

      final controller = ScrollController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _buildSnapTestApp(
          size: const Size(1200, 700),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: SmoothScrollProvider(
              controller: controller,
              builder: (context, ctrl, physics) {
                return ListView.builder(
                  controller: ctrl,
                  physics: physics,
                  itemCount: heights.length,
                  itemBuilder: (ctx, i) {
                    return SizedBox(
                      height: heights[i],
                      child: Text('VariableItem $i'),
                    );
                  },
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      final upBtn = find.byKey(const ValueKey('quick-nav-up'));

      for (int step = 0; step < 4; step++) {
        String? cutItemText;
        for (int i = 0; i < heights.length; i++) {
          final f = find.text('VariableItem $i');
          if (f.evaluate().isNotEmpty) {
            final top = tester.getTopLeft(f).dy;
            final bottom = tester.getBottomLeft(f).dy;
            if (top < 700 && bottom > 700) {
              cutItemText = 'VariableItem $i';
              break;
            }
          }
        }

        await tester.tap(downBtn);
        await tester.pumpAndSettle();

        if (cutItemText != null) {
          final cutFinder = find.text(cutItemText);
          expect(cutFinder, findsOneWidget);
          final newTop = tester.getTopLeft(cutFinder).dy;
          expect(newTop.abs(), lessThanOrEqualTo(0.5),
              reason: 'Variable item $cutItemText top should align with viewport top (within 0.5px)');
        }
      }

      // Scroll UP until back to top
      for (int step = 0; step < 6; step++) {
        if (controller.position.pixels <= 0) break;
        await tester.tap(upBtn);
        await tester.pumpAndSettle();
      }

      expect(controller.position.pixels, equals(0.0));
    });

    testWidgets('Events table minimal mock: snaps to event row edges and reverses cleanly', (tester) async {
      tester.view.physicalSize = const Size(1200, 650);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = ScrollController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _buildSnapTestApp(
          size: const Size(1200, 650),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: SmoothScrollProvider(
              controller: controller,
              builder: (context, ctrl, physics) {
                return ListView.separated(
                  controller: ctrl,
                  physics: physics,
                  itemCount: 60,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (ctx, i) {
                    return Container(
                      key: ValueKey('event-row-$i'),
                      height: 72.0,
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text('EventRecord #$i'),
                    );
                  },
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      final upBtn = find.byKey(const ValueKey('quick-nav-up'));

      final downOffsets = <double>[controller.position.pixels];

      // 4 clicks down
      for (int step = 0; step < 4; step++) {
        int? cutItemIndex;
        for (int i = 0; i < 60; i++) {
          final f = find.byKey(ValueKey('event-row-$i'));
          if (f.evaluate().isNotEmpty) {
            final top = tester.getTopLeft(f).dy;
            final bottom = tester.getBottomLeft(f).dy;
            if (top < 650 && bottom > 650) {
              cutItemIndex = i;
              break;
            }
          }
        }

        await tester.tap(downBtn);
        await tester.pumpAndSettle();
        downOffsets.add(controller.position.pixels);

        if (cutItemIndex != null) {
          final cutFinder = find.byKey(ValueKey('event-row-$cutItemIndex'));
          expect(cutFinder, findsOneWidget);
          final newTop = tester.getTopLeft(cutFinder).dy;
          expect(newTop.abs(), lessThanOrEqualTo(0.5),
              reason: 'Event record #$cutItemIndex top should align with viewport top (within 0.5px)');
        }
      }

      // 4 clicks up: new rule aligns top-cut item bottom to viewport bottom
      for (int step = 0; step < 4; step++) {
        if (controller.position.pixels <= 0) break;
        int? topCutItemIndex;
        for (int i = 0; i < 60; i++) {
          final f = find.byKey(ValueKey('event-row-$i'));
          if (f.evaluate().isNotEmpty) {
            final bottom = tester.getBottomLeft(f).dy;
            if (bottom >= -0.5 && bottom < 650 - 0.5) {
              topCutItemIndex = i;
              break;
            }
          }
        }

        final offsetBefore = controller.position.pixels;
        await tester.tap(upBtn);
        await tester.pumpAndSettle();

        expect(controller.position.pixels, lessThan(offsetBefore));

        if (topCutItemIndex != null && controller.position.pixels > 0) {
          final cutFinder = find.byKey(ValueKey('event-row-$topCutItemIndex'));
          if (cutFinder.evaluate().isNotEmpty) {
            final bottom = tester.getBottomLeft(cutFinder).dy;
            expect((bottom - 650).abs(), lessThanOrEqualTo(0.5),
                reason: 'Event record #$topCutItemIndex bottom should align with viewport bottom (650), actual: $bottom');
          }
        }
      }

      while (controller.position.pixels > 0) {
        await tester.tap(upBtn);
        await tester.pumpAndSettle();
      }
      expect(controller.position.pixels, equals(0.0));
    });
  });

  group('Pinned header snapping scroll (SliverAppBar / SliverPersistentHeader)', () {
    const testHeights = [600.0, 733.0, 900.0];
    const pinnedHeight = 52.0; // _kAppBarHeight when topPadding is 0

    for (final height in testHeights) {
      testWidgets('Pinned header detailed list at height $height: cut-item to pinned bottom, 6 down, 6 up', (tester) async {
        tester.view.physicalSize = Size(1200, height);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        appdata.settings['comicDisplayMode'] = 'detailed';
        appdata.settings['comicListDisplayMode'] = 'continuous';

        final comics = _createMockComics('PinnedDetail', 0, 300);
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);

        await tester.pumpWidget(
          _buildSnapTestApp(
            size: Size(1200, height),
            child: PaneScope(
              pane: QuickNavPane.single,
              child: SmoothCustomScrollView(
                controller: scrollController,
                slivers: [
                  const SliverAppbar(
                    title: Text('Pinned Header'),
                  ),
                  SliverGridComics(
                    comics: comics,
                    filterScope: FilterScope.local,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();

        final downBtn = find.byKey(const ValueKey('quick-nav-down'));
        final upBtn = find.byKey(const ValueKey('quick-nav-up'));
        expect(downBtn, findsOneWidget);
        expect(upBtn, findsOneWidget);

        final position = scrollController.position;
        expect(position.pixels, equals(0.0), reason: 'Must start at scrollOffset = 0.0');

        final seenItems = <String>{};
        void collectVisibleItems() {
          for (int i = 0; i < 300; i++) {
            final f = find.text('PinnedDetail $i');
            if (f.evaluate().isNotEmpty) {
              final rect = tester.getRect(f);
              if (rect.bottom > pinnedHeight && rect.top < height) {
                seenItems.add('PinnedDetail $i');
              }
            }
          }
        }
        collectVisibleItems();

        // 6 consecutive clicks DOWN
        for (int step = 0; step < 6; step++) {
          String? cutItemText;
          for (int i = 0; i < 300; i++) {
            final f = find.text('PinnedDetail $i');
            if (f.evaluate().isNotEmpty) {
              final card = find.ancestor(of: f, matching: find.byType(InkWell)).first;
              final top = tester.getTopLeft(card).dy;
              final bottom = tester.getBottomLeft(card).dy;
              if (top < height && bottom > height) {
                cutItemText = 'PinnedDetail $i';
                break;
              }
            }
          }

          final offsetBefore = position.pixels;
          await tester.tap(downBtn);
          await tester.pumpAndSettle();

          expect(position.pixels, greaterThan(offsetBefore),
              reason: 'Step $step DOWN: offset should move forward');

          if (cutItemText != null) {
            final cutFinder = find.text(cutItemText);
            expect(cutFinder, findsOneWidget);
            final card = find.ancestor(of: cutFinder, matching: find.byType(InkWell)).first;
            final newTop = tester.getTopLeft(card).dy;
            expect((newTop - pinnedHeight).abs(), lessThanOrEqualTo(0.5),
                reason: 'Step $step DOWN: $cutItemText top should align with pinned bar bottom ($pinnedHeight), actual: $newTop');
            expect(tester.getBottomLeft(card).dy, greaterThan(pinnedHeight),
                reason: 'Step $step DOWN: $cutItemText should be fully visible below pinned header');
          }

          collectVisibleItems();
        }

        // Verify contiguity
        final seenIndices = seenItems.map((e) => int.parse(e.split(' ').last)).toList()..sort();
        final maxIndex = seenIndices.last;
        for (int i = 0; i <= maxIndex; i++) {
          expect(seenIndices.contains(i), isTrue,
              reason: 'Item PinnedDetail $i was skipped during 6 down scrolls!');
        }

        // 6 consecutive clicks UP
        for (int step = 0; step < 6; step++) {
          if (position.pixels <= 0) break;
          String? topCutItemText;
          for (int i = 0; i < 300; i++) {
            final f = find.text('PinnedDetail $i');
            if (f.evaluate().isNotEmpty) {
              final card = find.ancestor(of: f, matching: find.byType(InkWell)).first;
              final bottom = tester.getBottomLeft(card).dy;
              if (bottom >= pinnedHeight - 0.5 && bottom < height - 0.5) {
                topCutItemText = 'PinnedDetail $i';
                break;
              }
            }
          }

          final offsetBefore = position.pixels;
          await tester.tap(upBtn);
          await tester.pumpAndSettle();

          expect(position.pixels, lessThan(offsetBefore),
              reason: 'Step $step UP: offset should move backward');

          if (topCutItemText != null && position.pixels > 0) {
            final cutFinder = find.text(topCutItemText);
            if (cutFinder.evaluate().isNotEmpty) {
              final card = find.ancestor(of: cutFinder, matching: find.byType(InkWell)).first;
              final bottom = tester.getBottomLeft(card).dy;
              expect((bottom - height).abs(), lessThanOrEqualTo(0.5),
                  reason: 'Step $step UP: $topCutItemText bottom should align with viewport bottom ($height), actual: $bottom');
            }
          }
        }

        while (position.pixels > 0) {
          await tester.tap(upBtn);
          await tester.pumpAndSettle();
        }
        expect(position.pixels, equals(0.0), reason: 'Should return to exactly 0.0');
      });

      testWidgets('Pinned header grid mode at height $height: cut-row to pinned bottom, 6 down, 6 up', (tester) async {
        tester.view.physicalSize = Size(1200, height);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        appdata.settings['comicDisplayMode'] = 'brief';
        appdata.settings['comicListDisplayMode'] = 'continuous';

        final comics = _createMockComics('PinnedGrid', 0, 300);
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);

        await tester.pumpWidget(
          _buildSnapTestApp(
            size: Size(1200, height),
            child: PaneScope(
              pane: QuickNavPane.single,
              child: SmoothCustomScrollView(
                controller: scrollController,
                slivers: [
                  const SliverAppbar(
                    title: Text('Pinned Grid Header'),
                  ),
                  SliverGridComics(
                    comics: comics,
                    filterScope: FilterScope.local,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();

        final downBtn = find.byKey(const ValueKey('quick-nav-down'));
        final upBtn = find.byKey(const ValueKey('quick-nav-up'));

        final position = scrollController.position;
        expect(position.pixels, equals(0.0));

        final seenItems = <String>{};
        void collectVisibleItems() {
          for (int i = 0; i < 300; i++) {
            final f = find.text('PinnedGrid $i');
            if (f.evaluate().isNotEmpty) {
              final rect = tester.getRect(f);
              if (rect.bottom > pinnedHeight && rect.top < height) {
                seenItems.add('PinnedGrid $i');
              }
            }
          }
        }
        collectVisibleItems();

        // 6 consecutive clicks DOWN
        for (int step = 0; step < 6; step++) {
          String? cutItemText;
          for (int i = 0; i < 300; i++) {
            final f = find.text('PinnedGrid $i');
            if (f.evaluate().isNotEmpty) {
              final card = find.ancestor(of: f, matching: find.byType(InkWell)).first;
              final top = tester.getTopLeft(card).dy;
              final bottom = tester.getBottomLeft(card).dy;
              if (top < height && bottom > height) {
                cutItemText = 'PinnedGrid $i';
                break;
              }
            }
          }

          final offsetBefore = position.pixels;
          await tester.tap(downBtn);
          await tester.pumpAndSettle();

          expect(position.pixels, greaterThan(offsetBefore));

          if (cutItemText != null) {
            final cutFinder = find.text(cutItemText);
            expect(cutFinder, findsOneWidget);
            final card = find.ancestor(of: cutFinder, matching: find.byType(InkWell)).first;
            final newTop = tester.getTopLeft(card).dy;
            expect((newTop - pinnedHeight).abs(), lessThanOrEqualTo(0.5),
                reason: 'Grid row $cutItemText top should align with pinned bar bottom ($pinnedHeight), actual: $newTop');
          }

          collectVisibleItems();
        }

        // Verify contiguity
        final seenIndices = seenItems.map((e) => int.parse(e.split(' ').last)).toList()..sort();
        final maxIndex = seenIndices.last;
        for (int i = 0; i <= maxIndex; i++) {
          expect(seenIndices.contains(i), isTrue,
              reason: 'Item PinnedGrid $i was skipped during 6 down scrolls!');
        }

        // 6 consecutive clicks UP
        for (int step = 0; step < 6; step++) {
          if (position.pixels <= 0) break;
          String? topCutItemText;
          for (int i = 0; i < 300; i++) {
            final f = find.text('PinnedGrid $i');
            if (f.evaluate().isNotEmpty) {
              final card = find.ancestor(of: f, matching: find.byType(InkWell)).first;
              final bottom = tester.getBottomLeft(card).dy;
              if (bottom >= pinnedHeight - 0.5 && bottom < height - 0.5) {
                topCutItemText = 'PinnedGrid $i';
                break;
              }
            }
          }

          final offsetBefore = position.pixels;
          await tester.tap(upBtn);
          await tester.pumpAndSettle();

          expect(position.pixels, lessThan(offsetBefore));

          if (topCutItemText != null && position.pixels > 0) {
            final cutFinder = find.text(topCutItemText);
            if (cutFinder.evaluate().isNotEmpty) {
              final card = find.ancestor(of: cutFinder, matching: find.byType(InkWell)).first;
              final bottom = tester.getBottomLeft(card).dy;
              expect((bottom - height).abs(), lessThanOrEqualTo(0.5),
                  reason: 'Grid row $topCutItemText bottom should align with viewport bottom ($height), actual: $bottom');
            }
          }
        }

        while (position.pixels > 0) {
          await tester.tap(upBtn);
          await tester.pumpAndSettle();
        }
        expect(position.pixels, equals(0.0));
      });
    }

    testWidgets('Search result page minimal mock: SliverSearchBar pinned header snaps cleanly', (tester) async {
      tester.view.physicalSize = const Size(1200, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['comicDisplayMode'] = 'detailed';
      appdata.settings['comicListDisplayMode'] = 'continuous';

      final comics = _createMockComics('SearchComic', 0, 100);
      final searchBarController = SearchBarController(currentText: 'test');

      await tester.pumpWidget(
        _buildSnapTestApp(
          size: const Size(1200, 700),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              leadingSliver: SliverSearchBar(
                controller: searchBarController,
              ),
              loadPage: (page) async => Res(comics),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      final upBtn = find.byKey(const ValueKey('quick-nav-up'));

      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: find.byType(ComicList), matching: find.byType(Scrollable)).first,
      );
      final position = scrollable.position;
      expect(position.pixels, equals(0.0));

      // 1. Initial click DOWN from 0.0
      String? cutItemText;
      for (int i = 0; i < 100; i++) {
        final f = find.text('SearchComic $i');
        if (f.evaluate().isNotEmpty) {
          final card = find.ancestor(of: f, matching: find.byType(InkWell)).first;
          final top = tester.getTopLeft(card).dy;
          final bottom = tester.getBottomLeft(card).dy;
          if (top < 700 && bottom > 700) {
            cutItemText = 'SearchComic $i';
            break;
          }
        }
      }

      await tester.tap(downBtn);
      await tester.pumpAndSettle();

      expect(position.pixels, greaterThan(0.0));
      if (cutItemText != null) {
        final cutFinder = find.text(cutItemText);
        expect(cutFinder, findsOneWidget);
        final card = find.ancestor(of: cutFinder, matching: find.byType(InkWell)).first;
        final newTop = tester.getTopLeft(card).dy;
        expect((newTop - pinnedHeight).abs(), lessThanOrEqualTo(0.5),
            reason: 'Search mock: $cutItemText top should align with SliverSearchBar bottom ($pinnedHeight), actual: $newTop');
      }

      // 2. Click DOWN 3 more times
      for (int step = 0; step < 3; step++) {
        await tester.tap(downBtn);
        await tester.pumpAndSettle();
      }

      // 3. Click UP back to 0.0
      while (position.pixels > 0) {
        await tester.tap(upBtn);
        await tester.pumpAndSettle();
      }
      expect(position.pixels, equals(0.0));
    });

    testWidgets('Local favorites page minimal mock: SliverAppbar pinned header snaps cleanly', (tester) async {
      tester.view.physicalSize = const Size(1200, 733);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['comicDisplayMode'] = 'brief';
      appdata.settings['comicListDisplayMode'] = 'continuous';

      final comics = _createMockComics('FavComic', 0, 100);
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);

      await tester.pumpWidget(
        _buildSnapTestApp(
          size: const Size(1200, 733),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: SmoothCustomScrollView(
              controller: scrollController,
              slivers: [
                const SliverAppbar(
                  title: Text('Favorites Mock'),
                ),
                SliverGridComics(
                  comics: comics,
                  filterScope: FilterScope.local,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      final upBtn = find.byKey(const ValueKey('quick-nav-up'));

      final position = scrollController.position;
      expect(position.pixels, equals(0.0));

      // 1. Initial click DOWN from 0.0
      String? cutItemText;
      for (int i = 0; i < 100; i++) {
        final f = find.text('FavComic $i');
        if (f.evaluate().isNotEmpty) {
          final card = find.ancestor(of: f, matching: find.byType(InkWell)).first;
          final top = tester.getTopLeft(card).dy;
          final bottom = tester.getBottomLeft(card).dy;
          if (top < 733 && bottom > 733) {
            cutItemText = 'FavComic $i';
            break;
          }
        }
      }

      await tester.tap(downBtn);
      await tester.pumpAndSettle();

      expect(position.pixels, greaterThan(0.0));
      if (cutItemText != null) {
        final cutFinder = find.text(cutItemText);
        expect(cutFinder, findsOneWidget);
        final card = find.ancestor(of: cutFinder, matching: find.byType(InkWell)).first;
        final newTop = tester.getTopLeft(card).dy;
        expect((newTop - pinnedHeight).abs(), lessThanOrEqualTo(0.5),
            reason: 'Fav mock: $cutItemText top should align with SliverAppbar bottom ($pinnedHeight), actual: $newTop');
      }

      // 2. Click DOWN 3 more times
      for (int step = 0; step < 3; step++) {
        await tester.tap(downBtn);
        await tester.pumpAndSettle();
      }

      // 3. Click UP back to 0.0
      while (position.pixels > 0) {
        await tester.tap(upBtn);
        await tester.pumpAndSettle();
      }
      expect(position.pixels, equals(0.0));
    });

    testWidgets('Pinned header end clamping: clamps at maxScrollExtent and minScrollExtent without crash', (tester) async {
      tester.view.physicalSize = const Size(1200, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['comicDisplayMode'] = 'detailed';
      appdata.settings['comicListDisplayMode'] = 'continuous';

      final comics = _createMockComics('ClampedComic', 0, 12);
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);

      await tester.pumpWidget(
        _buildSnapTestApp(
          size: const Size(1200, 700),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: SmoothCustomScrollView(
              controller: scrollController,
              slivers: [
                const SliverAppbar(
                  title: Text('Clamped Header'),
                ),
                SliverGridComics(
                  comics: comics,
                  filterScope: FilterScope.local,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      final upBtn = find.byKey(const ValueKey('quick-nav-up'));
      final position = scrollController.position;

      // Scroll DOWN to end
      for (int i = 0; i < 5; i++) {
        await tester.tap(downBtn);
        await tester.pumpAndSettle();
      }

      final maxExtent = position.maxScrollExtent;
      expect(position.pixels, equals(maxExtent));

      // Repeated DOWN clicks stay clamped at maxScrollExtent without crashing
      await tester.tap(downBtn);
      await tester.pumpAndSettle();
      expect(position.pixels, equals(maxExtent));

      // Scroll UP back to top
      for (int i = 0; i < 6; i++) {
        await tester.tap(upBtn);
        await tester.pumpAndSettle();
      }
      expect(position.pixels, equals(0.0));

      // Repeated UP clicks stay clamped at 0.0 without crashing
      await tester.tap(upBtn);
      await tester.pumpAndSettle();
      expect(position.pixels, equals(0.0));
    });
  });
}
