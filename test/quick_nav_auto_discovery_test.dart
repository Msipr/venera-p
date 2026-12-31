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
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/utils/translations.dart';

Widget _buildTestApp({
  required Widget child,
  Size size = const Size(1200, 800),
  NaviObserver? observer,
  GlobalKey<NavigatorState>? paneNavigatorKey,
  List<PaneItemEntry>? paneItems,
  List<PaneActionEntry>? paneActions,
}) {
  return MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: size.width,
        height: size.height,
        child: NaviPane(
          paneItems: paneItems ??
              [
                PaneItemEntry(
                  label: 'Home',
                  icon: Icons.home_outlined,
                  activeIcon: Icons.home,
                ),
              ],
          paneActions: paneActions ?? const [],
          pageBuilder: (_) => child,
          observer: observer ?? NaviObserver(),
          navigatorKey: paneNavigatorKey ?? GlobalKey<NavigatorState>(),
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
    tempDir = await Directory.systemTemp.createTemp('quick_nav_auto_test_');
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
    appdata.settings['tabletDualPaneEnabled'] = false;
    appdata.settings['quickNavReaderPagingEnabled'] = true;
    QuickNavController.instance.resetForTest();
  });

  testWidgets(
    '1. Plain vertical ListView with zero registration: click down scrolls 1 screen, up returns',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ListView.builder(
              itemCount: 100,
              itemBuilder: (context, index) {
                return SizedBox(
                  height: 100,
                  child: Text('AutoItem $index'),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final firstItem = find.text('AutoItem 0');
      expect(firstItem, findsOneWidget);
      expect(tester.getTopLeft(firstItem).dy, greaterThanOrEqualTo(0.0));

      final downButton = find.byKey(const ValueKey('quick-nav-down'));
      final upButton = find.byKey(const ValueKey('quick-nav-up'));
      expect(downButton, findsOneWidget);
      expect(upButton, findsOneWidget);

      // Verify button is enabled and tap down
      expect(QuickNavController.instance.canScrollCurrent, isTrue);
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      // AutoItem 0 should have scrolled out of the top of the viewport
      final isOffscreen = firstItem.evaluate().isEmpty ||
          tester.getBottomLeft(firstItem).dy <= 0;
      expect(isOffscreen, isTrue, reason: 'AutoItem 0 should have scrolled past top');

      // Tap up returns
      await tester.tap(upButton);
      await tester.pumpAndSettle();

      expect(find.text('AutoItem 0'), findsOneWidget);
      expect(tester.getTopLeft(find.text('AutoItem 0')).dy, greaterThanOrEqualTo(0.0));
    },
  );

  testWidgets(
    '2. Two vertical scroll containers in same pane: selects hovered/targeted one',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final sideController = ScrollController();
      final mainController = ScrollController();

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.single,
            child: Row(
              children: [
                SizedBox(
                  width: 200,
                  child: ListView.builder(
                    controller: sideController,
                    itemCount: 100,
                    itemBuilder: (context, index) => SizedBox(
                      height: 80,
                      child: Text('Side $index'),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    controller: mainController,
                    itemCount: 100,
                    itemBuilder: (context, index) => SizedBox(
                      height: 80,
                      child: Text('Main $index'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final downButton = find.byKey(const ValueKey('quick-nav-down'));

      // Initially, main list builds after side list (or has larger width), so main list is active
      expect(mainController.offset, equals(0.0));
      expect(sideController.offset, equals(0.0));

      // Move hover pointer over side list
      final sideCenter = tester.getCenter(find.text('Side 1'));
      final hoverSide = PointerHoverEvent(position: sideCenter);
      await tester.sendEventToBinding(hoverSide);
      await tester.pump();

      // Tapping down should now scroll side list
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      expect(sideController.offset, greaterThan(0.0));
      expect(mainController.offset, equals(0.0));

      // Now move hover pointer over main list
      final mainCenter = tester.getCenter(find.text('Main 1'));
      final hoverMain = PointerHoverEvent(position: mainCenter);
      await tester.sendEventToBinding(hoverMain);
      await tester.pump();

      // Tapping down should scroll main list
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      expect(mainController.offset, greaterThan(0.0));
    },
  );

  testWidgets(
    '3. Horizontal scroll container cannot be selected by auto-discovery',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.single,
            child: Column(
              children: [
                SizedBox(
                  height: 100,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: 50,
                    itemBuilder: (context, index) => SizedBox(
                      width: 120,
                      child: Text('Horiz $index'),
                    ),
                  ),
                ),
                const Expanded(
                  child: Center(child: Text('Non-scrollable content')),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Buttons must be disabled because no vertical scrollable exists
      expect(QuickNavController.instance.canScrollCurrent, isFalse);
    },
  );

  testWidgets(
    '4. Multiline text field (EditableText) scrollable is ignored by auto-discovery',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final textController = TextEditingController(
        text: List.generate(50, (i) => 'Line $i of multiline text').join('\n'),
      );

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.single,
            child: Center(
              child: SizedBox(
                width: 300,
                height: 200,
                child: TextField(
                  controller: textController,
                  maxLines: null,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The internal Scrollable inside TextField should be ignored
      expect(QuickNavController.instance.canScrollCurrent, isFalse);
    },
  );

  testWidgets(
    '5. Ordinary list in suspended/inactive tab cannot be selected',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tab1 = TabItem(
        id: 'tab1',
        title: 'Tab 1 (Empty)',
        initialWidget: const Center(child: Text('Empty Tab 1')),
      );

      final tab2 = TabItem(
        id: 'tab2',
        title: 'Tab 2 (Long List)',
        initialWidget: ListView.builder(
          itemCount: 100,
          itemBuilder: (context, index) => SizedBox(
            height: 100,
            child: Text('Tab2Item $index'),
          ),
        ),
      );

      final tabController = TabPaneController(
        name: 'test_tabs',
        initialTabs: [tab1, tab2],
      );

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.single,
            child: TabPaneWidget(
              controller: tabController,
              allowCrossPaneDrag: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tab 1 is active (empty), Tab 2 is inactive (suspended). Buttons should be disabled!
      expect(QuickNavController.instance.canScrollCurrent, isFalse);

      // Now switch active tab to Tab 2
      tabController.selectTab(1);
      await tester.pumpAndSettle();

      // Tab 2 is now active, buttons should become enabled!
      expect(QuickNavController.instance.canScrollCurrent, isTrue);

      final downButton = find.byKey(const ValueKey('quick-nav-down'));
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      // Verify Tab2Item 0 moved out of view
      final isItem0Offscreen = find.text('Tab2Item 0').evaluate().isEmpty ||
          tester.getBottomLeft(find.text('Tab2Item 0')).dy <= 0;
      expect(isItem0Offscreen, isTrue);
    },
  );

  testWidgets(
    '6. Dialog popped on top covers page: buttons disabled; closing dialog restores',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      late BuildContext pageContext;

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.single,
            child: Builder(
              builder: (context) {
                pageContext = context;
                return ListView.builder(
                  itemCount: 100,
                  itemBuilder: (context, index) => SizedBox(
                    height: 100,
                    child: Text('DialogUnderItem $index'),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(QuickNavController.instance.canScrollCurrent, isTrue);

      // Show modal dialog covering the page
      showDialog(
        context: pageContext,
        useRootNavigator: false,
        builder: (ctx) => const AlertDialog(
          title: Text('Test Dialog'),
          content: Text('Dialog Content'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Test Dialog'), findsOneWidget);

      // With dialog on top, page route is no longer current -> buttons disabled
      expect(QuickNavController.instance.canScrollCurrent, isFalse);

      // Dismiss dialog
      Navigator.of(pageContext).pop();
      await tester.pumpAndSettle();

      expect(find.text('Test Dialog'), findsNothing);

      // Buttons restored
      expect(QuickNavController.instance.canScrollCurrent, isTrue);
    },
  );

  testWidgets(
    '7. Page popped: clicking button does not crash or scroll destroyed list',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final subNavKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.single,
            child: Navigator(
              key: subNavKey,
              observers: [NaviObserver()],
              onGenerateRoute: (settings) => MaterialPageRoute(
                builder: (ctx) => const Scaffold(
                  body: Center(child: Text('Base Page')),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(QuickNavController.instance.canScrollCurrent, isFalse);

      // Push subpage with scrollable list
      subNavKey.currentState!.push(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            body: ListView.builder(
              itemCount: 100,
              itemBuilder: (c, i) => SizedBox(
                height: 100,
                child: Text('PushItem $i'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('PushItem 0'), findsOneWidget);
      expect(QuickNavController.instance.canScrollCurrent, isTrue);

      // Pop subpage
      subNavKey.currentState!.pop();
      await tester.pumpAndSettle();

      expect(find.text('PushItem 0'), findsNothing);
      expect(QuickNavController.instance.canScrollCurrent, isFalse);

      // Triggering scrollCurrent when candidate is disposed should not crash
      QuickNavController.instance.scrollCurrent(QuickNavScrollDirection.down);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    '8. Reading mode disables auto-discovery',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ListView.builder(
              itemCount: 100,
              itemBuilder: (context, index) => SizedBox(
                height: 100,
                child: Text('ModeItem $index'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // In browse mode, auto-discovery is active
      expect(QuickNavController.instance.mode, equals(QuickNavMode.browse));
      expect(QuickNavController.instance.canScrollCurrent, isTrue);

      // Switch to reading mode
      QuickNavController.instance.setMode(QuickNavMode.reading);
      await tester.pumpAndSettle();

      // In reading mode, auto-discovery returns no candidate
      expect(QuickNavController.instance.canScrollCurrent, isFalse);

      // Switch back to browse mode
      QuickNavController.instance.setMode(QuickNavMode.browse);
      await tester.pumpAndSettle();

      expect(QuickNavController.instance.canScrollCurrent, isTrue);
    },
  );

  testWidgets(
    '9. EventsPage minimal stand-in: horizontal filter ignored, vertical ListView scrolls and loads next',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Minimal structural stand-in for EventsPage (EventsPageStandIn):
      // - Outer Column
      // - Top: horizontal filter ListView.separated
      // - Bottom: Expanded vertical ListView.builder with ScrollController and pagination
      int loadedBatches = 1;
      final controller = ScrollController();
      final items = List.generate(30, (i) => 'Event $i');

      controller.addListener(() {
        if (controller.position.pixels >=
            controller.position.maxScrollExtent - 200) {
          if (loadedBatches == 1) {
            loadedBatches = 2;
            items.addAll(List.generate(30, (i) => 'Event ${30 + i}'));
          }
        }
      });

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.single,
            child: Column(
              children: [
                SizedBox(
                  height: 52,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: 10,
                    itemBuilder: (ctx, idx) => Chip(label: Text('Filter $idx')),
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    controller: controller,
                    itemCount: items.length,
                    itemBuilder: (ctx, idx) => SizedBox(
                      height: 120,
                      child: Text(items[idx]),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Event 0'), findsOneWidget);
      expect(QuickNavController.instance.canScrollCurrent, isTrue);

      final downButton = find.byKey(const ValueKey('quick-nav-down'));
      final upButton = find.byKey(const ValueKey('quick-nav-up'));

      // Tap Down: Vertical list moves down by 1 screen, Event 0 scrolls off top
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      final isEvent0Offscreen = find.text('Event 0').evaluate().isEmpty ||
          tester.getBottomLeft(find.text('Event 0')).dy <= 0;
      expect(isEvent0Offscreen, isTrue, reason: 'Event 0 should have scrolled off top');

      // Tap Up: Returns to view
      await tester.tap(upButton);
      await tester.pumpAndSettle();

      expect(find.text('Event 0'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Event 0')).dy, greaterThanOrEqualTo(0.0));
    },
  );

  testWidgets(
    '10. Tablet settings layout: master list on left and detail on right disambiguation',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final masterController = ScrollController();
      final detailController = ScrollController();

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.single,
            child: Row(
              children: [
                // Left settings master menu
                SizedBox(
                  width: 260,
                  child: ListView.builder(
                    controller: masterController,
                    itemCount: 50,
                    itemBuilder: (ctx, i) => SizedBox(
                      height: 60,
                      child: Text('SettingsMenu $i'),
                    ),
                  ),
                ),
                // Right settings detail
                Expanded(
                  child: SmoothCustomScrollView(
                    controller: detailController,
                    slivers: [
                      SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (ctx, i) => SizedBox(
                            height: 80,
                            child: Text('SettingsDetail $i'),
                          ),
                          childCount: 50,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final downButton = find.byKey(const ValueKey('quick-nav-down'));

      // Default (no hover): detail list on right has larger viewport (width ~940 vs 260) and builds after master
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      expect(detailController.offset, greaterThan(0.0));
      expect(masterController.offset, equals(0.0));

      // Now hover over left master menu
      final masterCenter = tester.getCenter(find.text('SettingsMenu 1'));
      await tester.sendEventToBinding(PointerHoverEvent(position: masterCenter));
      await tester.pump();

      // Tap down should now scroll master menu
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      expect(masterController.offset, greaterThan(0.0));
    },
  );

  testWidgets(
    '11. Exclusion: vertical PageView and QuickNavExclude list in pane are not auto-discovered, click down does nothing',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final pageController = PageController();
      final readerController = ScrollController();

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.single,
            child: Column(
              children: [
                Expanded(
                  child: PageView.builder(
                    scrollDirection: Axis.vertical,
                    controller: pageController,
                    itemCount: 10,
                    itemBuilder: (ctx, i) => SizedBox(
                      height: 400,
                      child: Text('PageView Item $i'),
                    ),
                  ),
                ),
                Expanded(
                  child: QuickNavExclude(
                    child: ListView.builder(
                      controller: readerController,
                      itemCount: 50,
                      itemBuilder: (ctx, i) => SizedBox(
                        height: 80,
                        child: Text('Reader Item $i'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(QuickNavController.instance.canScrollCurrent, isFalse);

      final downButton = find.byKey(const ValueKey('quick-nav-down'));
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      expect(pageController.offset, equals(0.0));
      expect(readerController.offset, equals(0.0));
    },
  );

  testWidgets(
    '12. Nested Navigator: detail page pushed over list page in pane Navigator, down button only scrolls detail page',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final listController = ScrollController();
      final detailController = ScrollController();
      final innerNavKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.single,
            child: Navigator(
              key: innerNavKey,
              onGenerateRoute: (settings) {
                if (settings.name == '/detail') {
                  return MaterialPageRoute(
                    builder: (_) => ListView.builder(
                      controller: detailController,
                      itemCount: 50,
                      itemBuilder: (ctx, i) => SizedBox(
                        height: 80,
                        child: Text('DetailItem $i'),
                      ),
                    ),
                  );
                }
                return MaterialPageRoute(
                  builder: (_) => ListView.builder(
                    controller: listController,
                    itemCount: 50,
                    itemBuilder: (ctx, i) => SizedBox(
                      height: 80,
                      child: Text('ListItem $i'),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final downButton = find.byKey(const ValueKey('quick-nav-down'));

      // Push detail page over list page
      innerNavKey.currentState!.pushNamed('/detail');
      await tester.pumpAndSettle();

      // Down button should now scroll detail page
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      expect(detailController.offset, greaterThan(0.0));
      expect(listController.offset, equals(0.0));

      // Pop detail page back to list page
      innerNavKey.currentState!.pop();
      await tester.pumpAndSettle();

      // Down button should now scroll the base list page
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      expect(listController.offset, greaterThan(0.0));
    },
  );

  testWidgets(
    '13. Dual pane target persistence: hover or touch on right pane persists when cursor moves to sidebar to click button',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['tabletDualPaneEnabled'] = true;

      final leftController = ScrollController();
      final rightController = ScrollController();

      await tester.pumpWidget(
        _buildTestApp(
          child: Row(
            children: [
              Expanded(
                child: PaneScope(
                  pane: QuickNavPane.left,
                  child: ListView.builder(
                    controller: leftController,
                    itemCount: 50,
                    itemBuilder: (ctx, i) => SizedBox(
                      height: 80,
                      child: Text('LeftItem $i'),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: PaneScope(
                  pane: QuickNavPane.right,
                  child: ListView.builder(
                    controller: rightController,
                    itemCount: 50,
                    itemBuilder: (ctx, i) => SizedBox(
                      height: 80,
                      child: Text('RightItem $i'),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final downButton = find.byKey(const ValueKey('quick-nav-down'));

      // Scenario 1: Hover over right pane
      final rightCenter = tester.getCenter(find.text('RightItem 2'));
      await tester.sendEventToBinding(PointerHoverEvent(position: rightCenter));
      await tester.pump();

      expect(QuickNavController.instance.activePane, equals(QuickNavPane.right));

      // Move cursor to sidebar and tap down button
      final downButtonCenter = tester.getCenter(downButton);
      await tester.sendEventToBinding(PointerHoverEvent(position: downButtonCenter));
      await tester.pump();

      // Active pane should still be right
      expect(QuickNavController.instance.activePane, equals(QuickNavPane.right));

      await tester.tap(downButton);
      await tester.pumpAndSettle();

      expect(rightController.offset, greaterThan(0.0));
      expect(leftController.offset, equals(0.0));

      // Reset offsets
      rightController.jumpTo(0.0);
      leftController.jumpTo(0.0);
      QuickNavController.instance.setActivePane(QuickNavPane.left);
      await tester.pumpAndSettle();

      // Scenario 2: Touch event on right pane
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('RightItem 2')),
        kind: PointerDeviceKind.touch,
      );
      await gesture.up();
      await tester.pump();

      expect(QuickNavController.instance.activePane, equals(QuickNavPane.right));

      // Tap down button on sidebar
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      expect(rightController.offset, greaterThan(0.0));
      expect(leftController.offset, equals(0.0));
    },
  );

  testWidgets(
    '14. Low window height (400px): sidebar does not overflow',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(1200, 400),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('quick-nav-down')), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-nav-up')), findsOneWidget);
    },
  );

  testWidgets(
    '15. Comic list loading next page: canScroll=false prevents fallback to auto-discovery',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = ScrollController();

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ListView.builder(
              controller: controller,
              itemCount: 50,
              itemBuilder: (ctx, i) => SizedBox(
                height: 80,
                child: Text('Item $i'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Explicitly register a comic list target currently loading (canScroll = false)
      bool explicitScrolled = false;
      QuickNavController.instance.register(
        QuickNavPane.single,
        'mock_comic_list',
        (dir) => explicitScrolled = true,
        canScroll: () => false,
      );
      await tester.pumpAndSettle();

      expect(QuickNavController.instance.canScrollCurrent, isFalse);

      // Attempt to trigger down scroll
      QuickNavController.instance.scrollCurrent(QuickNavScrollDirection.down);
      await tester.pumpAndSettle();

      // Neither the explicit target nor the underlying auto candidate should scroll
      expect(explicitScrolled, isFalse);
      expect(controller.offset, equals(0.0));
    },
  );

  testWidgets(
    '16. PaneScope pointer listener does not intercept clicks or drag gestures',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      int clickCount = 0;
      bool dragAccepted = false;

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.single,
            child: Column(
              children: [
                ElevatedButton(
                  onPressed: () => clickCount++,
                  child: const Text('TestClick'),
                ),
                const SizedBox(height: 20),
                Draggable<String>(
                  data: 'cardData',
                  feedback: const Material(child: Text('DraggingCard')),
                  child: const Text('DragSource'),
                ),
                const SizedBox(height: 20),
                DragTarget<String>(
                  onAcceptWithDetails: (details) {
                    if (details.data == 'cardData') {
                      dragAccepted = true;
                    }
                  },
                  builder: (ctx, candidateData, rejectedData) =>
                      const Text('DropTarget'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Click button
      await tester.tap(find.text('TestClick'));
      await tester.pumpAndSettle();
      expect(clickCount, equals(1));

      // 2. Drag card to target
      final dragSource = tester.getCenter(find.text('DragSource'));
      final dropTarget = tester.getCenter(find.text('DropTarget'));
      final gesture = await tester.startGesture(dragSource);
      await tester.pump(kLongPressTimeout);
      await gesture.moveTo(dropTarget);
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(dragAccepted, isTrue);
    },
  );

  testWidgets(
    '17. Sidebar quick nav buttons do not steal keyboard focus',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = ScrollController();
      final focusNode = FocusNode();
      int escCount = 0;

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.single,
            child: Focus(
              focusNode: focusNode,
              autofocus: true,
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  escCount++;
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: ListView.builder(
                controller: controller,
                itemCount: 50,
                itemBuilder: (ctx, i) => SizedBox(
                  height: 80,
                  child: Text('FocusItem $i'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      focusNode.requestFocus();
      await tester.pump();
      expect(focusNode.hasFocus, isTrue);

      final downButton = find.byKey(const ValueKey('quick-nav-down'));

      // Tap down button on sidebar
      await tester.tap(downButton);
      await tester.pumpAndSettle();

      // Focus remains on the page component
      expect(focusNode.hasFocus, isTrue);

      // Sending Escape key triggers page's handler
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(escCount, equals(1));
    },
  );

  testWidgets(
    '18. Scroll notifications bubble up through PaneScope without being intercepted',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = ScrollController();
      int notificationsReceivedAbove = 0;

      await tester.pumpWidget(
        _buildTestApp(
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              notificationsReceivedAbove++;
              return false;
            },
            child: PaneScope(
              pane: QuickNavPane.single,
              child: ListView.builder(
                controller: controller,
                itemCount: 50,
                itemBuilder: (ctx, i) => SizedBox(
                  height: 80,
                  child: Text('BubbleItem $i'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Drag list to produce scroll notifications
      await tester.drag(find.text('BubbleItem 0'), const Offset(0, -100));
      await tester.pump();

      expect(notificationsReceivedAbove, greaterThan(0));
    },
  );

  testWidgets(
    '19. Continuous scrolling does not repeatedly fire notifyListeners',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = ScrollController();
      int notifyCount = 0;
      void listener() => notifyCount++;
      QuickNavController.instance.addListener(listener);
      addTearDown(() => QuickNavController.instance.removeListener(listener));

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ListView.builder(
              controller: controller,
              itemCount: 100,
              itemBuilder: (ctx, i) => SizedBox(
                height: 80,
                child: Text('ContinuousItem $i'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      QuickNavController.instance.setActivePane(QuickNavPane.single);
      await tester.pump();

      final baselineCount = notifyCount;

      // Repeated continuous drags within middle extent
      await tester.drag(find.byType(ListView), const Offset(0, -30));
      await tester.pump();
      await tester.drag(find.byType(ListView), const Offset(0, -30));
      await tester.pump();
      await tester.drag(find.byType(ListView), const Offset(0, -30));
      await tester.pump();

      // Neither candidate nor canScroll changed, so no repeated notifyListeners
      expect(notifyCount, equals(baselineCount));
    },
  );

  testWidgets(
    '20. Disabled quickNavEnabled setting completely bypasses PaneScope listeners',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavEnabled'] = false;
      final controller = ScrollController();

      await tester.pumpWidget(
        _buildTestApp(
          child: PaneScope(
            pane: QuickNavPane.left,
            child: ListView.builder(
              controller: controller,
              itemCount: 50,
              itemBuilder: (ctx, i) => SizedBox(
                height: 80,
                child: Text('DisabledItem $i'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Auto candidate was not recorded
      expect(QuickNavController.instance.canScroll(QuickNavPane.left), isFalse);

      // Hover over pane does not update activePane
      QuickNavController.instance.setActivePane(QuickNavPane.right);
      final center = tester.getCenter(find.text('DisabledItem 2'));
      await tester.sendEventToBinding(PointerHoverEvent(position: center));
      await tester.pump();

      expect(QuickNavController.instance.activePane, equals(QuickNavPane.right));
    },
  );

  testWidgets(
    '21. Flexible slot sidebar layout at 900px, 600px, 500px, 400px: zero IntrinsicHeight, zero overflow, positions match original',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final homeItem = PaneItemEntry(
        label: 'Home',
        icon: Icons.home_outlined,
        activeIcon: Icons.home,
      );
      final exploreItem = PaneItemEntry(
        label: 'Explore',
        icon: Icons.explore_outlined,
        activeIcon: Icons.explore,
      );
      final settingsAction = PaneActionEntry(
        label: 'Settings',
        icon: Icons.settings_outlined,
        onTap: () {},
      );

      // 1. Verify 900px height with quickNavEnabled = true
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      appdata.settings['quickNavEnabled'] = true;

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(1200, 900),
          paneItems: [homeItem, exploreItem],
          paneActions: [settingsAction],
          child: const SizedBox.expand(),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(IntrinsicHeight), findsNothing);

      // Measure positions and sizes with buttons enabled
      final item0 = find.byKey(const ValueKey('navi-side-0'));
      expect(item0, findsOneWidget);
      final item0TopLeft = tester.getTopLeft(item0);
      final item0Size = tester.getSize(item0);
      final initialItem0Y = item0TopLeft.dy;
      expect(initialItem0Y, inInclusiveRange(100.0, 110.0));
      expect(item0Size.height, equals(46.0));
      expect(item0Size.width, equals(47.0));

      final item1 = find.byKey(const ValueKey('navi-side-1'));
      expect(item1, findsOneWidget);
      final item1TopLeft = tester.getTopLeft(item1);
      final item1Size = tester.getSize(item1);
      final initialItem1Y = item1TopLeft.dy;
      expect(initialItem1Y - initialItem0Y, equals(46.0));
      expect(item1Size.height, equals(46.0));
      expect(item1Size.width, equals(47.0));

      final action0 = find.byKey(const ValueKey(2));
      expect(action0, findsOneWidget);
      final action0TopLeft = tester.getTopLeft(action0);
      final action0Size = tester.getSize(action0);
      final initialAction0Y = action0TopLeft.dy;
      expect(action0Size.height, equals(46.0));
      expect(action0Size.width, equals(47.0));

      final downButton = find.byKey(const ValueKey('quick-nav-down'));
      expect(downButton, findsOneWidget);
      expect(tester.getSize(downButton).height, equals(42.0));

      // 2. Verify with quickNavEnabled = false (exact original Spacer structure)
      appdata.settings['quickNavEnabled'] = false;
      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(1200, 900),
          paneItems: [homeItem, exploreItem],
          paneActions: [settingsAction],
          child: const SizedBox.expand(),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(Spacer), findsOneWidget);
      expect(find.byType(SingleChildScrollView), findsNothing);
      expect(find.byType(IntrinsicHeight), findsNothing);

      // Positions without quickNav are completely identical
      expect(tester.getTopLeft(item0).dy, equals(initialItem0Y));
      expect(tester.getSize(item0).height, equals(46.0));
      expect(tester.getTopLeft(item1).dy, equals(initialItem1Y));
      expect(tester.getSize(item1).height, equals(46.0));
      expect(tester.getTopLeft(action0).dy, equals(initialAction0Y));
      expect(tester.getSize(action0).height, equals(46.0));

      // 3. Test 600px, 500px, 400px heights with quickNavEnabled = true: zero overflow errors
      appdata.settings['quickNavEnabled'] = true;
      for (final h in [600.0, 500.0, 400.0]) {
        tester.view.physicalSize = Size(1200, h);
        await tester.pumpWidget(
          _buildTestApp(
            size: Size(1200, h),
            paneItems: [homeItem, exploreItem],
            paneActions: [settingsAction],
            child: const SizedBox.expand(),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: 'Failed at height $h');
        expect(find.byKey(const ValueKey('quick-nav-down')), findsOneWidget,
            reason: 'quick-nav-down not found at height $h');
        expect(find.byType(IntrinsicHeight), findsNothing,
            reason: 'IntrinsicHeight should never be present at height $h');
      }
    },
  );

  group('Stage 2A: Reader Paging and Pane Switch', () {
    testWidgets(
      '22. Active pane with foreground reader invokes toNextPage on down, toPrevPage on up, and exit on 3rd button',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        int nextCount = 0;
        int prevCount = 0;
        int exitCount = 0;

        await tester.pumpWidget(
          _buildTestApp(
            child: PaneScope(
              pane: QuickNavPane.left,
              child: MockReaderWidget(
                onNextPage: () => nextCount++,
                onPrevPage: () => prevCount++,
                onExit: () => exitCount++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final upButton = find.byKey(const ValueKey('quick-nav-up'));
        final downButton = find.byKey(const ValueKey('quick-nav-down'));
        final readButton = find.byKey(const ValueKey('quick-nav-read'));

        expect(find.byIcon(Icons.skip_previous), findsOneWidget);
        expect(find.byIcon(Icons.skip_next), findsOneWidget);
        expect(find.byIcon(Icons.close), findsOneWidget);

        // Click down -> next page
        await tester.tap(downButton);
        await tester.pumpAndSettle();
        expect(nextCount, equals(1));
        expect(prevCount, equals(0));

        // Click up -> prev page
        await tester.tap(upButton);
        await tester.pumpAndSettle();
        expect(nextCount, equals(1));
        expect(prevCount, equals(1));

        // Click 3rd button -> exit
        await tester.tap(readButton);
        await tester.pumpAndSettle();
        expect(exitCount, equals(1));
      },
    );

    testWidgets(
      '23. Background Tab reader is ignored; buttons target active visible tab page',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = ScrollController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildTestApp(
            child: PaneScope(
              pane: QuickNavPane.left,
              child: Stack(
                children: [
                  // Tab 0: Active visible tab with scrollable list
                  TickerMode(
                    enabled: true,
                    child: ListView.builder(
                      controller: controller,
                      itemCount: 100,
                      itemBuilder: (context, index) => SizedBox(
                        height: 50,
                        child: Text('Item $index'),
                      ),
                    ),
                  ),
                  // Tab 1: Background tab with MockReaderWidget
                  TickerMode(
                    enabled: false,
                    child: MockReaderWidget(),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Buttons must be in scroll mode, not reader mode
        expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
        expect(find.byIcon(Icons.keyboard_arrow_up), findsOneWidget);
        expect(find.byIcon(Icons.auto_stories), findsOneWidget);

        expect(controller.offset, equals(0.0));
        await tester.tap(find.byKey(const ValueKey('quick-nav-down')));
        await tester.pumpAndSettle();

        expect(controller.offset, greaterThan(0.0));
      },
    );

    testWidgets(
      '24. Reader without PaneScope does not register',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          _buildTestApp(
            // No PaneScope wrapper (simulating root navigator full-screen reader)
            child: const MockReaderWidget(),
          ),
        );
        await tester.pumpAndSettle();

        expect(QuickNavController.instance.getValidReaderTarget(), isNull);
        final res = QuickNavController.instance.resolve();
        expect(res.actionType, equals(QuickNavActionType.none));
      },
    );

    testWidgets(
      '25. Reader paging setting disabled (quickNavReaderPagingEnabled = false) routes to other pane or disables',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['quickNavReaderPagingEnabled'] = false;
        QuickNavController.instance.setActivePane(QuickNavPane.left);

        final rightController = ScrollController();
        addTearDown(rightController.dispose);

        await tester.pumpWidget(
          _buildTestApp(
            child: Row(
              children: [
                Expanded(
                  child: PaneScope(
                    pane: QuickNavPane.left,
                    child: const MockReaderWidget(),
                  ),
                ),
                Expanded(
                  child: PaneScope(
                    pane: QuickNavPane.right,
                    child: ListView.builder(
                      controller: rightController,
                      itemCount: 100,
                      itemBuilder: (context, index) => SizedBox(
                        height: 50,
                        child: Text('Right Item $index'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Active pane is left (has reader), but setting is disabled.
        // It routes to right pane's scrollable!
        expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
        expect(rightController.offset, equals(0.0));

        await tester.tap(find.byKey(const ValueKey('quick-nav-down')));
        await tester.pumpAndSettle();
        expect(rightController.offset, greaterThan(0.0));

        // When other pane also has no scrollable: buttons are disabled
        QuickNavController.instance.resetForTest();
        appdata.settings['tabletDualPaneEnabled'] = true;
        appdata.settings['quickNavReaderPagingEnabled'] = false;
        QuickNavController.instance.setActivePane(QuickNavPane.left);

        await tester.pumpWidget(
          _buildTestApp(
            child: Row(
              children: [
                Expanded(
                  child: PaneScope(
                    pane: QuickNavPane.left,
                    child: const MockReaderWidget(),
                  ),
                ),
                Expanded(
                  child: PaneScope(
                    pane: QuickNavPane.right,
                    child: const SizedBox.expand(),
                  ),
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        final res = QuickNavController.instance.resolve();
        expect(res.actionType, equals(QuickNavActionType.none));
        expect(res.canUp, isFalse);
        expect(res.canDown, isFalse);
      },
    );

    testWidgets(
      '26. Reader exit unregisters handle, closes tab, and restores scroll mode',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = ScrollController();
        addTearDown(controller.dispose);

        bool showReader = true;

        await tester.pumpWidget(
          _buildTestApp(
            child: StatefulBuilder(
              builder: (context, setState) {
                return PaneScope(
                  pane: QuickNavPane.left,
                  child: showReader
                      ? MockReaderWidget(
                          onExit: () {
                            setState(() => showReader = false);
                          },
                        )
                      : ListView.builder(
                          controller: controller,
                          itemCount: 100,
                          itemBuilder: (context, index) => SizedBox(
                            height: 50,
                            child: Text('Underlying Item $index'),
                          ),
                        ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // While reader is shown: reader mode
        expect(find.byIcon(Icons.close), findsOneWidget);
        expect(find.byIcon(Icons.skip_next), findsOneWidget);

        // Click exit button
        await tester.tap(find.byKey(const ValueKey('quick-nav-read')));
        await tester.pumpAndSettle();

        // Reader is now removed, buttons return to scroll mode
        expect(find.byIcon(Icons.auto_stories), findsOneWidget);
        expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);

        // Clicking down now scrolls the underlying list
        expect(controller.offset, equals(0.0));
        await tester.tap(find.byKey(const ValueKey('quick-nav-down')));
        await tester.pumpAndSettle();
        expect(controller.offset, greaterThan(0.0));
      },
    );

    testWidgets(
      '27. Clicking buttons after Reader dispose does not throw',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          _buildTestApp(
            child: PaneScope(
              pane: QuickNavPane.left,
              child: const MockReaderWidget(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Dispose reader
        await tester.pumpWidget(
          _buildTestApp(
            child: PaneScope(
              pane: QuickNavPane.left,
              child: const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(() {
          QuickNavController.instance.handleDown();
          QuickNavController.instance.handleUp();
          QuickNavController.instance.handleExit();
        }, returnsNormally);
      },
    );

    testWidgets(
      '28. Pane switch button: absent in single pane, present in dual pane, toggles active pane, hover updates active pane, clickable when buttons disabled',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // 1. Single pane mode: button absent
        appdata.settings['tabletDualPaneEnabled'] = false;
        await tester.pumpWidget(
          _buildTestApp(
            child: PaneScope(
              pane: QuickNavPane.single,
              child: const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('quick-nav-switch-pane')), findsNothing);

        // 2. Dual pane mode: button present
        appdata.settings['tabletDualPaneEnabled'] = true;
        QuickNavController.instance.setActivePane(QuickNavPane.left);

        await tester.pumpWidget(
          _buildTestApp(
            child: const TabletDualPaneShell(
              left: SizedBox.expand(),
              right: SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final switchButton = find.byKey(const ValueKey('quick-nav-switch-pane'));
        expect(switchButton, findsOneWidget);
        expect(find.byTooltip("Switch active pane (Current: Left)".tl), findsOneWidget);
        expect(QuickNavController.instance.activePane, equals(QuickNavPane.left));

        // Click switch button -> activePane becomes right
        await tester.tap(switchButton);
        await tester.pumpAndSettle();
        expect(QuickNavController.instance.activePane, equals(QuickNavPane.right));
        expect(find.byTooltip("Switch active pane (Current: Right)".tl), findsOneWidget);

        // Click again -> switches back to left
        await tester.tap(switchButton);
        await tester.pumpAndSettle();
        expect(QuickNavController.instance.activePane, equals(QuickNavPane.left));
        expect(find.byTooltip("Switch active pane (Current: Left)".tl), findsOneWidget);

        // Hover over right pane -> updates active pane
        final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);
        await gesture.moveTo(const Offset(900, 400));
        await tester.pumpAndSettle();
        expect(QuickNavController.instance.activePane, equals(QuickNavPane.right));

        // Even when both panes have no targets (Up/Down disabled), switch button remains clickable
        expect(QuickNavController.instance.canUpCurrent, isFalse);
        expect(QuickNavController.instance.canDownCurrent, isFalse);
        await tester.tap(switchButton);
        await tester.pumpAndSettle();
        expect(QuickNavController.instance.activePane, equals(QuickNavPane.left));
      },
    );

    testWidgets(
      '29. Clicking QuickNav buttons does not steal focus',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        appdata.settings['tabletDualPaneEnabled'] = true;
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);

        await tester.pumpWidget(
          _buildTestApp(
            child: TabletDualPaneShell(
              left: Center(
                child: TextField(
                  focusNode: focusNode,
                  autofocus: true,
                ),
              ),
              right: const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(focusNode.hasFocus, isTrue);

        // Tap switch pane button
        final switchButton = find.byKey(const ValueKey('quick-nav-switch-pane'));
        await tester.tap(switchButton);
        await tester.pumpAndSettle();

        // Focus remains on TextField
        expect(focusNode.hasFocus, isTrue);
      },
    );

    testWidgets(
      '30. Master switch quickNavEnabled = false completely disables buttons',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        appdata.settings['quickNavEnabled'] = false;
        await tester.pumpWidget(
          _buildTestApp(
            child: PaneScope(
              pane: QuickNavPane.left,
              child: const MockReaderWidget(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('quick-nav-down')), findsNothing);
        expect(find.byKey(const ValueKey('quick-nav-up')), findsNothing);
        expect(find.byKey(const ValueKey('quick-nav-read')), findsNothing);
        expect(find.byType(Spacer), findsOneWidget);

        final res = QuickNavController.instance.resolve();
        expect(res.actionType, equals(QuickNavActionType.none));
        expect(res.canUp, isFalse);
        expect(res.canDown, isFalse);
        expect(res.canExit, isFalse);
      },
    );

    testWidgets(
      '31. Switch button appears when TabletDualPaneShell is built, disappears when unmounted across wide, threshold, and narrow windows',
      (tester) async {
        appdata.settings['tabletDualPaneEnabled'] = true;

        Widget buildResponsiveApp(double width) {
          return _buildTestApp(
            size: Size(width, 800),
            child: width >= 600
                ? const TabletDualPaneShell(
                    left: SizedBox.expand(),
                    right: SizedBox.expand(),
                  )
                : const SizedBox.expand(),
          );
        }

        // 1. 宽窗口 (1200): TabletDualPaneShell is built -> button is shown
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(buildResponsiveApp(1200));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('quick-nav-switch-pane')), findsOneWidget);

        // 2. 刚好在双栏阈值上方 (601 >= 600): TabletDualPaneShell is built -> button is shown
        tester.view.physicalSize = const Size(601, 800);
        await tester.pumpWidget(buildResponsiveApp(601));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('quick-nav-switch-pane')), findsOneWidget);

        // 3. 刚好在双栏阈值下方 (599 < 600): 退回单栏 -> button is hidden
        tester.view.physicalSize = const Size(599, 800);
        await tester.pumpWidget(buildResponsiveApp(599));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('quick-nav-switch-pane')), findsNothing);

        // 4. 窄窗口 (400): 单栏 -> button is hidden
        tester.view.physicalSize = const Size(400, 800);
        await tester.pumpWidget(buildResponsiveApp(400));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('quick-nav-switch-pane')), findsNothing);
      },
    );

    testWidgets(
      '32. Reader mock disposed before post frame callback executes does not register handle',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Pump layout phase only: triggers initState and registers postFrameCallback
        await tester.pumpWidget(
          _buildTestApp(
            child: PaneScope(
              pane: QuickNavPane.left,
              child: const MockReaderWidget(),
            ),
          ),
          phase: EnginePhase.layout,
        );

        // Immediately unmount before the scheduled post-frame callback runs
        await tester.pumpWidget(
          _buildTestApp(
            child: PaneScope(
              pane: QuickNavPane.left,
              child: const SizedBox.shrink(),
            ),
          ),
          phase: EnginePhase.layout,
        );

        // Run all pending frame callbacks
        await tester.pumpAndSettle();

        // Target should be null and targets count must be 0
        expect(QuickNavController.instance.getValidReaderTarget(), isNull);
        expect(QuickNavController.instance.readerTargetsCount, equals(0));

        // Calling unregister multiple times or on unknown token is completely safe
        expect(() {
          QuickNavController.instance.unregisterReader('unknown_token');
          QuickNavController.instance.unregisterReader('unknown_token');
        }, returnsNormally);
      },
    );

    testWidgets(
      '33. Reader mock disposed during widget tree lock / rebuild does not throw setState when locked',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Build with MockReaderWidget mounted inside NaviPane (which has _QuickNavButtonGroup listening)
        await tester.pumpWidget(
          _buildTestApp(
            child: PaneScope(
              pane: QuickNavPane.left,
              child: const MockReaderWidget(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final resBefore = QuickNavController.instance.resolve();
        expect(resBefore.actionType, equals(QuickNavActionType.reader));

        // Now replace child with a blank widget in a single pump frame (Reader is destroyed during build/dispose)
        await tester.pumpWidget(
          _buildTestApp(
            child: PaneScope(
              pane: QuickNavPane.left,
              child: const SizedBox.shrink(),
            ),
          ),
        );

        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final resAfter = QuickNavController.instance.resolve();
        expect(resAfter.actionType, isNot(QuickNavActionType.reader));
      },
    );
  });
}

class MockReaderWidget extends StatefulWidget {
  final VoidCallback? onNextPage;
  final VoidCallback? onPrevPage;
  final VoidCallback? onExit;

  const MockReaderWidget({
    super.key,
    this.onNextPage,
    this.onPrevPage,
    this.onExit,
  });

  @override
  State<MockReaderWidget> createState() => _MockReaderWidgetState();
}

class _MockReaderWidgetState extends State<MockReaderWidget> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final pane = PaneScope.maybeOf(context);
      if (pane != null) {
        QuickNavController.instance.registerReader(
          this,
          pane,
          context,
          toNextPage: () {
            widget.onNextPage?.call();
          },
          toPrevPage: () {
            widget.onPrevPage?.call();
          },
          exit: () {
            widget.onExit?.call();
            if (mounted) Navigator.of(context).maybePop();
          },
        );
      }
    });
  }

  @override
  void dispose() {
    QuickNavController.instance.unregisterReader(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return QuickNavExclude(
      child: Container(
        color: Colors.black,
        child: const Center(child: Text('Mock Reader')),
      ),
    );
  }
}
