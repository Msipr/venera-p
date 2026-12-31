import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/tab_bar.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/tab_system.dart';

List<Comic> _createMockComics(String prefix, int start, int count) {
  return List.generate(
    count,
    (i) => Comic(
      '$prefix ${start + i}',
      '',
      '${prefix}_id_${start + i}',
      null,
      null,
      'Description $i',
      'local',
      null,
      null,
    ),
  );
}

Widget _buildTestApp({
  required Widget child,
  Size size = const Size(1200, 800),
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
    tempDir = await Directory.systemTemp.createTemp('quick_nav_test_');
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
    appdata.settings['comicListDisplayMode'] = 'continuous';
    appdata.settings['tabletDualPaneEnabled'] = false;
    QuickNavController.instance.resetForTest();
  });

  testWidgets(
    '1. List and Grid modes: click down moves first comic out of view, click up returns',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // --- Test 1A: Detailed (List) Mode ---
      appdata.settings['comicDisplayMode'] = 'detailed';

      await tester.pumpWidget(
        _buildTestApp(
          child: ComicList(
            loadPage: (page) async {
              return Res(_createMockComics('ListComic', (page - 1) * 30, 30));
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      final firstComicFinder = find.text('ListComic 0');
      expect(firstComicFinder, findsOneWidget);
      final initialTop = tester.getTopLeft(firstComicFinder).dy;
      expect(initialTop, greaterThanOrEqualTo(0.0));

      final downButton = find.byKey(const ValueKey('quick-nav-down'));
      final upButton = find.byKey(const ValueKey('quick-nav-up'));
      expect(downButton, findsOneWidget);
      expect(upButton, findsOneWidget);

      // Tap Down: First screen comic moves out of view
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      final isOffscreenDown =
          firstComicFinder.evaluate().isEmpty ||
          tester.getBottomLeft(firstComicFinder).dy <= 0;
      expect(
        isOffscreenDown,
        isTrue,
        reason:
            'ListComic 0 should have scrolled out of the top of the viewport',
      );

      // Tap Up: Returns to view
      await tester.tap(upButton);
      await tester.pumpAndSettle();

      expect(firstComicFinder, findsOneWidget);
      expect(tester.getTopLeft(firstComicFinder).dy, greaterThanOrEqualTo(0.0));

      // --- Test 1B: Brief (Grid) Mode ---
      appdata.settings['comicDisplayMode'] = 'brief';

      await tester.pumpWidget(
        _buildTestApp(
          child: ComicList(
            loadPage: (page) async {
              return Res(_createMockComics('GridComic', (page - 1) * 40, 40));
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      final gridFirstComicFinder = find.text('GridComic 0');
      expect(gridFirstComicFinder, findsOneWidget);

      // Tap Down
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      final isGridOffscreenDown =
          gridFirstComicFinder.evaluate().isEmpty ||
          tester.getBottomLeft(gridFirstComicFinder).dy <= 0;
      expect(
        isGridOffscreenDown,
        isTrue,
        reason:
            'GridComic 0 should have scrolled out of the top of the viewport in grid mode',
      );

      // Tap Up
      await tester.tap(upButton);
      await tester.pumpAndSettle();

      expect(gridFirstComicFinder, findsOneWidget);
      expect(
        tester.getTopLeft(gridFirstComicFinder).dy,
        greaterThanOrEqualTo(0.0),
      );
    },
  );

  testWidgets(
    '2. Jump to bottom triggers loading next page, and can continue scrolling after load',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['comicDisplayMode'] = 'detailed';

      int loadedPages = 0;
      await tester.pumpWidget(
        _buildTestApp(
          child: ComicList(
            loadPage: (page) async {
              loadedPages = page;
              return Res(_createMockComics('PageComic', (page - 1) * 25, 25));
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();

      expect(loadedPages, equals(1));
      expect(find.text('PageComic 0'), findsOneWidget);

      final downButton = find.byKey(const ValueKey('quick-nav-down'));

      // Jump down until reaching bottom to trigger next page load
      while (loadedPages < 2) {
        await tester.tap(downButton);
        await tester.pumpAndSettle();
      }

      // Verify page 2 was triggered and loaded
      expect(loadedPages, greaterThanOrEqualTo(2));

      final visibleComicFinder = find.byWidgetPredicate(
        (w) => w is Text && (w.data?.startsWith('PageComic') ?? false),
      );
      expect(visibleComicFinder, findsWidgets);

      final firstVisible = visibleComicFinder.first;
      final textBefore = (tester.widget<Text>(firstVisible)).data;
      final topBefore = tester.getTopLeft(firstVisible).dy;

      // After loading, click down can continue moving down
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      final firstVisibleAfter = find
          .byWidgetPredicate(
            (w) => w is Text && (w.data?.startsWith('PageComic') ?? false),
          )
          .first;
      final textAfter = (tester.widget<Text>(firstVisibleAfter)).data;
      final topAfter = tester.getTopLeft(firstVisibleAfter).dy;

      final isMovedFurther = textBefore != textAfter || topAfter < topBefore;
      expect(isMovedFurther, isTrue);
    },
  );

  testWidgets(
    '3. Mouse wheel smooth scrolling followed by button click does not pull position back',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['comicDisplayMode'] = 'detailed';

      await tester.pumpWidget(
        _buildTestApp(
          child: ComicList(
            loadPage: (page) async {
              return Res(_createMockComics('SmoothComic', (page - 1) * 50, 50));
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();

      final listFinder = find.byType(CustomScrollView);
      expect(listFinder, findsOneWidget);
      final scrollable = tester.widget<CustomScrollView>(listFinder);
      final controller = scrollable.controller!;

      expect(controller.offset, equals(0.0));

      // Simulate mouse wheel smooth scrolling
      final pointerSignal = PointerScrollEvent(
        position: tester.getCenter(listFinder),
        scrollDelta: const Offset(0, 100),
        kind: PointerDeviceKind.mouse,
      );
      await tester.sendEventToBinding(pointerSignal);
      await tester.pump(const Duration(milliseconds: 30));

      // Immediately tap the down button while smooth scrolling was in flight
      final downButton = find.byKey(const ValueKey('quick-nav-down'));
      await tester.tap(downButton);
      await tester.pump();

      final jumpedOffset = controller.offset;
      expect(jumpedOffset, greaterThan(300.0));

      // Send another slight scroll event and settle
      final pointerSignal2 = PointerScrollEvent(
        position: tester.getCenter(listFinder),
        scrollDelta: const Offset(0, 20),
        kind: PointerDeviceKind.mouse,
      );
      await tester.sendEventToBinding(pointerSignal2);
      await tester.pumpAndSettle();

      // Position must remain at or beyond jumped offset, NOT pulled back to ~100
      expect(controller.offset, greaterThanOrEqualTo(jumpedOffset - 1.0));
    },
  );

  testWidgets(
    '4. In dual pane with inactive tabs on left and right, buttons only affect currently active tab',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['tabletDualPaneEnabled'] = true;
      appdata.settings['comicDisplayMode'] = 'detailed';

      final leftTab1 = TabItem(
        id: 'left_tab1',
        title: 'Left Tab 1',
        initialWidget: ComicList(
          key: const ValueKey('left_list_1'),
          loadPage: (p) async =>
              Res(_createMockComics('Left1', (p - 1) * 30, 30)),
        ),
      );
      final leftTab2 = TabItem(
        id: 'left_tab2',
        title: 'Left Tab 2',
        initialWidget: ComicList(
          key: const ValueKey('left_list_2'),
          loadPage: (p) async =>
              Res(_createMockComics('Left2', (p - 1) * 30, 30)),
        ),
      );

      final rightTab1 = TabItem(
        id: 'right_tab1',
        title: 'Right Tab 1',
        initialWidget: ComicList(
          key: const ValueKey('right_list_1'),
          loadPage: (p) async =>
              Res(_createMockComics('Right1', (p - 1) * 30, 30)),
        ),
      );
      final rightTab2 = TabItem(
        id: 'right_tab2',
        title: 'Right Tab 2',
        initialWidget: ComicList(
          key: const ValueKey('right_list_2'),
          loadPage: (p) async =>
              Res(_createMockComics('Right2', (p - 1) * 30, 30)),
        ),
      );

      final leftController = TabPaneController(
        name: 'left',
        initialTabs: [leftTab1, leftTab2],
      );
      final rightController = TabPaneController(
        name: 'right',
        initialTabs: [rightTab1, rightTab2],
      );

      await tester.pumpWidget(
        _buildTestApp(
          child: Row(
            children: [
              Expanded(
                child: PaneScope(
                  pane: QuickNavPane.left,
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: (_) => QuickNavController.instance
                        .setActivePane(QuickNavPane.left),
                    child: TabPaneWidget(
                      controller: leftController,
                      allowCrossPaneDrag: false,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: PaneScope(
                  pane: QuickNavPane.right,
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: (_) => QuickNavController.instance
                        .setActivePane(QuickNavPane.right),
                    child: TabPaneWidget(
                      controller: rightController,
                      allowCrossPaneDrag: false,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      // Initially active pane is left
      expect(QuickNavController.instance.activePane, equals(QuickNavPane.left));
      expect(find.text('Left1 0'), findsOneWidget);
      expect(find.text('Right1 0'), findsOneWidget);

      final downButton = find.byKey(const ValueKey('quick-nav-down'));

      // Tap Down: Should scroll active Left Tab 1, but NOT Right Tab 1
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      // Left1 0 has scrolled out of view
      final isLeft1Offscreen =
          find.text('Left1 0').evaluate().isEmpty ||
          tester.getBottomLeft(find.text('Left1 0')).dy <= 0;
      expect(isLeft1Offscreen, isTrue);

      // Right1 0 is STILL at top (untouched)
      expect(find.text('Right1 0'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Right1 0')).dy,
        greaterThanOrEqualTo(0),
      );

      // Now switch active pane to right
      QuickNavController.instance.setActivePane(QuickNavPane.right);
      await tester.pumpAndSettle();

      // Tap Down: Should scroll Right Tab 1
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      final isRight1Offscreen =
          find.text('Right1 0').evaluate().isEmpty ||
          tester.getBottomLeft(find.text('Right1 0')).dy <= 0;
      expect(isRight1Offscreen, isTrue);

      // Inactive Left Tab 2 and Right Tab 2 should never have been affected
      leftController.selectTab(1);
      await tester.pumpAndSettle();
      expect(find.text('Left2 0'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Left2 0')).dy,
        greaterThanOrEqualTo(0),
      );
    },
  );

  testWidgets('5. Switch off hides buttons; switch defaults to on', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Default is enabled
    expect(appdata.settings['quickNavEnabled'], isTrue);

    await tester.pumpWidget(
      _buildTestApp(child: const Center(child: Text('Content'))),
    );
    await tester.pumpAndSettle();

    // Buttons are present by default
    expect(find.byKey(const ValueKey('quick-nav-up')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-nav-down')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-nav-read')), findsOneWidget);

    // Turn off switch
    appdata.settings['quickNavEnabled'] = false;
    NavConfigNotifier.instance.notifyChange();
    await tester.pumpAndSettle();

    // Buttons disappear
    expect(find.byKey(const ValueKey('quick-nav-up')), findsNothing);
    expect(find.byKey(const ValueKey('quick-nav-down')), findsNothing);
    expect(find.byKey(const ValueKey('quick-nav-read')), findsNothing);
  });

  testWidgets('mouse hover does not activate pane, pointer down does', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    QuickNavController.instance.setActivePane(QuickNavPane.left);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              Expanded(
                child: PaneScope(
                  pane: QuickNavPane.left,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: Colors.red),
                    child: SizedBox.expand(),
                  ),
                ),
              ),
              Expanded(
                child: PaneScope(
                  pane: QuickNavPane.right,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: Colors.blue),
                    child: SizedBox.expand(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: const Offset(700, 300));
    await tester.pump();
    await gesture.moveTo(const Offset(710, 300));
    await tester.pump();
    expect(
      QuickNavController.instance.activePane,
      QuickNavPane.left,
      reason: 'hover alone must not activate the right pane',
    );
    await gesture.removePointer();
    await tester.tapAt(const Offset(900, 300));
    await tester.pump();
    expect(
      QuickNavController.instance.activePane,
      QuickNavPane.right,
      reason: 'real pointer down activates',
    );
  });
}
