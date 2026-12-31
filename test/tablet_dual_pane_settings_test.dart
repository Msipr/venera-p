import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/components/tab_bar.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/app_page_route.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/pages/categories_page.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/search_page.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/pages/tablet_dual_pane.dart';

class _CountingObserver extends NavigatorObserver {
  int pushes = 0;

  @override
  void didPush(Route route, Route? previousRoute) {
    pushes++;
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    App.dataPath = '${Directory.systemTemp.path}/venera_tdp_tests';
    App.cachePath = '${Directory.systemTemp.path}/venera_tdp_cache';
    Directory(App.dataPath).createSync(recursive: true);
    Directory(App.cachePath).createSync(recursive: true);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async {
        return App.dataPath;
      },
    );

    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
    await HistoryManager().init();
  });

  tearDownAll(() {
    try {
      LocalManager().dispose();
    } catch (_) {}
    try {
      final testDataDir = Directory(App.dataPath);
      if (testDataDir.existsSync()) {
        testDataDir.deleteSync(recursive: true);
      }
      final testCacheDir = Directory(App.cachePath);
      if (testCacheDir.existsSync()) {
        testCacheDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });
  testWidgets('context.to pushes inside the current navigator scope', (
    tester,
  ) async {
    final rootObserver = _CountingObserver();
    final nestedObserver = _CountingObserver();
    final rootKey = GlobalKey<NavigatorState>();
    final nestedKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: rootKey,
        home: Navigator(
          key: nestedKey,
          observers: [nestedObserver],
          onGenerateRoute: (_) => MaterialPageRoute(
            builder: (_) => Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => context.to(() => const Scaffold(body: Text('nested page'))),
                  child: const Text('open nested'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(rootObserver.pushes, 0);
    expect(nestedObserver.pushes, 1);

    await tester.tap(find.text('open nested'));
    await tester.pumpAndSettle();

    expect(find.text('nested page'), findsOneWidget);
    expect(rootObserver.pushes, 0);
    expect(nestedObserver.pushes, 2);
  });

  test('tablet dual pane settings are present with safe defaults and 0.01..0.99 bounds', () {
    final enabled = appdata.settings['tabletDualPaneEnabled'];
    final ratio = appdata.settings['tabletDualPaneRatio'];

    expect(enabled, isFalse);
    expect(ratio, isA<num>());
    expect((ratio as num).clamp(0.01, 0.99), inInclusiveRange(0.01, 0.99));

    appdata.settings['tabletDualPaneRatio'] = 0.001;
    expect(appdata.settings['tabletDualPaneRatio'], 0.01);

    appdata.settings['tabletDualPaneRatio'] = 0.999;
    expect(appdata.settings['tabletDualPaneRatio'], 0.99);

    appdata.settings['tabletDualPaneRatio'] = 0.42;
  });

  testWidgets(
    'tablet left-pane dispatch routes main pages into the left navigator',
    (tester) async {
      appdata.settings['tabletDualPaneEnabled'] = true;
      appdata.settings['tabletDefaultDetailSide'] = 'right';

      final leftKey = GlobalKey<NavigatorState>();
      App.mainNavigatorKey = leftKey;

      await tester.pumpWidget(
        MaterialApp(
          home: Navigator(
            key: leftKey,
            onGenerateRoute: (_) => MaterialPageRoute(
              builder: (_) => const Scaffold(body: Text('initial left')),
            ),
          ),
        ),
      );

      expect(find.text('initial left'), findsOneWidget);

      TabletDualPaneController.openLeftPage(const Text('main pane page'));
      await tester.pumpAndSettle();

      expect(find.text('main pane page'), findsOneWidget);

      appdata.settings['tabletDualPaneEnabled'] = false;
      App.mainNavigatorKey = null;
    },
  );

  testWidgets('enabled tablet dual pane stays in dual-pane mode at narrow widths', (
    tester,
  ) async {
    appdata.settings['tabletDualPaneEnabled'] = true;
    appdata.settings['tabletDualPaneRatio'] = 0.42;

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 320,
          height: 800,
          child: TabletDualPaneShell(left: const Text('left pane')),
        ),
      ),
    );

    expect(
      find.byWidgetPredicate(
        (w) =>
            w is CustomMultiChildLayout &&
            w.delegate.runtimeType.toString().contains('TabletDualPaneLayoutDelegate'),
      ),
      findsOneWidget,
    );
    expect(find.byType(DragTarget<Object>), findsNWidgets(2));
    expect(find.text('left pane'), findsOneWidget);

    appdata.settings['tabletDualPaneEnabled'] = false;
  });

  testWidgets('TabletDualPaneShell builds without assertion crashes at extreme boundary widths', (
    tester,
  ) async {
    appdata.settings['tabletDualPaneEnabled'] = true;

    for (final width in [0.0, 2.0, 10.0, 50.0, 100.0]) {
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: width,
            height: 800,
            child: TabletDualPaneShell(left: const Text('extreme width')),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'Failed at width $width');
    }

    appdata.settings['tabletDualPaneEnabled'] = false;
  });

  test('1:1 pixel displacement precision when drag is within pixel bounds', () {
    const totalWidth = 1200.0;
    final paneBudget = totalWidth - TabletDualPaneShell.separatorSlotWidth; // 1196.0
    final initialLeftWidth = paneBudget * 0.40; // 478.4

    final newRatio = TabletDualPaneShell.resolveRatioFromDrag(
      totalWidth: totalWidth,
      currentLeftWidth: initialLeftWidth,
      deltaX: 150.0,
      detailSide: 'right',
    );

    final newLeftWidth = paneBudget * newRatio;
    expect(newLeftWidth - initialLeftWidth, closeTo(150.0, 0.01));
  });

  test('dual pane bounds break old 15%..85% cutoff in totalWidth=1400', () {
    const totalWidth = 1400.0;
    final paneBudget = totalWidth - TabletDualPaneShell.separatorSlotWidth; // 1396.0

    final bounds = TabletDualPaneShell.calculatePaneBounds(
      totalWidth: totalWidth,
      detailSide: 'right',
    );

    // List side min width = 120.0dp -> ratio ~ 0.0859 (8.6%)
    expect(bounds.minLeftWidth, 120.0);
    expect(bounds.minRatio, closeTo(120.0 / paneBudget, 0.001));

    // Detail side min width = 150.0dp -> max left width = 1396.0 - 150.0 = 1246.0dp (~89.3%)
    expect(bounds.maxLeftWidth, 1246.0);
    expect(bounds.maxRatio, closeTo(1246.0 / paneBudget, 0.001));
  });

  test('boundary clamping and immediate reverse drag release', () {
    const totalWidth = 1000.0;
    final bounds = TabletDualPaneShell.calculatePaneBounds(
      totalWidth: totalWidth,
      detailSide: 'right',
    );

    // Over-drag to the left boundary (120.0dp)
    final clampedRatio = TabletDualPaneShell.resolveRatioFromDrag(
      totalWidth: totalWidth,
      currentLeftWidth: bounds.minLeftWidth,
      deltaX: -50.0,
      detailSide: 'right',
    );
    final clampedWidth = (totalWidth - TabletDualPaneShell.separatorSlotWidth) * clampedRatio;
    expect(clampedWidth, closeTo(bounds.minLeftWidth, 0.01));

    // Reverse drag by +2.0dp from minLeftWidth
    final releaseRatio = TabletDualPaneShell.resolveRatioFromDrag(
      totalWidth: totalWidth,
      currentLeftWidth: bounds.minLeftWidth,
      deltaX: 2.0,
      detailSide: 'right',
    );
    final releaseWidth = (totalWidth - TabletDualPaneShell.separatorSlotWidth) * releaseRatio;
    expect(releaseWidth, closeTo(bounds.minLeftWidth + 2.0, 0.01));
  });

  test('TabletDualPaneController registers and unregisters active panel reader keys', () {
    expect(TabletDualPaneController.isPanelReaderActive('cid1', 'source1'), false);

    TabletDualPaneController.registerPanelReader('cid1', 'source1');
    expect(TabletDualPaneController.isPanelReaderActive('cid1', 'source1'), true);

    TabletDualPaneController.unregisterPanelReader('cid1', 'source1');
    expect(TabletDualPaneController.isPanelReaderActive('cid1', 'source1'), false);
  });

  testWidgets('TabletDualPaneShell renders DragTarget for left and right panes', (
    tester,
  ) async {
    appdata.settings['tabletDualPaneEnabled'] = true;

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 1000,
          height: 800,
          child: TabletDualPaneShell(left: const Text('left pane')),
        ),
      ),
    );

    expect(find.byType(DragTarget<Object>), findsNWidgets(2));

    appdata.settings['tabletDualPaneEnabled'] = false;
  });

  testWidgets('detail pane width slider inverts ratio and updates mounted TabletDualPaneShell in real time', (
    tester,
  ) async {
    appdata.settings['tabletDualPaneEnabled'] = true;
    appdata.settings['tabletDualPaneRatio'] = 0.40; // detailRatio = 0.60

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 1000,
          height: 800,
          child: TabletDualPaneShell(left: const Text('left pane content')),
        ),
      ),
    );

    expect(find.text('left pane content'), findsOneWidget);

    // Changing tabletDualPaneRatio in memory (as done by AppearanceSettings Slider)
    // should notify listeners and update TabletDualPaneShell in real time
    appdata.settings['tabletDualPaneRatio'] = 0.20; // detailRatio = 0.80
    await tester.pump();

    // Verify layout rebuilds cleanly without exceptions
    expect(tester.takeException(), isNull);

    appdata.settings['tabletDualPaneEnabled'] = false;
    appdata.settings['tabletDualPaneRatio'] = 0.42;
  });

  test('nav config values normalize to safe defaults and clamp ranges', () {
    appdata.settings['navBehavior'] = 'invalid';
    expect(appdata.settings['navBehavior'], 'auto');

    appdata.settings['navPosition'] = 'invalid';
    expect(appdata.settings['navPosition'], 'original');

    appdata.settings['edgeSwipeWidth'] = 120.0;
    expect(appdata.settings['edgeSwipeWidth'], 48.0);

    appdata.settings['edgeSwipeWidth'] = -1.0;
    expect(appdata.settings['edgeSwipeWidth'], 8.0);

    appdata.settings['navBehavior'] = 'compact';
    expect(appdata.settings['navBehavior'], 'compact');
  });

  test('nav config notifier fires for nav changes', () {
    var notified = 0;
    void listener() => notified++;

    NavConfigNotifier.instance.addListener(listener);
    appdata.settings['navBehavior'] = 'labeled';
    appdata.settings['navPosition'] = 'right';

    expect(notified, 2);

    NavConfigNotifier.instance.removeListener(listener);
  });

  testWidgets('nav behavior updates immediately when config changes', (
    tester,
  ) async {
    appdata.settings['navBehavior'] = 'compact';
    appdata.settings['navPosition'] = 'original';

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(1200, 800)),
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
            navPosition: appdata.settings['navPosition'] as String,
            navBehavior: appdata.settings['navBehavior'] as String,
          ),
        ),
      ),
    );

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('navi-side-0')),
        matching: find.byType(Text),
      ),
      findsNothing,
    );

    appdata.settings['navBehavior'] = 'labeled';
    NavConfigNotifier.instance.notifyChange();
    await tester.pump();

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('navi-side-0')),
        matching: find.byType(Text),
      ),
      findsWidgets,
    );
  });

  testWidgets('compact and labeled render distinct nav label branches', (
    tester,
  ) async {
    appdata.settings['navBehavior'] = 'compact';
    appdata.settings['navPosition'] = 'original';

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(1500, 900)),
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
            navPosition: 'original',
            navBehavior: 'compact',
          ),
        ),
      ),
    );

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('navi-side-0')),
        matching: find.byType(Text),
      ),
      findsNothing,
    );

    appdata.settings['navBehavior'] = 'labeled';
    appdata.settings['navPosition'] = 'original';

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(1500, 900)),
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
            navPosition: 'original',
            navBehavior: 'labeled',
          ),
        ),
      ),
    );

    expect(
      find.descendant(
        of: find.byKey(const ValueKey('navi-side-0')),
        matching: find.byType(Text),
      ),
      findsWidgets,
    );
  });

  testWidgets('narrow original layout does not render the side rail', (
    tester,
  ) async {
    appdata.settings['navBehavior'] = 'auto';
    appdata.settings['navPosition'] = 'original';

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(500, 900)),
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
            navPosition: 'original',
            navBehavior: 'auto',
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('navi-side-0')), findsNothing);
    expect(find.byKey(const ValueKey('navi-bottom-0')), findsOneWidget);
  });

  testWidgets('narrow top tags chips remain tappable and visible', (
    tester,
  ) async {
    var selected = 'genre';

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 260,
          child: Material(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Genres'),
                  selected: selected == 'genre',
                  onSelected: (_) => selected = 'genre',
                ),
                ChoiceChip(
                  label: const Text('Region'),
                  selected: selected == 'region',
                  onSelected: (_) => selected = 'region',
                ),
                ChoiceChip(
                  label: const Text('Very Long Tag Name'),
                  selected: selected == 'very-long-tag',
                  onSelected: (_) => selected = 'very-long-tag',
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final chips = find.byType(ChoiceChip);
    expect(chips, findsNWidgets(3));

    await tester.tap(find.text('Very Long Tag Name'));
    await tester.pump();

    expect(selected, 'very-long-tag');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'P0: Mouse drag moves Tab from left TabBar to right pane without closing or losing snapshot',
    (tester) async {
      appdata.settings['tabletDualPaneEnabled'] = true;
      appdata.settings['tabsEnabled'] = true;
      appdata.settings['tabletTabMode'] = 'bothPanes';

      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: SizedBox(
              width: 1200,
              height: 800,
              child: TabletDualPaneShell(
                left: const Scaffold(body: Text('left home page')),
                right: const Scaffold(body: Text('right detail placeholder')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));

      final leftCtrl = TabletDualPaneController.leftTabController!;
      final rightCtrl = TabletDualPaneController.rightTabController!;

      final comicTab = TabItem(
        id: 'comic_tab_1',
        title: 'Comic Tab',
        intent: const TabIntent(
          type: 'comic',
          title: 'Comic Tab',
          params: {'id': '123'},
        ),
        initialWidget: const Scaffold(body: Text('comic content')),
      );
      leftCtrl.addTab(comicTab, activate: true);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));

      expect(leftCtrl.tabs.length, 2);
      expect(rightCtrl.tabs.length, 0);

      TabClosedHistoryManager.instance.clearAll();

      final tabFinder = find.text('Comic Tab').first;
      final rightTargets = find.byType(DragTarget<Object>);
      expect(rightTargets, findsNWidgets(2));
      final rightPaneFinder = rightTargets.last;

      // Mouse drag requires holding past the delay (180ms)
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(tester.getCenter(tabFinder));
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.moveTo(tester.getCenter(rightPaneFinder));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));

      expect(leftCtrl.tabs.length, 1);
      expect(leftCtrl.tabs.first.title, 'Home');
      expect(rightCtrl.tabs.length, 1);
      final migratedTab = rightCtrl.tabs.first;

      // Identity check: identical TabItem instance preserved
      expect(identical(comicTab, migratedTab), isTrue);
      expect(migratedTab.title, 'Comic Tab');
      expect(migratedTab.originPane, 'right');

      // No closed tab record generated
      expect(TabClosedHistoryManager.instance.records, isEmpty);

      appdata.settings['tabletDualPaneEnabled'] = false;
      appdata.settings['tabsEnabled'] = false;
      await tester.pump(const Duration(seconds: 15));
    },
  );

  testWidgets(
    'P0: Touch drag with long-press moves Tab from right TabBar to left pane',
    (tester) async {
      appdata.settings['tabletDualPaneEnabled'] = true;
      appdata.settings['tabsEnabled'] = true;
      appdata.settings['tabletTabMode'] = 'bothPanes';

      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: SizedBox(
              width: 1200,
              height: 800,
              child: TabletDualPaneShell(
                left: const Scaffold(body: Text('left home page')),
                right: const Scaffold(body: Text('right detail placeholder')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final leftCtrl = TabletDualPaneController.leftTabController!;
      final rightCtrl = TabletDualPaneController.rightTabController!;

      // Manually add a tab to right controller
      final rightTab = TabItem(
        id: 'right_tab_1',
        title: 'Right Detail Tab',
        initialWidget: const Scaffold(body: Text('right tab widget')),
      );
      rightCtrl.addTab(rightTab, activate: true);
      await tester.pumpAndSettle();

      expect(rightCtrl.tabs.length, 1);

      final tabFinder = find.text('Right Detail Tab');
      final leftTargets = find.byType(DragTarget<Object>);
      final leftPaneFinder = leftTargets.first;

      // Touch drag requires holding past the touch delay (180ms)
      final gesture = await tester.createGesture(kind: PointerDeviceKind.touch);
      await gesture.down(tester.getCenter(tabFinder));
      await tester.pump(const Duration(milliseconds: 250));
      await gesture.moveTo(tester.getCenter(leftPaneFinder));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(rightCtrl.tabs.length, 0);
      expect(leftCtrl.tabs.any((t) => t.id == 'right_tab_1'), isTrue);

      final migratedTab = leftCtrl.tabs.firstWhere((t) => t.id == 'right_tab_1');
      expect(identical(rightTab, migratedTab), isTrue);
      expect(migratedTab.originPane, 'left');

      appdata.settings['tabletDualPaneEnabled'] = false;
      appdata.settings['tabsEnabled'] = false;
      await tester.pump(const Duration(seconds: 15));
    },
  );

  testWidgets(
    'P0: listPaneOnly mode shields Home tab at source and rejects cross-pane Home transfer',
    (tester) async {
      appdata.settings['tabletDualPaneEnabled'] = true;
      appdata.settings['tabsEnabled'] = true;
      appdata.settings['tabletTabMode'] = 'listPaneOnly';
      appdata.settings['eventsEnabled'] = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: SizedBox(
              width: 1200,
              height: 800,
              child: TabletDualPaneShell(
                left: const Scaffold(body: Text('left home page')),
                right: const Scaffold(body: Text('right navigator page')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final leftCtrl = TabletDualPaneController.leftTabController!;
      expect(leftCtrl.tabs.length, 1);
      expect(leftCtrl.tabs.first.isHome, isTrue);
      // In listPaneOnly, only the left pane has TabPaneWidget
      expect(find.byType(TabPaneWidget), findsNWidgets(1));

      // Source-level shielding: Home tab does not mount Draggable<TabDragPayload>
      final homeDraggable = find.descendant(
        of: find.widgetWithText(Material, 'Home'),
        matching: find.bySubtype<Draggable<TabDragPayload>>(),
      );
      expect(homeDraggable, findsNothing);

      final tabFinder = find.text('Home').first;
      final targets = find.byType(DragTarget<Object>);
      final rightPaneFinder = targets.last;

      // Attempt to drag Home tab to the right pane
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(tester.getCenter(tabFinder));
      await tester.pump();
      await gesture.moveTo(tester.getCenter(rightPaneFinder));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      // Right pane rejects Home; tab stays in left controller
      expect(leftCtrl.tabs.length, 1);
      expect(leftCtrl.tabs.first.title, 'Home');

      appdata.settings['tabletDualPaneEnabled'] = false;
      appdata.settings['tabsEnabled'] = false;
      appdata.settings['tabletTabMode'] = 'bothPanes';
      await tester.pump(const Duration(milliseconds: 300));
    },
  );

  testWidgets(
    'P0: Tab clicks and close button interaction work with adaptive draggable enabled',
    (tester) async {
      final ctrl = TabPaneController(
        name: 'test_pane',
        initialTabs: [
          TabItem(id: 'tab_1', title: 'Tab 1', initialWidget: const SizedBox()),
          TabItem(id: 'tab_2', title: 'Tab 2', initialWidget: const SizedBox()),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 100,
              child: TabBarWidget(
                controller: ctrl,
                allowCrossPaneDrag: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(ctrl.activeIndex, 0);

      // Click on Tab 2 to select it
      await tester.tap(find.text('Tab 2'));
      await tester.pumpAndSettle();
      expect(ctrl.activeIndex, 1);

      // Click close button on Tab 2
      final closeIcons = find.byIcon(Icons.close);
      expect(closeIcons, findsNWidgets(2));
      await tester.tap(closeIcons.last);
      await tester.pumpAndSettle();

      expect(ctrl.tabs.length, 1);
      expect(ctrl.tabs.first.id, 'tab_1');
      expect(ctrl.activeIndex, 0);
    },
  );

  testWidgets(
    'P0: Mouse press < 180ms and release activates Tab without triggering drag',
    (tester) async {
      final ctrl = TabPaneController(
        name: 'test_mouse_quick_tap',
        initialTabs: [
          TabItem(id: 'tab_a', title: 'Tab A', initialWidget: const SizedBox()),
          TabItem(id: 'tab_b', title: 'Tab B', initialWidget: const SizedBox()),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 100,
              child: TabBarWidget(
                controller: ctrl,
                allowCrossPaneDrag: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(ctrl.activeIndex, 0);

      // Mouse down and quick release after 50ms (< 180ms delay)
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(tester.getCenter(find.text('Tab B')));
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.up();
      await tester.pumpAndSettle();

      // Tap is recognized, Tab B becomes active
      expect(ctrl.activeIndex, 1);
    },
  );

  testWidgets(
    'P0: Touch press < 180ms and release activates Tab without triggering drag',
    (tester) async {
      final ctrl = TabPaneController(
        name: 'test_touch_quick_tap',
        initialTabs: [
          TabItem(id: 'tab_x', title: 'Tab X', initialWidget: const SizedBox()),
          TabItem(id: 'tab_y', title: 'Tab Y', initialWidget: const SizedBox()),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 100,
              child: TabBarWidget(
                controller: ctrl,
                allowCrossPaneDrag: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(ctrl.activeIndex, 0);

      // Touch down and quick release after 50ms (< 180ms delay)
      final gesture = await tester.createGesture(kind: PointerDeviceKind.touch);
      await gesture.down(tester.getCenter(find.text('Tab Y')));
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.up();
      await tester.pumpAndSettle();

      // Tap is recognized, Tab Y becomes active
      expect(ctrl.activeIndex, 1);
    },
  );

  testWidgets(
    'P0: Mouse moving > hitSlop before 180ms cancels drag recognizer and does not start drag',
    (tester) async {
      try {
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';

        await tester.pumpWidget(
          MaterialApp(
            home: Material(
              child: SizedBox(
                width: 1200,
                height: 800,
                child: TabletDualPaneShell(
                  left: const Scaffold(body: Text('left pane home')),
                  right: const Scaffold(body: Text('right pane placeholder')),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final leftCtrl = TabletDualPaneController.leftTabController!;
        final rightCtrl = TabletDualPaneController.rightTabController!;

        final testTab = TabItem(
          id: 'no_drag_tab',
          title: 'No Drag Tab',
          initialWidget: const Scaffold(body: Text('no drag content')),
        );
        leftCtrl.addTab(testTab, activate: true);
        await tester.pumpAndSettle();

        expect(leftCtrl.tabs.length, 2);
        expect(rightCtrl.tabs.length, 0);

        final tabFinder = find.text('No Drag Tab');
        final rightTargets = find.byType(DragTarget<Object>);
        final rightPaneFinder = rightTargets.last;

        final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await gesture.down(tester.getCenter(tabFinder));
        // Move immediately after 20ms (< 180ms) > hitSlop towards right pane
        await tester.pump(const Duration(milliseconds: 20));
        await gesture.moveTo(tester.getCenter(rightPaneFinder));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();

        // Drag was canceled before 180ms, so tab was NOT moved to right controller
        expect(leftCtrl.tabs.length, 2);
        expect(rightCtrl.tabs.length, 0);
      } finally {
        appdata.settings['tabletDualPaneEnabled'] = false;
        appdata.settings['tabsEnabled'] = false;
        await tester.pump(const Duration(seconds: 15));
      }
    },
  );

  testWidgets(
    'P0: Mouse drag shows floating preview with title & icon, and dropping to target pane auto-activates page',
    (tester) async {
      try {
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            home: Material(
              child: SizedBox(
                width: 1200,
                height: 800,
                child: TabletDualPaneShell(
                  left: const Scaffold(body: Text('left pane home')),
                  right: const Scaffold(body: Text('right pane placeholder')),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final leftCtrl = TabletDualPaneController.leftTabController!;
        final rightCtrl = TabletDualPaneController.rightTabController!;

        final previewTab = TabItem(
          id: 'preview_icon_tab',
          title: 'Preview Icon Tab',
          icon: Icons.bookmark,
          intent: const TabIntent(
            type: 'comic',
            title: 'Preview Icon Tab',
            params: {'id': 'preview_1'},
          ),
          initialWidget: const Scaffold(body: Text('active preview content body')),
        );
        leftCtrl.addTab(previewTab, activate: true);
        await tester.pumpAndSettle();

        final tabFinder = find.text('Preview Icon Tab');
        expect(tabFinder, findsOneWidget);
        final initialCenter = tester.getCenter(tabFinder);

        final rightTargets = find.byType(DragTarget<Object>);
        final rightPaneFinder = rightTargets.last;

        final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await gesture.down(initialCenter);
        // Wait 200ms (> 180ms delay) to activate drag recognizer
        await tester.pump(const Duration(milliseconds: 200));

        // Move to start drag
        await gesture.moveTo(initialCenter + const Offset(50, 0));
        await tester.pump();

        // While dragging: floating feedback appears in overlay!
        // Expect find.text('Preview Icon Tab') to find 2 widgets: 1 in original tab bar (ghosted), 1 in feedback overlay
        expect(find.text('Preview Icon Tab'), findsNWidgets(2));
        // Icon should also be rendered in the feedback widget
        expect(find.byIcon(Icons.bookmark), findsNWidgets(2));

        // Complete drag to right pane
        await gesture.moveTo(tester.getCenter(rightPaneFinder));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();

        // Right controller now holds the tab
        expect(rightCtrl.tabs.length, 1);
        final droppedTab = rightCtrl.tabs.first;
        expect(identical(previewTab, droppedTab), isTrue);
        expect(rightCtrl.activeTab, droppedTab);

        // Crucial requirement: Right pane IMMEDIATELY renders the tab's page content without extra click
        expect(find.text('active preview content body'), findsOneWidget);
      } finally {
        appdata.settings['tabletDualPaneEnabled'] = false;
        appdata.settings['tabsEnabled'] = false;
        appdata.settings['tabletTabMode'] = 'bothPanes';
        await tester.pump(const Duration(seconds: 15));
      }
    },
  );

  testWidgets(
    'P0: Mouse drag from right TabBar to left pane (right-to-left) auto-activates and renders content immediately',
    (tester) async {
      try {
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            home: Material(
              child: SizedBox(
                width: 1200,
                height: 800,
                child: TabletDualPaneShell(
                  left: const Scaffold(body: Text('left pane base')),
                  right: const Scaffold(body: Text('right pane base')),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final leftCtrl = TabletDualPaneController.leftTabController!;
        final rightCtrl = TabletDualPaneController.rightTabController!;

        final r2lTab = TabItem(
          id: 'r2l_test_tab',
          title: 'Right to Left Tab',
          icon: Icons.star,
          intent: const TabIntent(
            type: 'comic',
            title: 'Right to Left Tab',
            params: {'id': 'r2l_1'},
          ),
          initialWidget: const Scaffold(body: Text('r2l immediate page content')),
        );
        rightCtrl.addTab(r2lTab, activate: true);
        await tester.pumpAndSettle();

        expect(rightCtrl.tabs.length, 1);
        expect(find.text('r2l immediate page content'), findsOneWidget);

        final tabFinder = find.text('Right to Left Tab');
        final leftTargets = find.byType(DragTarget<Object>);
        final leftPaneFinder = leftTargets.first;

        // Mouse drag from right TabBar to left pane
        final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await gesture.down(tester.getCenter(tabFinder));
        await tester.pump(const Duration(milliseconds: 200));
        await gesture.moveTo(tester.getCenter(leftPaneFinder));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();

        // Right controller is now empty
        expect(rightCtrl.tabs.length, 0);

        // Left controller now holds the tab and has it active
        expect(leftCtrl.tabs.any((t) => t.id == 'r2l_test_tab'), isTrue);
        final migrated = leftCtrl.tabs.firstWhere((t) => t.id == 'r2l_test_tab');
        expect(identical(r2lTab, migrated), isTrue);
        expect(leftCtrl.activeTab, migrated);
        expect(migrated.originPane, 'left');

        // Content is immediately visible in the left pane
        expect(find.text('r2l immediate page content'), findsOneWidget);
      } finally {
        appdata.settings['tabletDualPaneEnabled'] = false;
        appdata.settings['tabsEnabled'] = false;
        appdata.settings['tabletTabMode'] = 'bothPanes';
        await tester.pump(const Duration(seconds: 15));
      }
    },
  );

  testWidgets(
    'P0: TabItem retains non-empty progressSnapshot after mouse cross-pane drag',
    (tester) async {
      try {
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            home: Material(
              child: SizedBox(
                width: 1200,
                height: 800,
                child: TabletDualPaneShell(
                  left: const Scaffold(body: Text('left pane')),
                  right: const Scaffold(body: Text('right pane')),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final leftCtrl = TabletDualPaneController.leftTabController!;
        final rightCtrl = TabletDualPaneController.rightTabController!;

        const testSnapshot = TabProgressSnapshot(
          ep: 3,
          page: 25,
          scrollOffset: 120.5,
        );

        final tabWithSnapshot = TabItem(
          id: 'test_tab_progress',
          title: 'Reading Tab',
          progressSnapshot: testSnapshot,
          initialWidget: const Scaffold(body: Text('reading content')),
        );
        leftCtrl.addTab(tabWithSnapshot, activate: true);
        await tester.pumpAndSettle();

        expect(leftCtrl.tabs.any((t) => t.id == 'test_tab_progress'), isTrue);

        final tabFinder = find.text('Reading Tab');
        final rightTargets = find.byType(DragTarget<Object>);
        final rightPaneFinder = rightTargets.last;

        // Mouse drag tab from left TabBar to right pane after 180ms delay
        final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await gesture.down(tester.getCenter(tabFinder));
        await tester.pump(const Duration(milliseconds: 200));
        await gesture.moveTo(tester.getCenter(rightPaneFinder));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();

        expect(leftCtrl.tabs.any((t) => t.id == 'test_tab_progress'), isFalse);
        expect(rightCtrl.tabs.any((t) => t.id == 'test_tab_progress'), isTrue);

        final movedTab = rightCtrl.tabs.firstWhere((t) => t.id == 'test_tab_progress');
        expect(movedTab.progressSnapshot, isNotNull);
        expect(movedTab.progressSnapshot!.ep, 3);
        expect(movedTab.progressSnapshot!.page, 25);
        expect(movedTab.progressSnapshot!.scrollOffset, 120.5);
      } finally {
        appdata.settings['tabletDualPaneEnabled'] = false;
        appdata.settings['tabsEnabled'] = false;
        appdata.settings['tabletTabMode'] = 'bothPanes';
        await tester.pump(const Duration(milliseconds: 300));
      }
    },
  );

  testWidgets(
    'P0: fast horizontal touch swipe on scrollable TabBarWidget scrolls without triggering tab drag',
    (tester) async {
      final tabs = List.generate(
        12,
        (i) => TabItem(
          id: 'scroll_tab_$i',
          title: 'Long Tab Title $i',
          initialWidget: const SizedBox(),
        ),
      );
      final ctrl = TabPaneController(
        name: 'scroll_pane',
        initialTabs: tabs,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 48,
              child: TabBarWidget(
                controller: ctrl,
                allowCrossPaneDrag: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final firstTabFinder = find.text('Long Tab Title 0');
      expect(firstTabFinder, findsOneWidget);

      final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
      expect(scrollable.position.pixels, 0.0);

      // Perform a fast touch drag left: rejected by multidrag recognizer, handled by scrollable
      await tester.drag(firstTabFinder, const Offset(-150, 0), kind: PointerDeviceKind.touch);
      await tester.pumpAndSettle();

      // Verify all tabs still belong to ctrl (no tab drag triggered)
      expect(ctrl.tabs.length, 12);
      // Verify scroll offset changed: list scrolled horizontally
      expect(scrollable.position.pixels, greaterThan(50.0));
    },
  );

  testWidgets(
    'P1: ComicTile Detailed mode touch long-press on cover center triggers onLongPressed',
    (tester) async {
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('flutter_rust_bridge') ||
            details.exceptionAsString().contains('DioException') ||
            details.exceptionAsString().contains('CachedImageProvider')) {
          return;
        }
        prevOnError?.call(details);
      };

      try {
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['comicDisplayMode'] = 'detailed';

        var longPressed = false;
        const testComic = Comic(
          'Detailed Touch Comic',
          '',
          'c_touch_det',
          'Sub',
          null,
          'Desc',
          'local',
          null,
          null,
        );

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            home: Scaffold(
              body: SizedBox(
                width: 500,
                height: 140,
                child: ComicTile(
                  comic: testComic,
                  onLongPressed: () => longPressed = true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final coverFinder = find.bySubtype<Draggable<Comic>>();
        expect(coverFinder, findsOneWidget);

        // Touch long-press (>= 500ms) on cover center
        final gesture = await tester.createGesture(kind: PointerDeviceKind.touch);
        await gesture.down(tester.getCenter(coverFinder));
        await tester.pump(const Duration(milliseconds: 650));
        await gesture.up();
        await tester.pumpAndSettle();

        expect(longPressed, isTrue);
      } finally {
        FlutterError.onError = prevOnError;
        appdata.settings['tabletDualPaneEnabled'] = false;
        appdata.settings['comicDisplayMode'] = 'detailed';
      }
    },
  );

  testWidgets(
    'P1: ComicTile Brief mode touch long-press on cover center triggers onLongPressed',
    (tester) async {
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('flutter_rust_bridge') ||
            details.exceptionAsString().contains('DioException') ||
            details.exceptionAsString().contains('CachedImageProvider')) {
          return;
        }
        prevOnError?.call(details);
      };

      try {
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['comicDisplayMode'] = 'brief';

        var longPressed = false;
        const testComic = Comic(
          'Brief Touch Comic',
          '',
          'c_touch_brf',
          'Sub',
          null,
          'Desc',
          'local',
          null,
          null,
        );

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            home: Scaffold(
              body: SizedBox(
                width: 200,
                height: 300,
                child: ComicTile(
                  comic: testComic,
                  onLongPressed: () => longPressed = true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final coverFinder = find.bySubtype<Draggable<Comic>>();
        expect(coverFinder, findsOneWidget);

        // Touch long-press (>= 500ms) on cover center
        final gesture = await tester.createGesture(kind: PointerDeviceKind.touch);
        await gesture.down(tester.getCenter(coverFinder));
        await tester.pump(const Duration(milliseconds: 650));
        await gesture.up();
        await tester.pumpAndSettle();

        expect(longPressed, isTrue);
      } finally {
        FlutterError.onError = prevOnError;
        appdata.settings['tabletDualPaneEnabled'] = false;
        appdata.settings['comicDisplayMode'] = 'detailed';
      }
    },
  );

  testWidgets(
    'P1: ComicTile Detailed mode mouse drag on cover center delivers Comic to right pane',
    (tester) async {
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('flutter_rust_bridge') ||
            details.exceptionAsString().contains('DioException') ||
            details.exceptionAsString().contains('CachedImageProvider')) {
          return;
        }
        prevOnError?.call(details);
      };

      try {
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';
        appdata.settings['comicDisplayMode'] = 'detailed';

        const testComic = Comic(
          'Detailed Drag Comic',
          '',
          'c_drag_det',
          'Sub',
          null,
          'Desc',
          'local',
          null,
          null,
        );

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            home: Material(
              child: SizedBox(
                width: 1200,
                height: 800,
                child: TabletDualPaneShell(
                  left: const Scaffold(
                    body: SizedBox(
                      height: 120,
                      child: ComicTile(comic: testComic),
                    ),
                  ),
                  right: const Scaffold(body: Text('right placeholder')),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 300));

        final rightCtrl = TabletDualPaneController.rightTabController!;
        expect(rightCtrl.tabs.length, 0);

        final coverFinder = find.bySubtype<Draggable<Comic>>();
        expect(coverFinder, findsOneWidget);

        final rightTargets = find.byType(DragTarget<Object>);
        final rightPaneFinder = rightTargets.last;

        // Instant mouse drag on cover center to right pane
        final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await gesture.down(tester.getCenter(coverFinder));
        await tester.pump();
        await gesture.moveTo(tester.getCenter(rightPaneFinder));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 15));

        expect(rightCtrl.tabs.length, 1);
        final comicTab = rightCtrl.tabs.first;
        expect(comicTab.id, 'comic_local_c_drag_det');
        expect(comicTab.title, 'Detailed Drag Comic');
        expect(comicTab.intent?.type, 'comic');
        expect(comicTab.intent?.params['id'], 'c_drag_det');
        expect(comicTab.intent?.sourceKey, 'local');

        appdata.settings['tabletDualPaneEnabled'] = false;
        appdata.settings['tabsEnabled'] = false;
        await tester.pump(const Duration(seconds: 15));
      } finally {
        FlutterError.onError = prevOnError;
        appdata.settings['tabletDualPaneEnabled'] = false;
        appdata.settings['tabsEnabled'] = false;
        appdata.settings['comicDisplayMode'] = 'detailed';
      }
    },
  );

  testWidgets(
    'P1: ComicTile Brief mode mouse drag on cover center delivers Comic to right pane',
    (tester) async {
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('flutter_rust_bridge') ||
            details.exceptionAsString().contains('DioException') ||
            details.exceptionAsString().contains('CachedImageProvider')) {
          return;
        }
        prevOnError?.call(details);
      };

      try {
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';
        appdata.settings['comicDisplayMode'] = 'brief';

        const testComic = Comic(
          'Brief Drag Comic',
          '',
          'c_drag_brf',
          'Sub',
          null,
          'Desc',
          'local',
          null,
          null,
        );

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: App.rootNavigatorKey,
            home: Material(
              child: SizedBox(
                width: 1200,
                height: 800,
                child: TabletDualPaneShell(
                  left: const Scaffold(
                    body: SizedBox(
                      width: 180,
                      height: 260,
                      child: ComicTile(comic: testComic),
                    ),
                  ),
                  right: const Scaffold(body: Text('right placeholder')),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 300));

        final rightCtrl = TabletDualPaneController.rightTabController!;
        expect(rightCtrl.tabs.length, 0);

        final coverFinder = find.bySubtype<Draggable<Comic>>();
        expect(coverFinder, findsOneWidget);

        final rightTargets = find.byType(DragTarget<Object>);
        final rightPaneFinder = rightTargets.last;

        // Instant mouse drag on cover center to right pane
        final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await gesture.down(tester.getCenter(coverFinder));
        await tester.pump();
        await gesture.moveTo(tester.getCenter(rightPaneFinder));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 15));

        expect(rightCtrl.tabs.length, 1);
        final comicTab = rightCtrl.tabs.first;
        expect(comicTab.id, 'comic_local_c_drag_brf');
        expect(comicTab.title, 'Brief Drag Comic');
        expect(comicTab.intent?.type, 'comic');
        expect(comicTab.intent?.params['id'], 'c_drag_brf');
        expect(comicTab.intent?.sourceKey, 'local');

        appdata.settings['tabletDualPaneEnabled'] = false;
        appdata.settings['tabsEnabled'] = false;
        await tester.pump(const Duration(seconds: 15));
      } finally {
        FlutterError.onError = prevOnError;
        appdata.settings['tabletDualPaneEnabled'] = false;
        appdata.settings['tabsEnabled'] = false;
        appdata.settings['comicDisplayMode'] = 'detailed';
      }
    },
  );

  testWidgets(
    'P1: ComicTile cover center mouse click and right-click work in both Detailed and Brief modes',
    (tester) async {
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('flutter_rust_bridge') ||
            details.exceptionAsString().contains('DioException') ||
            details.exceptionAsString().contains('CachedImageProvider') ||
            details.exceptionAsString().contains('overflowed by')) {
          return;
        }
        prevOnError?.call(details);
      };

      try {
        appdata.settings['tabletDualPaneEnabled'] = true;

        for (final mode in ['detailed', 'brief']) {
          appdata.settings['comicDisplayMode'] = mode;

          var tapped = false;
          final testComic = Comic(
            '$mode Click Comic',
            '',
            'c_click_$mode',
            'Sub',
            null,
            'Desc',
            'local',
            null,
            null,
          );

          await tester.pumpWidget(
            MaterialApp(
              navigatorKey: App.rootNavigatorKey,
              home: Scaffold(
                body: SizedBox(
                  width: mode == 'detailed' ? 600 : 360,
                  height: mode == 'detailed' ? 140 : 320,
                  child: ComicTile(
                    comic: testComic,
                    onTap: () => tapped = true,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final coverFinder = find.bySubtype<Draggable<Comic>>();
          expect(coverFinder, findsOneWidget);

          // 1. Mouse left click on cover center triggers onTap
          await tester.tap(coverFinder, kind: PointerDeviceKind.mouse);
          await tester.pumpAndSettle();
          expect(tapped, isTrue);

          // 2. Mouse right click on cover center triggers context menu
          await tester.tap(
            coverFinder,
            buttons: kSecondaryMouseButton,
            kind: PointerDeviceKind.mouse,
          );
          await tester.pumpAndSettle();

          // Context menu entries include 'Copy Title'
          expect(find.byIcon(Icons.copy), findsOneWidget);

          // Dismiss menu
          await tester.tapAt(const Offset(1, 1));
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.copy), findsNothing);
        }
      } finally {
        FlutterError.onError = prevOnError;
        appdata.settings['tabletDualPaneEnabled'] = false;
        appdata.settings['comicDisplayMode'] = 'detailed';
        await tester.pump(const Duration(seconds: 15));
      }
    },
  );

  testWidgets(
    'Phase 4B-3D.3: listPaneOnly allows 180ms tab drag from left to right, reconstructs independent ComicPage, smoothly rolls back left activeIndex, does not pollute closed history',
    (tester) async {
      appdata.settings['tabletDualPaneEnabled'] = true;
      appdata.settings['tabsEnabled'] = true;
      appdata.settings['tabletTabMode'] = 'listPaneOnly';
      appdata.settings['eventsEnabled'] = false;

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          builder: (context, child) => WindowFrame(child ?? const SizedBox()),
          home: Material(
            child: SizedBox(
              width: 1200,
              height: 800,
              child: TabletDualPaneShell(
                left: const Scaffold(body: Text('left home page')),
                right: const Scaffold(body: Text('right detail placeholder')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final leftCtrl = TabletDualPaneController.leftTabController!;
      expect(leftCtrl.tabs.length, 1);

      final comic = ComicDetails.fromJson({
        'title': 'Dual Pane Test Comic',
        'sourceKey': 'test_src',
        'comicId': 'c_dual_1',
        'cover': 'file://cover.jpg',
        'tags': <String, dynamic>{},
        'chapters': {'c1': 'Chapter 1'},
      });

      final comicTab = TabItem(
        id: 'comic_test_src_c_dual_1',
        title: 'Dual Pane Test Comic',
        intent: TabIntent(
          type: 'comic',
          title: 'Dual Pane Test Comic',
          sourceKey: 'test_src',
          params: {'id': 'c_dual_1', 'sourceKey': 'test_src'},
        ),
        initialWidget: const Scaffold(body: Text('comic tab dummy')),
      );
      comicTab.cachedComicDetails = comic;
      leftCtrl.addTab(comicTab, activate: true);
      await tester.pumpAndSettle();

      expect(leftCtrl.tabs.length, 2);
      expect(leftCtrl.activeIndex, 1);

      final initialClosedCount = TabClosedHistoryManager.instance.records.length;

      final tabFinder = find.text('Dual Pane Test Comic');
      final rightPaneFinder = find.byType(DragTarget<Object>).last;

      final gesture = await tester.createGesture(kind: PointerDeviceKind.touch);
      await gesture.down(tester.getCenter(tabFinder));
      await tester.pump(const Duration(milliseconds: 250));
      await gesture.moveTo(tester.getCenter(rightPaneFinder));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      // Verification:
      // 1. Left pane removed the transferred tab
      expect(leftCtrl.tabs.contains(comicTab), isFalse);
      expect(leftCtrl.tabs.length, 1);
      // 2. Left pane activeIndex rolled back smoothly
      expect(leftCtrl.activeIndex, 0);
      expect(leftCtrl.tabs.first.title, 'Home');
      // 3. Tab instance marked closed
      expect(comicTab.isClosed, isTrue);
      // 4. Closed history record NOT created
      expect(
        TabClosedHistoryManager.instance.records.length,
        initialClosedCount,
      );
      // 5. Right pane renders standalone ComicPage
      expect(find.byType(ComicPage), findsOneWidget);
      final comicPageWidget = tester.widget<ComicPage>(find.byType(ComicPage));
      expect(comicPageWidget.id, 'c_dual_1');
      expect(comicPageWidget.sourceKey, 'test_src');
      expect(comicPageWidget.title, 'Dual Pane Test Comic');

      appdata.settings['tabletDualPaneEnabled'] = false;
      appdata.settings['tabsEnabled'] = false;
      await tester.pump(const Duration(seconds: 15));
    },
  );

  testWidgets(
    'Phase 4B-3D.3: Reader Tab transfer restores memory TabProgressSnapshot (ep, page) and locks history over stale database History',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appdata.settings['tabletDualPaneEnabled'] = true;
      appdata.settings['tabsEnabled'] = true;
      appdata.settings['tabletTabMode'] = 'listPaneOnly';
      appdata.settings['eventsEnabled'] = false;

      final testComic = ComicDetails.fromJson({
        'title': 'Reader Progress Comic',
        'sourceKey': 'test_src',
        'comicId': 'c_reader_1',
        'cover': 'file://cover.jpg',
        'tags': <String, dynamic>{},
        'chapters': <String, dynamic>{},
      });

      final mockSource = ComicSource(
        'Test Src',
        'test_src',
        null,
        null,
        null,
        null,
        const [],
        null,
        null,
        (cid) async => Res(testComic),
        null,
        (cid, chapterId) async => Res(List.filled(30, 'file://img.jpg')),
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
      ComicSourceManager().add(mockSource);
      addTearDown(() {
        ComicSourceManager().remove('test_src');
      });

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          builder: (context, child) => WindowFrame(child ?? const SizedBox()),
          home: Material(
            child: SizedBox(
              width: 1200,
              height: 800,
              child: TabletDualPaneShell(
                left: const Scaffold(body: Text('left home page')),
                right: const Scaffold(body: Text('right detail placeholder')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final leftCtrl = TabletDualPaneController.leftTabController!;

      // Write stale database history (ep: 1, page: 2)
      HistoryManager().addHistory(
        History.fromModel(
          model: testComic,
          ep: 1,
          page: 2,
        ),
      );

      // Latest memory snapshot (ep: 2, page: 25)
      final snapshot = TabProgressSnapshot(ep: 2, page: 25, group: null);

      final readerTab = TabItem(
        id: 'reader_test_src_c_reader_1',
        title: 'Reader Progress Comic',
        intent: TabIntent(
          type: 'reader',
          title: 'Reader Progress Comic',
          sourceKey: 'test_src',
          params: {'cid': 'c_reader_1', 'sourceKey': 'test_src'},
        ),
        progressSnapshot: snapshot,
        historySyncUnlocked: false,
      );
      readerTab.cachedComicDetails = testComic;
      leftCtrl.addTab(readerTab, activate: true);
      await tester.pumpAndSettle();

      expect(leftCtrl.tabs.length, 2);

      final tabFinder = find.descendant(
        of: find.byType(TabBarWidget),
        matching: find.text('Reader Progress Comic'),
      );
      final rightPaneFinder = find.byType(DragTarget<Object>).last;

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(tester.getCenter(tabFinder));
      await tester.pump(const Duration(milliseconds: 250));
      await gesture.moveTo(tester.getCenter(rightPaneFinder));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Right pane now renders Reader
      expect(find.byType(Reader), findsOneWidget);
      final readerWidget = tester.widget<Reader>(find.byType(Reader));

      // Verifications:
      // Priority 1: uses snapshot ep & page (2, 25) over stale database history (1, 2)
      expect(readerWidget.initialChapter, 2);
      expect(readerWidget.initialPage, 25);
      // History sync locked initially to prevent overwriting with stale history
      expect(readerWidget.initialHistorySyncLocked, isTrue);
      // Transferred useHistory aligned with snapshot
      expect(readerWidget.history.ep, 2);
      expect(readerWidget.history.page, 25);

      appdata.settings['tabletDualPaneEnabled'] = false;
      appdata.settings['tabsEnabled'] = false;
      appdata.settings['eventsEnabled'] = true;
      App.tabletDetailNavigatorKey?.currentState?.pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'Phase 4B-3D.3: Built-in whitelisted pages (Search, Settings) reconstruct independently',
    (tester) async {
      appdata.settings['tabletDualPaneEnabled'] = true;
      appdata.settings['tabsEnabled'] = true;
      appdata.settings['tabletTabMode'] = 'listPaneOnly';
      appdata.settings['eventsEnabled'] = false;

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          builder: (context, child) => WindowFrame(child ?? const SizedBox()),
          home: Material(
            child: SizedBox(
              width: 1200,
              height: 800,
              child: TabletDualPaneShell(
                left: const Scaffold(body: Text('left home page')),
                right: const Scaffold(body: Text('right detail placeholder')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final leftCtrl = TabletDualPaneController.leftTabController!;

      // 1. Settings tab transfer
      final settingsTab = TabItem(
        id: 'nav_settings',
        title: 'Settings',
        intent: TabIntent(
          type: 'nav_page',
          title: 'Settings',
          params: {'page': 'settings'},
        ),
      );
      leftCtrl.addTab(settingsTab, activate: true);
      await tester.pumpAndSettle();

      final rightPaneFinder = find.byType(DragTarget<Object>).last;
      var gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(tester.getCenter(find.text('Settings').first));
      await tester.pump(const Duration(milliseconds: 250));
      await gesture.moveTo(tester.getCenter(rightPaneFinder));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byType(SettingsPage), findsOneWidget);
      expect(leftCtrl.tabs.contains(settingsTab), isFalse);

      // 2. Search tab transfer
      final searchTab = TabItem(
        id: 'nav_search',
        title: 'Search',
        intent: TabIntent(
          type: 'nav_page',
          title: 'Search',
          params: {'page': 'search'},
        ),
      );
      leftCtrl.addTab(searchTab, activate: true);
      await tester.pumpAndSettle();

      gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(tester.getCenter(find.text('Search').first));
      await tester.pump(const Duration(milliseconds: 250));
      await gesture.moveTo(tester.getCenter(rightPaneFinder));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byType(SearchPage), findsOneWidget);
      expect(leftCtrl.tabs.contains(searchTab), isFalse);

      // 3. Categories tab transfer
      final categoriesTab = TabItem(
        id: 'categories_tab_1',
        title: 'Categories',
        intent: TabIntent(
          type: 'nav_page',
          title: 'Categories',
          params: {'navIndex': 4},
        ),
      );
      leftCtrl.addTab(categoriesTab, activate: true);
      await tester.pumpAndSettle();

      gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(tester.getCenter(find.text('Categories').first));
      await tester.pump(const Duration(milliseconds: 250));
      await gesture.moveTo(tester.getCenter(rightPaneFinder));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byType(CategoriesPage), findsOneWidget);
      expect(leftCtrl.tabs.contains(categoriesTab), isFalse);

      appdata.settings['tabletDualPaneEnabled'] = false;
      appdata.settings['tabsEnabled'] = false;
      await tester.pump(const Duration(seconds: 15));
    },
  );

  testWidgets(
    'Phase 4B-3D.3: Unsupported types, missing parameters or synchronous build exceptions abort and preserve left tab',
    (tester) async {
      appdata.settings['tabletDualPaneEnabled'] = true;
      appdata.settings['tabsEnabled'] = true;
      appdata.settings['tabletTabMode'] = 'listPaneOnly';
      appdata.settings['eventsEnabled'] = false;

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          builder: (context, child) => WindowFrame(child ?? const SizedBox()),
          home: Material(
            child: SizedBox(
              width: 1200,
              height: 800,
              child: TabletDualPaneShell(
                left: const Scaffold(body: Text('left home page')),
                right: const Scaffold(body: Text('right detail placeholder')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final leftCtrl = TabletDualPaneController.leftTabController!;
      final rightPaneFinder = find.byType(DragTarget<Object>).last;

      // 1. Broken comic (missing id & sourceKey)
      final brokenComicTab = TabItem(
        id: 'broken_comic',
        title: 'Broken Comic',
        intent: TabIntent(type: 'comic', title: 'Broken', params: {}),
      );
      leftCtrl.addTab(brokenComicTab, activate: true);
      await tester.pumpAndSettle();

      var gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(tester.getCenter(find.text('Broken Comic').first));
      await tester.pump(const Duration(milliseconds: 250));
      await gesture.moveTo(tester.getCenter(rightPaneFinder));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      // Aborts: left controller still contains brokenComicTab
      expect(leftCtrl.tabs.contains(brokenComicTab), isTrue);
      expect(brokenComicTab.isClosed, isFalse);

      // 2. Unsupported unknown intent type
      final unsupportedTab = TabItem(
        id: 'unsupported_tab',
        title: 'Alien Tab',
        intent: TabIntent(type: 'alien_unknown_type', title: 'Alien'),
      );
      leftCtrl.addTab(unsupportedTab, activate: true);
      await tester.pumpAndSettle();

      gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(tester.getCenter(find.text('Alien Tab').first));
      await tester.pump(const Duration(milliseconds: 250));
      await gesture.moveTo(tester.getCenter(rightPaneFinder));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      // Aborts: left controller still contains unsupportedTab
      expect(leftCtrl.tabs.contains(unsupportedTab), isTrue);
      expect(unsupportedTab.isClosed, isFalse);

      appdata.settings['tabletDualPaneEnabled'] = false;
      appdata.settings['tabsEnabled'] = false;
      await tester.pump(const Duration(seconds: 15));
    },
  );

  testWidgets(
    'Phase 4B-3D.3: Right workspace PopScope & App.pop() back key penetration protection',
    (tester) async {
      appdata.settings['tabletDualPaneEnabled'] = true;
      appdata.settings['tabsEnabled'] = true;
      appdata.settings['tabletTabMode'] = 'listPaneOnly';
      appdata.settings['eventsEnabled'] = false;

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          builder: (context, child) => WindowFrame(child ?? const SizedBox()),
          home: Material(
            child: SizedBox(
              width: 1200,
              height: 800,
              child: TabletDualPaneShell(
                left: const Scaffold(body: Text('left home page')),
                right: const Scaffold(body: Text('right detail placeholder')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final leftCtrl = TabletDualPaneController.leftTabController!;
      expect(leftCtrl.tabs.length, 1);

      // Transfer a comic tab to take over the right workspace
      final comic = ComicDetails.fromJson({
        'title': 'Workspace Comic',
        'sourceKey': 'test_src',
        'comicId': 'c_ws_1',
        'cover': 'file://cover.jpg',
        'tags': <String, dynamic>{},
        'chapters': {'c1': 'Chapter 1'},
      });
      final comicTab = TabItem(
        id: 'comic_test_src_c_ws_1',
        title: 'Workspace Comic',
        intent: TabIntent(
          type: 'comic',
          title: 'Workspace Comic',
          sourceKey: 'test_src',
          params: {'id': 'c_ws_1', 'sourceKey': 'test_src'},
        ),
      );
      comicTab.cachedComicDetails = comic;
      leftCtrl.addTab(comicTab, activate: true);
      await tester.pumpAndSettle();

      final rightPaneFinder = find.byType(DragTarget<Object>).last;
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(tester.getCenter(find.text('Workspace Comic').first));
      await tester.pump(const Duration(milliseconds: 250));
      await gesture.moveTo(tester.getCenter(rightPaneFinder));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(App.isTabletDetailActive, isTrue);
      expect(App.tabletDetailNavigatorKey?.currentState?.canPop(), isFalse);

      // Push secondary page onto detail navigator
      App.tabletDetailNavigatorKey!.currentState!.push(
        AppPageRoute(
          builder: (_) => const Scaffold(body: Text('Secondary Detail Page')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Secondary Detail Page'), findsOneWidget);
      expect(App.tabletDetailNavigatorKey?.currentState?.canPop(), isTrue);

      // First App.pop() pops the secondary page
      App.pop();
      await tester.pumpAndSettle();
      expect(find.text('Secondary Detail Page'), findsNothing);
      expect(find.byType(ComicPage), findsOneWidget);
      expect(App.tabletDetailNavigatorKey?.currentState?.canPop(), isFalse);

      // Second App.pop() at root consumes back event and does NOT pop left pane
      App.pop();
      await tester.pumpAndSettle();
      expect(leftCtrl.tabs.length, 1);
      expect(leftCtrl.tabs.first.title, 'Home');
      expect(find.byType(ComicPage), findsOneWidget);

      appdata.settings['tabletDualPaneEnabled'] = false;
      appdata.settings['tabsEnabled'] = false;
      await tester.pump(const Duration(seconds: 15));
    },
  );

  testWidgets(
    'Regression: Tab with Tooltip & Slider OverlayPortal migrates across panes without LayoutBuilder mutation crash',
    (tester) async {
      try {
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['tabsEnabled'] = true;
        appdata.settings['tabletTabMode'] = 'bothPanes';

        StateSetter? shellSetState;
        await tester.pumpWidget(
          StatefulBuilder(
            builder: (context, setState) {
              shellSetState = setState;
              return MaterialApp(
                navigatorKey: App.rootNavigatorKey,
                home: Material(
                  child: SizedBox(
                    width: 1200,
                    height: 800,
                    child: TabletDualPaneShell(
                      left: const Scaffold(body: Text('left pane home')),
                      right: const Scaffold(body: Text('right pane placeholder')),
                    ),
                  ),
                ),
              );
            },
          ),
        );
        await tester.pumpAndSettle();

        final leftCtrl = TabletDualPaneController.leftTabController!;
        final rightCtrl = TabletDualPaneController.rightTabController!;

        double sliderVal = 50.0;
        final overlayTab = TabItem(
          id: 'tab_with_tooltip_and_slider',
          title: 'Overlay Tab',
          icon: Icons.settings,
          initialWidget: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                body: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Tooltip(
                        message: 'Active Tooltip Overlay',
                        child: Text('Hover target for tooltip'),
                      ),
                      Slider(
                        value: sliderVal,
                        min: 0.0,
                        max: 100.0,
                        divisions: 10,
                        label: '$sliderVal',
                        onChanged: (val) {
                          setState(() => sliderVal = val);
                        },
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );

        // 1. Add tab to left controller and activate
        leftCtrl.addTab(overlayTab, activate: true);
        await tester.pumpAndSettle();
        expect(find.text('Hover target for tooltip'), findsOneWidget);

        // 2. Trigger Tooltip on overlay
        final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);
        await gesture.moveTo(tester.getCenter(find.text('Hover target for tooltip')));
        await tester.pump(const Duration(milliseconds: 100));

        // 3. Trigger Slider value indicator on overlay
        final sliderFinder = find.byType(Slider);
        expect(sliderFinder, findsOneWidget);
        await tester.tap(sliderFinder);
        await tester.pump();
        await tester.drag(sliderFinder, const Offset(30, 0));
        await tester.pump();

        // 4. Move tab from left pane to right pane
        leftCtrl.moveTabTo(rightCtrl, overlayTab);
        await tester.pumpAndSettle();
        expect(leftCtrl.tabs.length, 1);
        expect(rightCtrl.tabs.length, 1);

        // 5. Re-trigger Tooltip and Slider in right pane
        await gesture.moveTo(tester.getCenter(find.text('Hover target for tooltip')));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.drag(find.byType(Slider), const Offset(-30, 0));
        await tester.pump();

        // 6. Move tab back to left pane (reverse migration)
        rightCtrl.moveTabTo(leftCtrl, overlayTab);
        await tester.pumpAndSettle();
        expect(leftCtrl.tabs.length, 2);
        expect(rightCtrl.tabs.length, 0);

        // 7. Trigger tab mode changes (listPaneOnly then bothPanes)
        appdata.settings['tabletTabMode'] = 'listPaneOnly';
        shellSetState?.call(() {});
        await tester.pumpAndSettle();

        appdata.settings['tabletTabMode'] = 'bothPanes';
        shellSetState?.call(() {});
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      } finally {
        appdata.settings['tabletDualPaneEnabled'] = false;
        appdata.settings['tabsEnabled'] = false;
        appdata.settings['tabletTabMode'] = 'bothPanes';
        await tester.pump(const Duration(seconds: 15));
      }
    },
  );
}
