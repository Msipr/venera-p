import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/tab_bar.dart';
import 'package:venera/components/tab_overview.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_snapshot.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/utils/translations.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

Future<ui.Image> createTestImage([int width = 10, int height = 10]) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = Colors.blue,
  );
  final picture = recorder.endRecording();
  return picture.toImage(width, height);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    AppTranslation.translations = {};
    App.dataPath = '${Directory.systemTemp.path}/venera_tab_ov_tests';
    App.cachePath = '${Directory.systemTemp.path}/venera_tab_ov_cache';
    Directory(App.dataPath).createSync(recursive: true);
    Directory(App.cachePath).createSync(recursive: true);
    LocalManager().path = '${App.dataPath}/local';
    Directory(LocalManager().path).createSync(recursive: true);
  });

  tearDownAll(() {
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

  tearDown(() {
    TabSnapshotManager.instance.clear();
  });

  group('TabPaneController History & Fallback & Reorder Unit Tests', () {
    test('Closing current tab falls back to most recently visited tab', () {
      final controller = TabPaneController(name: 'history_test');
      final t0 = TabItem(id: 't0', title: 'Tab 0', initialWidget: const Text('0'));
      final t1 = TabItem(id: 't1', title: 'Tab 1', initialWidget: const Text('1'));
      final t2 = TabItem(id: 't2', title: 'Tab 2', initialWidget: const Text('2'));

      controller.addTab(t0); // active: 0 (history: [t0])
      controller.addTab(t1); // active: 1 (history: [t0, t1])
      controller.addTab(t2); // active: 2 (history: [t0, t1, t2])

      // Visit tab 0 again
      controller.selectTab(0); // active: 0 (history: [t1, t2, t0])
      // Visit tab 2 again
      controller.selectTab(2); // active: 2 (history: [t1, t0, t2])

      // Now close current tab 2 -> should fall back to t0 (the most recently visited before t2)
      controller.closeTab(2);
      expect(controller.tabs.length, 2);
      expect(controller.activeTab?.id, 't0');
      expect(controller.activeIndex, 0);

      // Now close current tab 0 -> should fall back to t1
      controller.closeTab(0);
      expect(controller.tabs.length, 1);
      expect(controller.activeTab?.id, 't1');
      expect(controller.activeIndex, 0);
    });

    test('Closing non-current tab preserves currently displayed tab', () {
      final controller = TabPaneController(name: 'non_current_close');
      final t0 = TabItem(id: 't0', title: 'Tab 0', initialWidget: const Text('0'));
      final t1 = TabItem(id: 't1', title: 'Tab 1', initialWidget: const Text('1'));
      final t2 = TabItem(id: 't2', title: 'Tab 2', initialWidget: const Text('2'));

      controller.addTab(t0);
      controller.addTab(t1);
      controller.addTab(t2);
      controller.selectTab(1); // active: t1 (index 1)

      expect(controller.activeTab?.id, 't1');

      // Close t0 (index 0, before activeIndex)
      controller.closeTab(0);
      expect(controller.tabs.length, 2);
      expect(controller.activeTab?.id, 't1');
      expect(controller.activeIndex, 0); // shifted index but same tab!

      // Close t2 (index 1, after activeIndex)
      controller.closeTab(1);
      expect(controller.tabs.length, 1);
      expect(controller.activeTab?.id, 't1');
      expect(controller.activeIndex, 0);
    });

    test('Closing current tab when no prior history falls back to adjacent tab', () {
      final t0 = TabItem(id: 't0', title: 'Tab 0', initialWidget: const Text('0'));
      final t1 = TabItem(id: 't1', title: 'Tab 1', initialWidget: const Text('1'));
      final controller = TabPaneController(
        name: 'adjacent_fallback',
        initialTabs: [t0, t1],
      );

      expect(controller.activeIndex, 0);
      // Close t0
      controller.closeTab(0);
      expect(controller.tabs.length, 1);
      expect(controller.activeTab?.id, 't1');
      expect(controller.activeIndex, 0);
    });

    test('Reordering tabs maintains activeTab identity and updates order', () {
      final controller = TabPaneController(name: 'reorder_test');
      final t0 = TabItem(id: 't0', title: 'Tab 0', initialWidget: const Text('0'));
      final t1 = TabItem(id: 't1', title: 'Tab 1', initialWidget: const Text('1'));
      final t2 = TabItem(id: 't2', title: 'Tab 2', initialWidget: const Text('2'));

      controller.addTab(t0);
      controller.addTab(t1);
      controller.addTab(t2);
      controller.selectTab(1); // active: t1

      expect(controller.tabs.map((t) => t.id).toList(), ['t0', 't1', 't2']);
      expect(controller.activeTab?.id, 't1');
      expect(controller.activeIndex, 1);

      // Move t2 to index 0: [t2, t0, t1]
      controller.reorderTab(2, 0);
      expect(controller.tabs.map((t) => t.id).toList(), ['t2', 't0', 't1']);
      expect(controller.activeTab?.id, 't1');
      expect(controller.activeIndex, 2);

      // Move t1 to index 0: [t1, t2, t0]
      controller.reorderTab(2, 0);
      expect(controller.tabs.map((t) => t.id).toList(), ['t1', 't2', 't0']);
      expect(controller.activeTab?.id, 't1');
      expect(controller.activeIndex, 0);
    });

    test('Overview state toggle, open, and close', () {
      final controller = TabPaneController(name: 'overview_state');
      expect(controller.isOverviewOpen, isFalse);

      controller.openOverview();
      expect(controller.isOverviewOpen, isTrue);

      controller.closeOverview();
      expect(controller.isOverviewOpen, isFalse);

      controller.toggleOverview();
      expect(controller.isOverviewOpen, isTrue);

      controller.toggleOverview();
      expect(controller.isOverviewOpen, isFalse);
    });
  });

  group('TabBarWidget Multitask Overview Button Tests', () {
    testWidgets('TabBarWidget shows multitask overview button and clicking toggles overview', (tester) async {
      final controller = TabPaneController(
        name: 'tb_test',
        initialTabs: [
          TabItem(id: 't0', title: 'Home', initialWidget: const Text('Home Page')),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabBarWidget(
              controller: controller,
              isDesktopTitleBarMode: true,
              reserveWindowButtons: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Ensure no '+' button is rendered
      expect(find.byIcon(Icons.add), findsNothing);

      // Ensure multitask button is rendered
      final overviewBtnFinder = find.byIcon(Icons.grid_view_rounded);
      expect(overviewBtnFinder, findsOneWidget);

      // Tap button -> overview should open
      await tester.tap(overviewBtnFinder);
      await tester.pumpAndSettle();
      expect(controller.isOverviewOpen, isTrue);

      // Tap again -> overview should close
      await tester.tap(overviewBtnFinder);
      await tester.pumpAndSettle();
      expect(controller.isOverviewOpen, isFalse);
    });
  });

  group('TabOverviewOverlay Widget Tests', () {
    testWidgets('TabPaneWidget displays TabOverviewOverlay and cards when overview is open', (tester) async {
      final controller = TabPaneController(name: 'overlay_widget_test');
      controller.addTab(TabItem(id: 't0', title: 'Article 1', initialWidget: const Text('Content 1')));
      controller.addTab(TabItem(id: 't1', title: 'Article 2', initialWidget: const Text('Content 2')));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabPaneWidget(
                controller: controller,
                showTabBar: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initially overview is not open
      expect(find.byType(TabOverviewOverlay), findsNothing);

      // Open overview via button
      await tester.tap(find.byIcon(Icons.grid_view_rounded));
      await tester.pumpAndSettle();

      expect(find.byType(TabOverviewOverlay), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(TabOverviewOverlay),
          matching: find.text('Article 1'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(TabOverviewOverlay),
          matching: find.text('Article 2'),
        ),
        findsOneWidget,
      );

      // Tap Article 1 card to select and close overview
      await tester.tap(
        find.descendant(
          of: find.byType(TabOverviewOverlay),
          matching: find.text('Article 1'),
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.isOverviewOpen, isFalse);
      expect(controller.activeTab?.id, 't0');
      expect(find.byType(TabOverviewOverlay), findsNothing);
      expect(find.text('Content 1'), findsOneWidget);
    });

    testWidgets('Tapping X on card in overview closes tab', (tester) async {
      final controller = TabPaneController(name: 'close_card_test');
      controller.addTab(TabItem(id: 't0', title: 'Doc A', initialWidget: const Text('Doc A Content')));
      controller.addTab(TabItem(id: 't1', title: 'Doc B', initialWidget: const Text('Doc B Content')));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabPaneWidget(
                controller: controller,
                showTabBar: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.openOverview();
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(TabOverviewOverlay),
          matching: find.text('Doc A'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(TabOverviewOverlay),
          matching: find.text('Doc B'),
        ),
        findsOneWidget,
      );

      // Tap the close button on Doc A's card
      await tester.tap(find.byKey(const ValueKey('overview_close_t0')));
      await tester.pumpAndSettle();

      expect(controller.tabs.length, 1);
      expect(
        find.descendant(
          of: find.byType(TabOverviewOverlay),
          matching: find.text('Doc A'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(TabOverviewOverlay),
          matching: find.text('Doc B'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Fast swiping card to the left dismisses tab; swiping right does not', (tester) async {
      final controller = TabPaneController(name: 'swipe_close_test');
      controller.addTab(TabItem(id: 't0', title: 'Swipe Me', initialWidget: const Text('Swipe Content')));
      controller.addTab(TabItem(id: 't1', title: 'Keep Me', initialWidget: const Text('Keep Content')));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabPaneWidget(
                controller: controller,
                showTabBar: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.openOverview();
      await tester.pumpAndSettle();

      final cardFinder = find.descendant(
        of: find.byType(TabOverviewOverlay),
        matching: find.text('Swipe Me'),
      );
      expect(cardFinder, findsOneWidget);

      // Attempt swipe right (should NOT dismiss because direction is endToStart)
      await tester.drag(cardFinder, const Offset(300, 0));
      await tester.pumpAndSettle();

      expect(controller.tabs.length, 2);
      expect(
        find.descendant(
          of: find.byType(TabOverviewOverlay),
          matching: find.text('Swipe Me'),
        ),
        findsOneWidget,
      );

      // Swipe left (fast left swipe triggers dismiss)
      await tester.drag(cardFinder, const Offset(-400, 0));
      await tester.pumpAndSettle();

      expect(controller.tabs.length, 1);
      expect(controller.tabs.first.id, 't1');
      expect(
        find.descendant(
          of: find.byType(TabOverviewOverlay),
          matching: find.text('Swipe Me'),
        ),
        findsNothing,
      );
    });

    testWidgets('Tab search bar filters tabs within the current overview', (tester) async {
      final controller = TabPaneController(name: 'search_filter_test');
      controller.addTab(TabItem(id: 't0', title: 'Manga One', subtitle: 'Action', initialWidget: const Text('Manga 1')));
      controller.addTab(TabItem(id: 't1', title: 'Comic Two', subtitle: 'Romance', initialWidget: const Text('Comic 2')));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabPaneWidget(
                controller: controller,
                showTabBar: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.openOverview();
      await tester.pumpAndSettle();

      expect(find.descendant(of: find.byType(TabOverviewOverlay), matching: find.text('Manga One')), findsOneWidget);
      expect(find.descendant(of: find.byType(TabOverviewOverlay), matching: find.text('Comic Two')), findsOneWidget);

      // Enter search query "Comic"
      final searchFieldFinder = find.descendant(
        of: find.byType(TabOverviewOverlay),
        matching: find.byType(TextField),
      );
      expect(searchFieldFinder, findsOneWidget);

      await tester.enterText(searchFieldFinder, 'Comic');
      await tester.pumpAndSettle();

      // Only Comic Two should be visible in overview
      expect(find.descendant(of: find.byType(TabOverviewOverlay), matching: find.text('Manga One')), findsNothing);
      expect(find.descendant(of: find.byType(TabOverviewOverlay), matching: find.text('Comic Two')), findsOneWidget);

      // Underlying controller tabs are preserved intact!
      expect(controller.tabs.length, 2);

      // Clear search query
      await tester.enterText(searchFieldFinder, '');
      await tester.pumpAndSettle();

      expect(find.descendant(of: find.byType(TabOverviewOverlay), matching: find.text('Manga One')), findsOneWidget);
      expect(find.descendant(of: find.byType(TabOverviewOverlay), matching: find.text('Comic Two')), findsOneWidget);
    });

    testWidgets('Tapping bookmark button toggles bookmark state and opens Bookmarks & History sheets', (tester) async {
      final controller = TabPaneController(name: 'bm_hist_test');
      final tab0 = TabItem(
        id: 'bm_tab_0',
        title: 'Bookmarked Tab',
        subtitle: 'Sub Info',
        intent: const TabIntent(
          type: 'search',
          title: 'Bookmarked Tab',
          params: {'text': 'test query'},
        ),
        initialWidget: const Text('BM Content'),
      );
      controller.addTab(tab0);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabPaneWidget(
                controller: controller,
                showTabBar: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.openOverview();
      await tester.pumpAndSettle();

      final bmButton = find.byKey(const ValueKey('overview_bookmark_bm_tab_0'));
      expect(bmButton, findsOneWidget);

      // Initially not bookmarked
      expect(TabBookmarkManager.instance.isTabBookmarked(tab0), isFalse);

      // Tap bookmark button
      await tester.tap(bmButton);
      await tester.pumpAndSettle();

      expect(TabBookmarkManager.instance.isTabBookmarked(tab0), isTrue);

      // Open Bookmarks sheet from header
      final bmHeaderBtn = find.byKey(const ValueKey('overview_header_bookmarks'));
      expect(bmHeaderBtn, findsOneWidget);
      await tester.tap(bmHeaderBtn);
      await tester.pumpAndSettle();

      // Bookmark sheet is open and shows Bookmarked Tab
      expect(find.text('Bookmarks'), findsOneWidget);
      expect(find.text('Bookmarked Tab'), findsWidgets);

      // Close Bookmarks sheet by tapping header button again
      await tester.tap(bmHeaderBtn);
      await tester.pumpAndSettle();
      expect(find.text('Bookmarks'), findsNothing);

      // Open History sheet from header
      final histHeaderBtn = find.byKey(const ValueKey('overview_header_history'));
      expect(histHeaderBtn, findsOneWidget);
      await tester.tap(histHeaderBtn);
      await tester.pumpAndSettle();

      // History sheet is open
      expect(find.text('History'), findsOneWidget);
    });

    testWidgets('Dragging card over another card reorders tabs in overview', (tester) async {
      final controller = TabPaneController(name: 'reorder_card_test');
      controller.addTab(TabItem(id: 't0', title: 'Tab First', initialWidget: const Text('1')));
      controller.addTab(TabItem(id: 't1', title: 'Tab Second', initialWidget: const Text('2')));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabPaneWidget(
                controller: controller,
                showTabBar: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.openOverview();
      await tester.pumpAndSettle();

      expect(controller.tabs.map((t) => t.id).toList(), ['t0', 't1']);

      final firstCard = find.descendant(
        of: find.byType(TabOverviewOverlay),
        matching: find.text('Tab First'),
      );
      final secondCard = find.descendant(
        of: find.byType(TabOverviewOverlay),
        matching: find.text('Tab Second'),
      );

      final firstPos = tester.getCenter(firstCard);
      final secondPos = tester.getCenter(secondCard);

      // Long press first card and move to second card position
      final gesture = await tester.startGesture(firstPos);
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.moveTo(secondPos);
      await tester.pumpAndSettle();

      // Drop on second card
      await gesture.up();
      await tester.pumpAndSettle();

      // Order should now be swapped: ['t1', 't0']
      expect(controller.tabs.map((t) => t.id).toList(), ['t1', 't0']);
    });

    testWidgets('History sheet displays Recently Closed tabs and tapping restores the tab', (tester) async {
      TabClosedHistoryManager.instance.clearAll();
      TabHistoryManager.instance.clearAll();

      final controller = TabPaneController(name: 'closed_overview_test');
      TabRouter.singlePaneController = controller;

      final closedTab = TabItem(
        id: 'comic_test_source_target_cid',
        title: 'Restore Target Tab',
        subtitle: 'Sub Info',
        intent: const TabIntent(
          type: 'comic',
          title: 'Restore Target Tab',
          sourceKey: 'test_source',
          params: {'id': 'target_cid', 'sourceKey': 'test_source'},
        ),
        initialWidget: const Text('Restored Content'),
      );
      controller.addTab(closedTab);
      expect(controller.tabs.length, 1);

      // Close the tab so it gets recorded into TabClosedHistoryManager
      controller.closeTab(0);
      expect(controller.tabs, isEmpty);
      expect(TabClosedHistoryManager.instance.records.length, 1);

      // Add a dummy active tab so overview can open
      controller.addTab(
        TabItem(id: 'dummy_tab', title: 'Active Tab', initialWidget: const Text('Active')),
      );

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          builder: (context, child) => WindowFrame(child ?? const SizedBox()),
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabPaneWidget(
                controller: controller,
                showTabBar: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.openOverview();
      await tester.pumpAndSettle();

      // Open History modal from overview header
      final histHeaderBtn = find.byKey(const ValueKey('overview_header_history'));
      expect(histHeaderBtn, findsOneWidget);
      await tester.tap(histHeaderBtn);
      await tester.pumpAndSettle();

      // Verify "Recently Closed" is shown and selected by default
      expect(find.textContaining('Recently Closed'), findsOneWidget);
      expect(find.text('Restore Target Tab'), findsOneWidget);

      // Tap the closed record to restore it
      await tester.tap(find.text('Restore Target Tab'));
      await tester.pumpAndSettle();

      // Overview should close, record removed from TabClosedHistoryManager, and tab added to controller
      expect(TabClosedHistoryManager.instance.records, isEmpty);
      expect(controller.tabs.any((t) => t.id == 'comic_test_source_target_cid'), isTrue);

      TabRouter.singlePaneController = null;
    });
  });

  group('Dual Pane & Cross-Panel Drag Tests', () {
    testWidgets('Dual-pane isolation: opening left overview only covers left pane, right pane is unaffected', (tester) async {
      final leftController = TabPaneController(name: 'left_ctrl');
      final rightController = TabPaneController(name: 'right_ctrl');

      leftController.addTab(TabItem(id: 'l0', title: 'Left Tab', initialWidget: const Text('Left Content')));
      rightController.addTab(TabItem(id: 'r0', title: 'Right Tab', initialWidget: const Text('Right Content')));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: Row(
                children: [
                  SizedBox(
                    width: 400,
                    child: TabPaneWidget(
                      controller: leftController,
                      showTabBar: true,
                      allowCrossPaneDrag: true,
                      reserveWindowButtons: false,
                    ),
                  ),
                  SizedBox(
                    width: 400,
                    child: TabPaneWidget(
                      controller: rightController,
                      showTabBar: true,
                      allowCrossPaneDrag: true,
                      reserveWindowButtons: false,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Both show their initial content
      expect(find.text('Left Content'), findsOneWidget);
      expect(find.text('Right Content'), findsOneWidget);

      // Open left overview
      leftController.openOverview();
      await tester.pumpAndSettle();

      expect(leftController.isOverviewOpen, isTrue);
      expect(rightController.isOverviewOpen, isFalse);

      // Left pane shows overview cards for left tabs only
      expect(find.text('Left Tab'), findsNWidgets(2)); // in TabBar and in Overview card
      // Right content is still fully rendered and intact
      expect(find.text('Right Content'), findsOneWidget);

      // Open right overview as well -> both should be open independently
      rightController.openOverview();
      await tester.pumpAndSettle();

      expect(leftController.isOverviewOpen, isTrue);
      expect(rightController.isOverviewOpen, isTrue);
      expect(find.byType(TabOverviewOverlay), findsNWidgets(2));

      // Close left overview -> right remains open
      leftController.closeOverview();
      await tester.pumpAndSettle();

      expect(leftController.isOverviewOpen, isFalse);
      expect(rightController.isOverviewOpen, isTrue);
      expect(find.text('Left Content'), findsOneWidget);
    });

    testWidgets('Cross-panel move preserves tab identity, GlobalKey, and updates both controllers', (tester) async {
      final leftController = TabPaneController(name: 'src_ctrl');
      final rightController = TabPaneController(name: 'tgt_ctrl');

      final sharedTab = TabItem(
        id: 'cross_tab',
        title: 'Cross Tab',
        initialWidget: const Text('Preserved State'),
      );
      final backgroundTab = TabItem(
        id: 'bg_tab',
        title: 'Background Tab',
        initialWidget: const Text('Background Content'),
      );

      leftController.addTab(backgroundTab);
      leftController.addTab(sharedTab); // sharedTab is active

      expect(leftController.tabs.length, 2);
      expect(leftController.activeTab?.id, 'cross_tab');
      expect(rightController.tabs.length, 0);

      // Move sharedTab to rightController
      leftController.moveTabTo(rightController, sharedTab);

      // Left controller falls back to backgroundTab
      expect(leftController.tabs.length, 1);
      expect(leftController.activeTab?.id, 'bg_tab');

      // Right controller has received sharedTab and activated it
      expect(rightController.tabs.length, 1);
      expect(rightController.activeTab?.id, 'cross_tab');
      expect(rightController.activeTab?.navigatorKey, equals(sharedTab.navigatorKey));
    });

    testWidgets('Dragging card from left overview to right pane moves tab', (tester) async {
      final leftController = TabPaneController(name: 'drag_left');
      final rightController = TabPaneController(name: 'drag_right');

      final tabToMove = TabItem(
        id: 'move_me',
        title: 'Move Me',
        initialWidget: const Text('Move Me Content'),
      );
      final leftHome = TabItem(
        id: 'left_home',
        title: 'Left Home',
        initialWidget: const Text('Left Home Content'),
      );
      final rightHome = TabItem(
        id: 'right_home',
        title: 'Right Home',
        initialWidget: const Text('Right Home Content'),
      );

      leftController.addTab(leftHome);
      leftController.addTab(tabToMove);
      rightController.addTab(rightHome);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: Row(
                children: [
                  SizedBox(
                    width: 400,
                    child: TabPaneWidget(
                      controller: leftController,
                      showTabBar: true,
                      allowCrossPaneDrag: true,
                      reserveWindowButtons: false,
                    ),
                  ),
                  SizedBox(
                    width: 400,
                    child: TabPaneWidget(
                      controller: rightController,
                      showTabBar: true,
                      allowCrossPaneDrag: true,
                      reserveWindowButtons: false,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open left overview
      leftController.openOverview();
      await tester.pumpAndSettle();

      expect(find.byType(TabOverviewOverlay), findsOneWidget);
      expect(leftController.tabs.length, 2);
      expect(rightController.tabs.length, 1);

      // Find the card for "Move Me" in left overview
      final cardFinder = find.descendant(
        of: find.byType(TabOverviewOverlay),
        matching: find.text('Move Me'),
      );
      expect(cardFinder, findsOneWidget);

      // Long press and drag to the right pane (dx: 600, dy: 300)
      final center = tester.getCenter(cardFinder);
      final gesture = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 300)); // satisfy long-press timer

      // Move into right pane
      await gesture.moveTo(const Offset(600, 300));
      await tester.pumpAndSettle();

      // Release drop
      await gesture.up();
      await tester.pumpAndSettle();

      // Check results: tab should now be moved to rightController!
      expect(leftController.tabs.length, 1);
      expect(leftController.tabs.first.id, 'left_home');
      expect(rightController.tabs.length, 2);
      expect(rightController.tabs.any((t) => t.id == 'move_me'), isTrue);
      expect(rightController.activeTab?.id, 'move_me');
    });

    testWidgets('Dragging card from right overview to left pane moves tab', (tester) async {
      final leftController = TabPaneController(name: 'drag_rl_left');
      final rightController = TabPaneController(name: 'drag_rl_right');

      final tabFromRight = TabItem(
        id: 'right_tab',
        title: 'Right Tab',
        initialWidget: const Text('Right Tab Content'),
      );
      final leftHome = TabItem(
        id: 'left_home',
        title: 'Left Home',
        initialWidget: const Text('Left Home Content'),
      );

      leftController.addTab(leftHome);
      rightController.addTab(tabFromRight);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: Row(
                children: [
                  SizedBox(
                    width: 400,
                    child: TabPaneWidget(
                      controller: leftController,
                      showTabBar: true,
                      allowCrossPaneDrag: true,
                      reserveWindowButtons: false,
                    ),
                  ),
                  SizedBox(
                    width: 400,
                    child: TabPaneWidget(
                      controller: rightController,
                      showTabBar: true,
                      allowCrossPaneDrag: true,
                      reserveWindowButtons: false,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open right overview
      rightController.openOverview();
      await tester.pumpAndSettle();

      expect(find.byType(TabOverviewOverlay), findsOneWidget);
      expect(leftController.tabs.length, 1);
      expect(rightController.tabs.length, 1);

      // Find the card for "Right Tab" in right overview
      final cardFinder = find.descendant(
        of: find.byType(TabOverviewOverlay),
        matching: find.text('Right Tab'),
      );
      expect(cardFinder, findsOneWidget);

      // Long press card on right pane and drag across to left pane (dx: 200, dy: 300)
      final center = tester.getCenter(cardFinder);
      final gesture = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 300));

      await gesture.moveTo(const Offset(200, 300));
      await tester.pumpAndSettle();

      await gesture.up();
      await tester.pumpAndSettle();

      // Check results: tab moved to leftController!
      expect(rightController.tabs.length, 0);
      expect(leftController.tabs.length, 2);
      expect(leftController.tabs.any((t) => t.id == 'right_tab'), isTrue);
      expect(leftController.activeTab?.id, 'right_tab');
    });

    testWidgets('Tapping bookmark button on card immediately toggles icon and syncs with TabBookmarkManager', (tester) async {
      TabBookmarkManager.instance.clearAll();
      final controller = TabPaneController(name: 'bookmark_toggle_test');
      final tab1 = TabItem(
        id: 'tab_bm_1',
        title: 'Bookmarkable Tab',
        initialWidget: const Text('Content 1'),
      );
      controller.addTab(tab1);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabPaneWidget(
                controller: controller,
                showTabBar: true,
                reserveWindowButtons: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open overview
      controller.openOverview();
      await tester.pumpAndSettle();

      final bookmarkBtnFinder = find.byKey(const ValueKey('overview_bookmark_tab_bm_1'));
      expect(bookmarkBtnFinder, findsOneWidget);

      // Verify initially unbookmarked: outline icon
      expect(
        find.descendant(
          of: bookmarkBtnFinder,
          matching: find.byIcon(Icons.bookmark_outline_rounded),
        ),
        findsOneWidget,
      );
      expect(TabBookmarkManager.instance.isTabBookmarked(tab1), isFalse);

      // Tap bookmark button -> should immediately toggle to bookmarked state
      await tester.tap(bookmarkBtnFinder);
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: bookmarkBtnFinder,
          matching: find.byIcon(Icons.bookmark_rounded),
        ),
        findsOneWidget,
      );
      expect(TabBookmarkManager.instance.isTabBookmarked(tab1), isTrue);

      // Verify persistence
      final persisted = appdata.settings['tabBookmarks'];
      expect(persisted, isA<List>());
      expect((persisted as List).length, 1);
      expect(persisted.first['intent']['title'], 'Bookmarkable Tab');

      // Tap bookmark button again -> should immediately revert to unbookmarked state
      await tester.tap(bookmarkBtnFinder);
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: bookmarkBtnFinder,
          matching: find.byIcon(Icons.bookmark_outline_rounded),
        ),
        findsOneWidget,
      );
      expect(TabBookmarkManager.instance.isTabBookmarked(tab1), isFalse);
      expect((appdata.settings['tabBookmarks'] as List).isEmpty, isTrue);
    });

    testWidgets('Deleting bookmark from bookmarks sheet updates card icon in overview immediately', (tester) async {
      TabBookmarkManager.instance.clearAll();
      final controller = TabPaneController(name: 'bookmark_sheet_sync_test');
      final tab1 = TabItem(
        id: 'tab_bm_sync',
        title: 'Sync Tab',
        initialWidget: const Text('Content Sync'),
      );
      controller.addTab(tab1);

      // Pre-bookmark the tab
      TabBookmarkManager.instance.addBookmarkFromTab(tab1);
      expect(TabBookmarkManager.instance.isTabBookmarked(tab1), isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabPaneWidget(
                controller: controller,
                showTabBar: true,
                reserveWindowButtons: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open overview
      controller.openOverview();
      await tester.pumpAndSettle();

      final bookmarkBtnFinder = find.byKey(const ValueKey('overview_bookmark_tab_bm_sync'));
      expect(bookmarkBtnFinder, findsOneWidget);

      // Card initially shows filled bookmark icon
      expect(
        find.descendant(
          of: bookmarkBtnFinder,
          matching: find.byIcon(Icons.bookmark_rounded),
        ),
        findsOneWidget,
      );

      // Open bookmarks sheet from header
      final headerBookmarksBtn = find.byKey(const ValueKey('overview_header_bookmarks'));
      expect(headerBookmarksBtn, findsOneWidget);
      await tester.tap(headerBookmarksBtn);
      await tester.pumpAndSettle();

      // Find delete button in bookmarks modal ListView
      final deleteBtn = find.descendant(
        of: find.byType(ListView),
        matching: find.byIcon(Icons.delete_outline),
      );
      expect(deleteBtn, findsOneWidget);
      await tester.tap(deleteBtn);
      await tester.pumpAndSettle();

      expect(TabBookmarkManager.instance.isTabBookmarked(tab1), isFalse);

      // Close bookmarks sheet
      final closeSheetBtn = find.descendant(
        of: find.byType(IconButton),
        matching: find.byIcon(Icons.close),
      );
      await tester.tap(closeSheetBtn.last);
      await tester.pumpAndSettle();

      // Card bookmark icon must now be outline!
      expect(
        find.descendant(
          of: bookmarkBtnFinder,
          matching: find.byIcon(Icons.bookmark_outline_rounded),
        ),
        findsOneWidget,
      );
    });
  });

  group('Tab Overview Content Preview Toggle Tests', () {
    testWidgets('Preview ON displays image and rich previews; Preview OFF displays zero image widgets and lightweight fallbacks', (tester) async {
      appdata.settings['tabPreviewEnabled'] = true;

      final comicTab = TabItem(
        id: 'c1',
        title: 'Comic One',
        subtitle: 'Source A',
        cover: 'file:///nonexistent/cover.png',
        intent: const TabIntent(
          type: 'comic',
          title: 'Comic One',
          subtitle: 'Source A',
          cover: 'file:///nonexistent/cover.png',
        ),
        icon: Icons.menu_book,
        initialWidget: const Text('Comic Page'),
      );

      final searchTab = TabItem(
        id: 's1',
        title: 'search_query',
        subtitle: 'Source B',
        intent: const TabIntent(
          type: 'search',
          title: 'search_query',
          subtitle: 'Source B',
          params: {'text': 'search_query'},
        ),
        icon: Icons.search,
        initialWidget: const Text('Search Page'),
      );

      final controller = TabPaneController(
        name: 'preview_toggle_pane',
        initialTabs: [comicTab, searchTab],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabPaneWidget(
                controller: controller,
                showTabBar: true,
                reserveWindowButtons: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.openOverview();
      await tester.pumpAndSettle();

      // With preview ON:
      // Comic tab should have an Image or RawImage widget for preview
      final visualImageFinder = find.byWidgetPredicate((w) => w is Image || (w is RawImage && w.image != null));
      expect(visualImageFinder, findsOneWidget);
      // Search tab should have structured preview card containing query text
      expect(find.text('search_query'), findsWidgets);

      // Now disable preview
      appdata.settings['tabPreviewEnabled'] = false;
      await tester.pump();

      // With preview OFF:
      // ZERO Image / RawImage widgets should be rendered
      expect(visualImageFinder, findsNothing);
      // Lightweight fallback icon should be visible
      expect(find.byIcon(Icons.menu_book), findsWidgets);
      expect(find.byIcon(Icons.search), findsWidgets);

      // Restore preview setting
      appdata.settings['tabPreviewEnabled'] = true;
    });

    testWidgets('Toggling tabPreviewEnabled setting live updates an open TabOverview immediately', (tester) async {
      appdata.settings['tabPreviewEnabled'] = true;

      final comicTab = TabItem(
        id: 'c2',
        title: 'Comic Two',
        subtitle: 'Source C',
        cover: 'file:///nonexistent/cover2.png',
        intent: const TabIntent(
          type: 'comic',
          title: 'Comic Two',
          subtitle: 'Source C',
          cover: 'file:///nonexistent/cover2.png',
        ),
        icon: Icons.menu_book,
        initialWidget: const Text('Comic Page 2'),
      );

      final controller = TabPaneController(
        name: 'live_toggle_pane',
        initialTabs: [comicTab],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabPaneWidget(
                controller: controller,
                showTabBar: true,
                reserveWindowButtons: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.openOverview();
      await tester.pumpAndSettle();

      // Initially ON: Image or RawImage widget present
      final visualImageFinder = find.byWidgetPredicate((w) => w is Image || (w is RawImage && w.image != null));
      expect(visualImageFinder, findsOneWidget);

      // Toggle OFF via settings
      appdata.settings['tabPreviewEnabled'] = false;
      await tester.pump();

      // Immediately updated in-place without reopening overview: Image widget gone!
      expect(visualImageFinder, findsNothing);

      // Toggle back ON via settings
      appdata.settings['tabPreviewEnabled'] = true;
      await tester.pump();

      // Immediately restored
      expect(visualImageFinder, findsOneWidget);
    });

    testWidgets('Reader, Category, and Aggregated Search tab preview rendering handles preview ON and OFF properly', (tester) async {
      appdata.settings['tabPreviewEnabled'] = true;
      tester.view.physicalSize = const Size(900, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final readerTab = TabItem(
        id: 'r1',
        title: 'Reader Title',
        intent: const TabIntent(
          type: 'reader',
          title: 'Reader Title',
          params: {'cid': '123', 'ep': 5, 'page': 12},
        ),
        icon: Icons.auto_stories,
        initialWidget: const Text('Reader Content'),
      );

      final aggTab = TabItem(
        id: 'a1',
        title: 'agg_keyword',
        intent: const TabIntent(
          type: 'agg_search',
          title: 'agg_keyword',
          params: {'keyword': 'agg_keyword'},
        ),
        icon: Icons.manage_search,
        initialWidget: const Text('Agg Search Content'),
      );

      final catTab = TabItem(
        id: 'cat1',
        title: 'Action Comics',
        intent: const TabIntent(
          type: 'category',
          title: 'Action Comics',
          params: {'category': 'Action Comics'},
        ),
        icon: Icons.category,
        initialWidget: const Text('Category Content'),
      );

      final controller = TabPaneController(
        name: 'various_tabs_pane',
        initialTabs: [readerTab, aggTab, catTab],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 900,
              height: 600,
              child: TabPaneWidget(
                controller: controller,
                showTabBar: true,
                reserveWindowButtons: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.openOverview();
      await tester.pumpAndSettle();

      // With preview ON:
      // Reader without cover shows Ch. 5 · P. 12 badge
      expect(find.text('Ch. 5 · P. 12'), findsOneWidget);
      // Agg search shows keyword preview
      expect(find.text('agg_keyword'), findsWidgets);
      // Category shows category chip
      expect(find.text('Action Comics'), findsWidgets);

      // Turn OFF
      appdata.settings['tabPreviewEnabled'] = false;
      await tester.pump();

      // Reading progress badge is not rendered when preview is OFF (fallback icon shown)
      expect(find.text('Ch. 5 · P. 12'), findsNothing);

      // Restore
      appdata.settings['tabPreviewEnabled'] = true;
    });
  });

  group('Tab Real Snapshot Cache & Home/Settings Verification Tests', () {
    test('TabSnapshotManager cache LRU eviction and memory disposal', () async {
      final mgr = TabSnapshotManager.instance;
      mgr.clear();
      mgr.maxSnapshots = 2;

      mgr.registerTab('t1');
      mgr.registerTab('t2');
      mgr.registerTab('t3');

      final img1 = await createTestImage();
      final img2 = await createTestImage();
      final img3 = await createTestImage();

      mgr.setSnapshot('t1', img1);
      mgr.setSnapshot('t2', img2);
      expect(mgr.hasSnapshot('t1'), isTrue);
      expect(mgr.hasSnapshot('t2'), isTrue);

      // Adding 3rd should evict t1 (oldest in LRU)
      mgr.setSnapshot('t3', img3);
      expect(mgr.hasSnapshot('t1'), isFalse);
      expect(mgr.hasSnapshot('t2'), isTrue);
      expect(mgr.hasSnapshot('t3'), isTrue);

      // Access t2 to make it recently used
      mgr.getSnapshot('t2');

      // Adding new image for t4 should evict t3, keeping t2
      mgr.registerTab('t4');
      final img4 = await createTestImage();
      mgr.setSnapshot('t4', img4);
      expect(mgr.hasSnapshot('t3'), isFalse);
      expect(mgr.hasSnapshot('t2'), isTrue);
      expect(mgr.hasSnapshot('t4'), isTrue);

      mgr.maxSnapshots = TabSnapshotManager.defaultMaxSnapshots;
      mgr.clear();
    });

    test('TabSnapshotManager unregisterTab frees snapshot and prevents race condition', () async {
      final mgr = TabSnapshotManager.instance;
      mgr.clear();

      mgr.registerTab('t_race');
      final img = await createTestImage();
      mgr.setSnapshot('t_race', img);
      expect(mgr.hasSnapshot('t_race'), isTrue);

      // Tab closed
      mgr.unregisterTab('t_race');
      expect(mgr.hasSnapshot('t_race'), isFalse);

      // In-flight async capture finishes after tab was closed
      final lateImg = await createTestImage();
      mgr.setSnapshot('t_race', lateImg);
      // Must NOT be written to cache
      expect(mgr.hasSnapshot('t_race'), isFalse);
    });

    test('TabSnapshotManager clear when preview is disabled', () async {
      final mgr = TabSnapshotManager.instance;
      mgr.clear();

      mgr.registerTab('t_prev');
      final img = await createTestImage();
      mgr.setSnapshot('t_prev', img);
      expect(mgr.hasSnapshot('t_prev'), isTrue);

      appdata.settings['tabPreviewEnabled'] = false;
      expect(mgr.hasSnapshot('t_prev'), isFalse);

      appdata.settings['tabPreviewEnabled'] = true;
    });

    testWidgets('Phase 1 Verification: Home & Settings real snapshots capture, retain separately, and display in overview', (tester) async {
      appdata.settings['tabPreviewEnabled'] = true;
      final mgr = TabSnapshotManager.instance;
      mgr.clear();

      final homeTab = TabItem(
        id: 'single_home',
        title: 'Home',
        icon: Icons.home,
        initialWidget: Container(
          color: Colors.red,
          alignment: Alignment.center,
          child: const Text('Home Screen Content'),
        ),
      );

      final settingsTab = TabItem(
        id: 'settings_page',
        title: 'Settings',
        icon: Icons.settings,
        initialWidget: Container(
          color: Colors.green,
          alignment: Alignment.center,
          child: const Text('Settings Screen Content'),
        ),
      );

      final controller = TabPaneController(
        name: 'phase1_pane',
        initialTabs: [homeTab, settingsTab],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabPaneWidget(
                controller: controller,
                showTabBar: true,
                reserveWindowButtons: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Home tab is initially active
      expect(controller.activeIndex, 0);
      expect(controller.activeTab?.id, 'single_home');

      // Capture Home snapshot
      await mgr.captureTab(homeTab);
      expect(mgr.hasSnapshot('single_home'), isTrue);
      expect(mgr.hasSnapshot('settings_page'), isFalse);

      // Switch to Settings tab
      controller.selectTab(1);
      await tester.pumpAndSettle();

      expect(controller.activeIndex, 1);
      expect(controller.activeTab?.id, 'settings_page');

      // Capture Settings snapshot
      await mgr.captureTab(settingsTab);
      expect(mgr.hasSnapshot('settings_page'), isTrue);
      // Home snapshot must be preserved
      expect(mgr.hasSnapshot('single_home'), isTrue);

      // Switch back to Home tab: verify snapshots don't mix up
      controller.selectTab(0);
      await tester.pumpAndSettle();
      expect(mgr.hasSnapshot('single_home'), isTrue);
      expect(mgr.hasSnapshot('settings_page'), isTrue);

      // Verify real snapshots are distinct instances from the two independent tabs
      final homeImg = mgr.getSnapshot('single_home')!;
      final settingsImg = mgr.getSnapshot('settings_page')!;
      expect(identical(homeImg, settingsImg), isFalse);
      expect(homeImg.width, greaterThan(0));
      expect(homeImg.height, greaterThan(0));
      expect(settingsImg.width, greaterThan(0));
      expect(settingsImg.height, greaterThan(0));

      // Verify snapshots came from the actual RepaintBoundaries
      final homeBoundary = homeTab.repaintBoundaryKey.currentContext?.findRenderObject();
      expect(homeBoundary is RenderRepaintBoundary, isTrue);
      // Verify TabOverviewOverlay is NOT inside the Tab's RepaintBoundary (cannot self-capture)
      expect(homeTab.repaintBoundaryKey.currentContext!.findAncestorWidgetOfExactType<TabOverviewOverlay>(), isNull);
      expect(settingsTab.repaintBoundaryKey.currentContext!.findAncestorWidgetOfExactType<TabOverviewOverlay>(), isNull);

      // Open overview
      controller.openOverview();
      await tester.pumpAndSettle();

      // Both Home and Settings cards should display real RawImage snapshots
      expect(find.byType(RawImage), findsNWidgets(2));

      // Close Settings tab in overview
      controller.closeTab(1);
      await tester.pumpAndSettle();

      // Settings snapshot must be released, Home snapshot still preserved
      expect(mgr.hasSnapshot('settings_page'), isFalse);
      expect(mgr.hasSnapshot('single_home'), isTrue);

      // Move Home tab to a new controller (simulating cross-pane move)
      final rightController = TabPaneController(name: 'right_pane');
      controller.moveTabTo(rightController, homeTab);
      // Home tab ID is preserved and its snapshot remains in cache
      expect(mgr.hasSnapshot('single_home'), isTrue);

      // Turning preview OFF clears all snapshots safely
      appdata.settings['tabPreviewEnabled'] = false;
      await tester.pump();
      expect(mgr.hasSnapshot('single_home'), isFalse);

      appdata.settings['tabPreviewEnabled'] = true;
      mgr.clear();
    });

    testWidgets('Tab overview card aspect ratio reflects real viewport, avoids center-cropping, and coexists with different ratios', (tester) async {
      appdata.settings['tabPreviewEnabled'] = true;
      final mgr = TabSnapshotManager.instance;
      mgr.clear();

      final tallTab = TabItem(
        id: 'tall_tab',
        title: 'Tall Portrait Page',
        initialWidget: const Text('Tall Content'),
      );
      final wideTab = TabItem(
        id: 'wide_tab',
        title: 'Wide Landscape Page',
        initialWidget: const Text('Wide Content'),
      );

      final controller = TabPaneController(
        name: 'ratio_pane',
        initialTabs: [tallTab, wideTab],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabPaneWidget(
                controller: controller,
                showTabBar: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.openOverview();
      await tester.pumpAndSettle();

      // Set snapshots with distinct portrait and landscape aspect ratios
      mgr.registerTab('tall_tab');
      mgr.registerTab('wide_tab');
      final tallImg = await createTestImage(185, 400); // aspect ratio ~ 0.4625
      final wideImg = await createTestImage(400, 250); // aspect ratio = 1.6
      mgr.setSnapshot('tall_tab', tallImg);
      mgr.setSnapshot('wide_tab', wideImg);
      await tester.pumpAndSettle();

      // Find all RawImage widgets rendered inside TabOverviewOverlay
      final rawImageWidgets = tester.widgetList<RawImage>(
        find.descendant(
          of: find.byType(TabOverviewOverlay),
          matching: find.byType(RawImage),
        ),
      ).toList();

      expect(rawImageWidgets.length, 2);
      for (final rawImg in rawImageWidgets) {
        // Assert BoxFit.cover and Alignment.topCenter fill fixed 3:4 box proportionally without stretching
        expect(rawImg.fit, equals(BoxFit.cover));
        expect(rawImg.alignment, equals(Alignment.topCenter));
      }

      // Assert AspectRatio widgets unify to fixed 3:4 (0.75) regardless of portrait/landscape snapshot
      final aspectRatios = tester.widgetList<AspectRatio>(
        find.descendant(
          of: find.byType(TabOverviewOverlay),
          matching: find.byType(AspectRatio),
        ),
      ).map((w) => w.aspectRatio).toList();

      expect(aspectRatios.length, 2);
      expect(aspectRatios.every((r) => (r - 0.75).abs() < 0.01), isTrue);

      mgr.clear();
    });

    testWidgets('TabOverview enforces uniform fixed 3:4 preview box even on extreme snapshot ratios', (tester) async {
      final mgr = TabSnapshotManager.instance;
      mgr.clear();
      appdata.settings['tabPreviewEnabled'] = true;

      final controller = TabPaneController(
        name: 'ratio_unclamped_pane',
        initialTabs: [
          TabItem(id: 'tab_extreme_tall', title: 'Tall Tab', initialWidget: const Text('Tall')),
          TabItem(id: 'tab_extreme_wide', title: 'Wide Tab', initialWidget: const Text('Wide')),
        ],
      );

      // Create synthetic images with extreme ratios (0.2 and 3.0)
      final tallImg = await createTestImage(100, 500); // aspect ratio = 0.2
      final wideImg = await createTestImage(600, 200); // aspect ratio = 3.0
      mgr.registerTab('tab_extreme_tall');
      mgr.registerTab('tab_extreme_wide');
      mgr.setSnapshot('tab_extreme_tall', tallImg);
      mgr.setSnapshot('tab_extreme_wide', wideImg);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabOverviewOverlay(
              controller: controller,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final aspectRatios = tester.widgetList<AspectRatio>(
        find.descendant(
          of: find.byType(TabOverviewOverlay),
          matching: find.byType(AspectRatio),
        ),
      ).map((w) => w.aspectRatio).toList();

      expect(aspectRatios.length, 2);
      expect(aspectRatios.every((r) => (r - 0.75).abs() < 0.01), isTrue);

      // Verify ConstrainedBox constraints with maxHeight: 520 and identical rendered card heights
      final constrainedBoxes = tester.widgetList<ConstrainedBox>(
        find.descendant(
          of: find.byType(TabOverviewOverlay),
          matching: find.byWidgetPredicate(
            (w) => w is ConstrainedBox && w.constraints.maxHeight == 520,
          ),
        ),
      );
      expect(constrainedBoxes.length, greaterThanOrEqualTo(2));

      final tallCardRect = tester.getRect(
        find.descendant(
          of: find.byKey(const ValueKey('dismiss_tab_extreme_tall')),
          matching: find.byType(Material),
        ).first,
      );
      final wideCardRect = tester.getRect(
        find.descendant(
          of: find.byKey(const ValueKey('dismiss_tab_extreme_wide')),
          matching: find.byType(Material),
        ).first,
      );
      expect((tallCardRect.height - wideCardRect.height).abs(), lessThan(0.5));
      expect((tallCardRect.width / tallCardRect.height - 0.75).abs(), lessThan(0.01));

      mgr.clear();
    });

    testWidgets('Responsive grid holds 2 columns on narrow phones and expands on wide viewports', (tester) async {
      final controller = TabPaneController(
        name: 'fixed_two_cols_pane',
        initialTabs: [
          TabItem(id: 'c1', title: 'Card 1', initialWidget: const Text('1')),
          TabItem(id: 'c2', title: 'Card 2', initialWidget: const Text('2')),
          TabItem(id: 'c3', title: 'Card 3', initialWidget: const Text('3')),
        ],
      );

      // 1. Narrow viewport (300px width) -> fixed 2 columns (never degrades to 1)
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 600,
              child: TabPaneWidget(controller: controller, showTabBar: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      controller.openOverview();
      await tester.pumpAndSettle();

      final narrowGrid = tester.widget<MasonryGridView>(
        find.descendant(
          of: find.byType(TabOverviewOverlay),
          matching: find.byType(MasonryGridView),
        ),
      );
      final narrowSliver = narrowGrid.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount;
      expect(narrowSliver.crossAxisCount, 2);
      controller.closeOverview();
      await tester.pumpAndSettle();

      // 2. Mobile portrait viewport (390px width) -> fixed 2 columns
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 390,
              height: 844,
              child: TabPaneWidget(controller: controller, showTabBar: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      controller.openOverview();
      await tester.pumpAndSettle();

      final mobileGrid = tester.widget<MasonryGridView>(
        find.descendant(
          of: find.byType(TabOverviewOverlay),
          matching: find.byType(MasonryGridView),
        ),
      );
      final mobileSliver = mobileGrid.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount;
      expect(mobileSliver.crossAxisCount, 2);
      controller.closeOverview();
      await tester.pumpAndSettle();

      // 3. Desktop wide viewport (1200px width, adaptive) -> expands to 7 columns (capped at 8)
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1200,
              height: 800,
              child: TabPaneWidget(controller: controller, showTabBar: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      controller.openOverview();
      await tester.pumpAndSettle();

      final wideGrid = tester.widget<MasonryGridView>(
        find.descendant(
          of: find.byType(TabOverviewOverlay),
          matching: find.byType(MasonryGridView),
        ),
      );
      final wideSliver = wideGrid.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount;
      expect(wideSliver.crossAxisCount, 7);
    });

    testWidgets('Phase 4B-2: TabOverview manual restore workspace UI interaction & tabLastSession retention', (tester) async {
      addTearDown(() {
        TabSessionManager.instance.resetForTest(isWritingProtected: true);
        TabRouter.singlePaneController = null;
      });
      TabSessionManager.instance.resetForTest(isWritingProtected: false);
      TabRouter.ensureSessionProvidersInitialized();

      final controller = TabPaneController(
        name: 'test_pane',
        initialTabs: [TabItem(id: 'home_tab', title: 'Home', isHydrated: true)],
      );
      TabRouter.singlePaneController = controller;

      // Prepare tabLastSession with valid business tabs
      final backupSession = TabWorkingSession(
        isDualPane: false,
        singlePane: TabPaneSessionData(
          paneName: 'test_pane',
          activeIndex: 1,
          isHomeActive: false,
          activeTabId: 'backup_comic_tab',
          tabs: [
            TabSessionEntry(
              id: 'backup_comic_tab',
              intent: const TabIntent(
                type: 'comic',
                title: 'Restored Comic',
                sourceKey: 'p4b_source',
                params: {'cid': 'c_restored', 'sourceKey': 'p4b_source'},
              ),
              snapshot: const TabProgressSnapshot(page: 5),
              originPane: 'left',
            ),
            TabSessionEntry(
              id: 'backup_reader_tab',
              intent: const TabIntent(
                type: 'reader',
                title: 'Restored Reader',
                sourceKey: 'p4b_source',
                params: {'cid': 'r_restored', 'sourceKey': 'p4b_source'},
              ),
              snapshot: const TabProgressSnapshot(ep: 2, page: 12),
              originPane: 'right',
            ),
          ],
        ),
      );
      appdata.tabLastSession = backupSession.toJson();
      expect(TabSessionManager.instance.hasRestorableLastSession, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 600,
              child: TabPaneWidget(controller: controller, showTabBar: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open overview
      controller.openOverview();
      await tester.pumpAndSettle();

      // 1. Verify "Restore Previous Workspace" button is visible
      final restoreBtnFinder = find.byKey(const ValueKey('overview_restore_last_session'));
      expect(restoreBtnFinder, findsOneWidget);

      // 2. Click the button to restore
      await tester.tap(restoreBtnFinder);
      await tester.pumpAndSettle();

      // Verify business tabs are restored into controller
      expect(controller.tabs.length, 3);
      final restoredComic = controller.tabs.firstWhere((t) => t.id == 'backup_comic_tab');
      final restoredReader = controller.tabs.firstWhere((t) => t.id == 'backup_reader_tab');

      expect(restoredComic.progressSnapshot?.page, 5);
      expect(restoredComic.originPane, 'left');

      expect(restoredReader.progressSnapshot?.ep, 2);
      expect(restoredReader.progressSnapshot?.page, 12);
      expect(restoredReader.originPane, 'right');
      expect(restoredReader.isHydrated, isFalse);

      // 3. Verify appdata.tabLastSession is still retained (hasRestorableLastSession == true)
      expect(appdata.tabLastSession, isNotNull);
      expect(TabSessionManager.instance.hasRestorableLastSession, isTrue);

      // 4. User closes the restored comic tab
      final comicIdx = controller.tabs.indexOf(restoredComic);
      controller.closeTab(comicIdx);
      expect(controller.tabs.any((t) => t.id == 'backup_comic_tab'), isFalse);

      // Re-click restore button
      await tester.tap(restoreBtnFinder);
      await tester.pumpAndSettle();

      // Verify backup_comic_tab is recovered again!
      expect(controller.tabs.any((t) => t.id == 'backup_comic_tab'), isTrue);
    });
  });

  group('Phase 2: Tab Overview Multi-task Card Size & Snapshot Aspect Ratio Geometry Tests', () {
    testWidgets('1. Mobile narrow portrait (375x812) adapts columns across modes with safe interactive areas and fixed 3:4 snapshot', (tester) async {
      appdata.settings['tabPreviewEnabled'] = true;
      final mgr = TabSnapshotManager.instance;
      mgr.clear();

      final t1 = TabItem(
        id: 'phone_tab_1',
        title: 'Phone Tab 1',
        initialWidget: const Text('Content 1'),
      );
      final t2 = TabItem(
        id: 'phone_tab_2',
        title: 'Phone Tab 2',
        initialWidget: const Text('Content 2'),
      );

      final controller = TabPaneController(
        name: 'phone_pane',
        initialTabs: [t1, t2],
      );

      final phoneImg = await createTestImage(360, 800); // standard phone ratio 0.45
      mgr.registerTab('phone_tab_1');
      mgr.setSnapshot('phone_tab_1', phoneImg);

      Widget buildPhoneHarness() {
        return MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 375,
              height: 812,
              child: TabOverviewOverlay(
                controller: controller,
                reserveWindowButtons: false,
              ),
            ),
          ),
        );
      }

      // 375dp (pad=20, gap=8): compact=3x113.0, adaptive=2x173.5, large=2x173.5
      final expectedByMode = <String, ({int cols, double cardWidth})>{
        'compact': (cols: 3, cardWidth: 113.0),
        'adaptive': (cols: 2, cardWidth: 173.5),
        'large': (cols: 2, cardWidth: 173.5),
      };
      for (final mode in ['compact', 'adaptive', 'large']) {
        final spec = expectedByMode[mode]!;
        appdata.settings['tabCardSize'] = mode;
        await tester.pumpWidget(buildPhoneHarness());
        await tester.pumpAndSettle();

        // 1. Zero RenderFlex overflow or layout exceptions
        expect(tester.takeException(), isNull);

        // 2. Column count adapts by card size mode on 375dp
        final grid = tester.widget<MasonryGridView>(find.byType(MasonryGridView));
        final delegate = grid.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount;
        expect(delegate.crossAxisCount, equals(spec.cols), reason: 'Mode $mode should use ${spec.cols} columns on 375px');

        // 3. Card Material width matches responsive formula
        final cardMaterials = tester.widgetList<Material>(
          find.descendant(
            of: find.byType(MasonryGridView),
            matching: find.byType(Material),
          ),
        );
        final cardWidth = tester.getSize(find.byWidget(cardMaterials.first)).width;
        expect((cardWidth - spec.cardWidth).abs(), lessThan(1.5), reason: 'Mode $mode card width should be approx ${spec.cardWidth}px');

        // 4. Close button touch target size >= 32x32 (32 in compact cards, 36 otherwise)
        final closeFinder = find.byKey(ValueKey('overview_close_${t1.id}'));
        expect(closeFinder, findsOneWidget);
        final closeSize = tester.getSize(closeFinder);
        expect(closeSize.width, greaterThanOrEqualTo(32.0));
        expect(closeSize.height, greaterThanOrEqualTo(32.0));

        // 5. Snapshot RawImage fits with BoxFit.cover and Alignment.topCenter into fixed 3:4 box
        final rawFinder = find.byType(RawImage);
        expect(rawFinder, findsOneWidget);
        final raw = tester.widget<RawImage>(rawFinder);
        expect(raw.fit, equals(BoxFit.cover));
        expect(raw.alignment, equals(Alignment.topCenter));

        // Preview height is strictly cardWidth / 0.75 regardless of 360:800 snapshot
        final t1CardSize = tester.getSize(find.byWidget(cardMaterials.first));
        expect((t1CardSize.height - (spec.cardWidth / 0.75)).abs(), lessThan(1.5));
        expect(t1CardSize.height, lessThanOrEqualTo(520.0));
      }

      // 6. Interactive test: clicking close button closes tab
      await tester.tap(find.byKey(ValueKey('overview_close_${t2.id}')));
      await tester.pumpAndSettle();
      expect(controller.tabs.length, equals(1));
      expect(controller.tabs.any((t) => t.id == 'phone_tab_2'), isFalse);

      appdata.settings['tabCardSize'] = 'adaptive';
      mgr.clear();
    });

    testWidgets('2. Dual-pane local panel width (420x800 in 1200x800 window) strictly obeys local constraints', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final controller = TabPaneController(
        name: 'left_dual_pane',
        initialTabs: [
          TabItem(id: 'dp1', title: 'Dual Tab 1', initialWidget: const Text('1')),
          TabItem(id: 'dp2', title: 'Dual Tab 2', initialWidget: const Text('2')),
        ],
      );

      Widget buildDualPaneHarness() {
        return MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 420,
              height: 800,
              child: TabOverviewOverlay(
                controller: controller,
                reserveWindowButtons: false,
              ),
            ),
          ),
        );
      }

      // At local 420dp (pad=20, gap=8): compact=3x128.0, adaptive=3x128.0, large=2x196.0.
      // If it had mistakenly used 1200px window width, it would have been 8/7/6 columns.
      final expectedByMode = <String, ({int cols, double cardWidth})>{
        'compact': (cols: 3, cardWidth: 128.0),
        'adaptive': (cols: 3, cardWidth: 128.0),
        'large': (cols: 2, cardWidth: 196.0),
      };
      for (final mode in ['compact', 'adaptive', 'large']) {
        final spec = expectedByMode[mode]!;
        appdata.settings['tabCardSize'] = mode;
        await tester.pumpWidget(buildDualPaneHarness());
        await tester.pumpAndSettle();

        final grid = tester.widget<MasonryGridView>(find.byType(MasonryGridView));
        final delegate = grid.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount;
        expect(delegate.crossAxisCount, equals(spec.cols));

        final cardMaterials = tester.widgetList<Material>(
          find.descendant(
            of: find.byType(MasonryGridView),
            matching: find.byType(Material),
          ),
        );
        final cardWidth = tester.getSize(find.byWidget(cardMaterials.first)).width;
        expect((cardWidth - spec.cardWidth).abs(), lessThan(1.5));
      }

      appdata.settings['tabCardSize'] = 'adaptive';
    });

    testWidgets('3. Intermediate and wide screen breakpoints (800dp, 1200dp, 1440dp) cap columns, respect min/max card widths, and center grid', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final controller = TabPaneController(
        name: 'intermediate_wide_pane',
        initialTabs: List.generate(
          9,
          (i) => TabItem(id: 'w_tab_$i', title: 'Tab $i', initialWidget: Text('$i')),
        ),
      );

      Widget buildViewportHarness(double width) {
        return MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: width,
              height: 900,
              child: TabOverviewOverlay(
                controller: controller,
                reserveWindowButtons: false,
              ),
            ),
          ),
        );
      }

      double getCardMaterialWidth() {
        final cardMaterials = tester.widgetList<Material>(
          find.descendant(
            of: find.byType(MasonryGridView),
            matching: find.byType(Material),
          ),
        );
        return tester.getSize(find.byWidget(cardMaterials.first)).width;
      }

      int getGridColumns() {
        final grid = tester.widget<MasonryGridView>(find.byType(MasonryGridView));
        return (grid.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount).crossAxisCount;
      }

      void expectRowLayoutAndCentering(
        double viewportWidth,
        double expectedGridWidth,
        int expectedCols,
      ) {
        final gridRect = tester.getRect(find.byType(MasonryGridView));
        expect(gridRect.width, closeTo(expectedGridWidth, 0.5));
        expect(gridRect.right, lessThanOrEqualTo(viewportWidth + 0.5));
        expect(gridRect.left, closeTo((viewportWidth - expectedGridWidth) / 2.0, 0.5));

        final c0Rect = tester.getRect(
          find.descendant(of: find.byKey(const ValueKey('dismiss_w_tab_0')), matching: find.byType(Material)).first,
        );
        var prevRight = c0Rect.right;
        for (var i = 1; i < expectedCols; i++) {
          final ciRect = tester.getRect(
            find.descendant(of: find.byKey(ValueKey('dismiss_w_tab_$i')), matching: find.byType(Material)).first,
          );
          expect((c0Rect.top - ciRect.top).abs(), lessThan(1.0));
          expect(ciRect.left, greaterThanOrEqualTo(prevRight));
          prevRight = ciRect.right;
        }
        final wrapRect = tester.getRect(
          find.descendant(of: find.byKey(ValueKey('dismiss_w_tab_$expectedCols')), matching: find.byType(Material)).first,
        );
        expect(wrapRect.top, greaterThan(c0Rect.bottom));
      }

      final breakpointSpecs = <double, Map<String, ({int cols, int maxCols, double gridWidth, double cardWidth, double minW, double maxW})>>{
        800.0: {
          'compact': (cols: 6, maxCols: 8, gridWidth: 800.0, cardWidth: 712.0 / 6.0, minW: 112.0, maxW: 152.0),
          'adaptive': (cols: 5, maxCols: 8, gridWidth: 800.0, cardWidth: 144.8, minW: 128.0, maxW: 184.0),
          'large': (cols: 4, maxCols: 7, gridWidth: 800.0, cardWidth: 184.0, minW: 164.0, maxW: 230.0),
        },
        1200.0: {
          'compact': (cols: 8, maxCols: 8, gridWidth: 1200.0, cardWidth: 136.0, minW: 112.0, maxW: 152.0),
          'adaptive': (cols: 7, maxCols: 8, gridWidth: 1200.0, cardWidth: 1100.0 / 7.0, minW: 128.0, maxW: 184.0),
          'large': (cols: 6, maxCols: 7, gridWidth: 1200.0, cardWidth: 1112.0 / 6.0, minW: 164.0, maxW: 230.0),
        },
        1440.0: {
          'compact': (cols: 8, maxCols: 8, gridWidth: 1328.0, cardWidth: 152.0, minW: 112.0, maxW: 152.0),
          'adaptive': (cols: 8, maxCols: 8, gridWidth: 1440.0, cardWidth: 166.0, minW: 128.0, maxW: 184.0),
          'large': (cols: 7, maxCols: 7, gridWidth: 1440.0, cardWidth: 1340.0 / 7.0, minW: 164.0, maxW: 230.0),
        },
      };

      for (final entry in breakpointSpecs.entries) {
        final bp = entry.key;
        final widths = <String, double>{};
        for (final mode in ['compact', 'adaptive', 'large']) {
          final spec = entry.value[mode]!;
          appdata.settings['tabCardSize'] = mode;
          await tester.pumpWidget(buildViewportHarness(bp));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'No overflow at ${bp}dp ($mode)');
          final cols = getGridColumns();
          expect(cols, equals(spec.cols), reason: 'Cols mismatch at ${bp}dp ($mode)');
          expect(cols, lessThanOrEqualTo(spec.maxCols));
          final cardW = getCardMaterialWidth();
          expect((cardW - spec.cardWidth).abs(), lessThan(1.5), reason: 'Card width mismatch at ${bp}dp ($mode)');
          expect(cardW, greaterThanOrEqualTo(spec.minW - 0.5));
          expect(cardW, lessThanOrEqualTo(spec.maxW + 0.5));
          expectRowLayoutAndCentering(bp, spec.gridWidth, spec.cols);
          widths[mode] = cardW;
        }

        expect(widths['compact']!, lessThan(widths['adaptive']!));
        expect(widths['adaptive']!, lessThan(widths['large']!));
      }

      appdata.settings['tabCardSize'] = 'adaptive';
    });

    testWidgets('4. Ultra-wide screens (2400x1200 & 3000x1200) enforce column caps (8/8/7), cap card widths, and stay centered', (tester) async {
      tester.view.physicalSize = const Size(3000, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final controller = TabPaneController(
        name: 'ultra_wide_pane',
        initialTabs: List.generate(
          10,
          (i) => TabItem(id: 'uw_$i', title: 'Ultra $i', initialWidget: Text('$i')),
        ),
      );

      Widget buildUltraHarness(double width) {
        return MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: width,
              height: 1200,
              child: TabOverviewOverlay(
                controller: controller,
                reserveWindowButtons: false,
              ),
            ),
          ),
        );
      }

      // 1. Compact mode (cap 8 cols, maxWidth: 152.0, gridWidth: 1328.0)
      appdata.settings['tabCardSize'] = 'compact';
      await tester.pumpWidget(buildUltraHarness(2400));
      await tester.pumpAndSettle();
      final compactGrid2400 = tester.widget<MasonryGridView>(find.byType(MasonryGridView));
      expect((compactGrid2400.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount).crossAxisCount, 8);
      final compactRect2400 = tester.getRect(find.byType(MasonryGridView));
      expect(compactRect2400.width, closeTo(1328.0, 0.5));
      expect(compactRect2400.left, closeTo((2400.0 - 1328.0) / 2.0, 0.5));
      final compactCards2400 = tester.widgetList<Material>(
        find.descendant(of: find.byType(MasonryGridView), matching: find.byType(Material)),
      );
      final compactWidth2400 = tester.getSize(find.byWidget(compactCards2400.first)).width;
      expect((compactWidth2400 - 152.0).abs(), lessThan(1.5));
      expect(compactWidth2400, lessThanOrEqualTo(152.0));

      await tester.pumpWidget(buildUltraHarness(3000));
      await tester.pumpAndSettle();
      final compactGrid3000 = tester.widget<MasonryGridView>(find.byType(MasonryGridView));
      expect((compactGrid3000.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount).crossAxisCount, 8);
      final compactRect3000 = tester.getRect(find.byType(MasonryGridView));
      expect(compactRect3000.left, closeTo((3000.0 - 1328.0) / 2.0, 0.5));
      final compactCards3000 = tester.widgetList<Material>(
        find.descendant(of: find.byType(MasonryGridView), matching: find.byType(Material)),
      );
      final compactWidth3000 = tester.getSize(find.byWidget(compactCards3000.first)).width;
      expect((compactWidth3000 - 152.0).abs(), lessThan(1.5));
      expect((compactWidth2400 - compactWidth3000).abs(), lessThan(0.01)); // zero growth!

      // 2. Adaptive mode (cap 8 cols, maxWidth: 184.0, gridWidth: 1584.0)
      appdata.settings['tabCardSize'] = 'adaptive';
      await tester.pumpWidget(buildUltraHarness(2400));
      await tester.pumpAndSettle();
      final adaptiveGrid2400 = tester.widget<MasonryGridView>(find.byType(MasonryGridView));
      expect((adaptiveGrid2400.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount).crossAxisCount, 8);
      final adaptiveRect2400 = tester.getRect(find.byType(MasonryGridView));
      expect(adaptiveRect2400.width, closeTo(1584.0, 0.5));
      expect(adaptiveRect2400.left, closeTo((2400.0 - 1584.0) / 2.0, 0.5));
      final adaptiveCards2400 = tester.widgetList<Material>(
        find.descendant(of: find.byType(MasonryGridView), matching: find.byType(Material)),
      );
      final adaptiveWidth2400 = tester.getSize(find.byWidget(adaptiveCards2400.first)).width;
      expect((adaptiveWidth2400 - 184.0).abs(), lessThan(1.5));
      expect(adaptiveWidth2400, lessThanOrEqualTo(184.0));

      await tester.pumpWidget(buildUltraHarness(3000));
      await tester.pumpAndSettle();
      final adaptiveGrid3000 = tester.widget<MasonryGridView>(find.byType(MasonryGridView));
      expect((adaptiveGrid3000.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount).crossAxisCount, 8);
      final adaptiveRect3000 = tester.getRect(find.byType(MasonryGridView));
      expect(adaptiveRect3000.left, closeTo((3000.0 - 1584.0) / 2.0, 0.5));
      final adaptiveCards3000 = tester.widgetList<Material>(
        find.descendant(of: find.byType(MasonryGridView), matching: find.byType(Material)),
      );
      final adaptiveWidth3000 = tester.getSize(find.byWidget(adaptiveCards3000.first)).width;
      expect((adaptiveWidth3000 - 184.0).abs(), lessThan(1.5));
      expect((adaptiveWidth2400 - adaptiveWidth3000).abs(), lessThan(0.01)); // zero growth!

      // 3. Large mode (cap 7 cols, maxWidth: 230.0, gridWidth: 1710.0)
      appdata.settings['tabCardSize'] = 'large';
      await tester.pumpWidget(buildUltraHarness(2400));
      await tester.pumpAndSettle();
      final largeGrid2400 = tester.widget<MasonryGridView>(find.byType(MasonryGridView));
      expect((largeGrid2400.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount).crossAxisCount, 7);
      final largeRect2400 = tester.getRect(find.byType(MasonryGridView));
      expect(largeRect2400.width, closeTo(1710.0, 0.5));
      expect(largeRect2400.left, closeTo((2400.0 - 1710.0) / 2.0, 0.5));
      final largeCards2400 = tester.widgetList<Material>(
        find.descendant(of: find.byType(MasonryGridView), matching: find.byType(Material)),
      );
      final largeWidth2400 = tester.getSize(find.byWidget(largeCards2400.first)).width;
      expect((largeWidth2400 - 230.0).abs(), lessThan(1.5));
      expect(largeWidth2400, lessThanOrEqualTo(230.0));

      await tester.pumpWidget(buildUltraHarness(3000));
      await tester.pumpAndSettle();
      final largeGrid3000 = tester.widget<MasonryGridView>(find.byType(MasonryGridView));
      expect((largeGrid3000.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount).crossAxisCount, 7);
      final largeRect3000 = tester.getRect(find.byType(MasonryGridView));
      expect(largeRect3000.left, closeTo((3000.0 - 1710.0) / 2.0, 0.5));
      final largeCards3000 = tester.widgetList<Material>(
        find.descendant(of: find.byType(MasonryGridView), matching: find.byType(Material)),
      );
      final largeWidth3000 = tester.getSize(find.byWidget(largeCards3000.first)).width;
      expect((largeWidth3000 - 230.0).abs(), lessThan(1.5));
      expect((largeWidth2400 - largeWidth3000).abs(), lessThan(0.01)); // zero growth!

      // 4. Strict gradient: compact (152) < adaptive (184) < large (230)
      expect(compactWidth2400, lessThan(adaptiveWidth2400));
      expect(adaptiveWidth2400, lessThan(largeWidth2400));

      appdata.settings['tabCardSize'] = 'adaptive';
    });

    testWidgets('5. Memory configuration read and remount update verification', (tester) async {
      final controller = TabPaneController(
        name: 'card_size_pane',
        initialTabs: [
          TabItem(id: 'cs_tab_1', title: 'Card 1', initialWidget: const Text('1')),
          TabItem(id: 'cs_tab_2', title: 'Card 2', initialWidget: const Text('2')),
          TabItem(id: 'cs_tab_3', title: 'Card 3', initialWidget: const Text('3')),
          TabItem(id: 'cs_tab_4', title: 'Card 4', initialWidget: const Text('4')),
        ],
      );

      Widget buildTestHarness() {
        return MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 1200,
              child: TabOverviewOverlay(controller: controller),
            ),
          ),
        );
      }

      double getCardMaterialWidth() {
        final cardMaterials = tester.widgetList<Material>(
          find.descendant(
            of: find.byType(MasonryGridView),
            matching: find.byType(Material),
          ),
        );
        return tester.getSize(find.byWidget(cardMaterials.first)).width;
      }

      // Mode A: Compact at 800dp (6 cols -> 118.7)
      appdata.settings['tabCardSize'] = 'compact';
      await tester.pumpWidget(buildTestHarness());
      await tester.pumpAndSettle();

      final compactGrid = tester.widget<MasonryGridView>(find.byType(MasonryGridView));
      final compactDelegate = compactGrid.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount;
      expect(compactDelegate.crossAxisCount, 6);
      final compactCardWidth = getCardMaterialWidth();
      expect((compactCardWidth - (712.0 / 6.0)).abs(), lessThan(1.5));

      // Mode B: Adaptive at 800dp (5 cols -> 144.8)
      appdata.settings['tabCardSize'] = 'adaptive';
      await tester.pumpWidget(buildTestHarness());
      await tester.pumpAndSettle();

      final adaptiveGrid = tester.widget<MasonryGridView>(find.byType(MasonryGridView));
      final adaptiveDelegate = adaptiveGrid.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount;
      expect(adaptiveDelegate.crossAxisCount, 5);
      final adaptiveCardWidth = getCardMaterialWidth();
      expect((adaptiveCardWidth - 144.8).abs(), lessThan(1.5));

      // Mode C: Large at 800dp (4 cols -> 184.0)
      appdata.settings['tabCardSize'] = 'large';
      await tester.pumpWidget(buildTestHarness());
      await tester.pumpAndSettle();

      final largeGrid = tester.widget<MasonryGridView>(find.byType(MasonryGridView));
      final largeDelegate = largeGrid.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount;
      expect(largeDelegate.crossAxisCount, 4);
      final largeCardWidth = getCardMaterialWidth();
      expect((largeCardWidth - 184.0).abs(), lessThan(1.5));

      // Assert clear distinguishable hierarchy
      expect(compactCardWidth, lessThan(adaptiveCardWidth));
      expect(adaptiveCardWidth, lessThan(largeCardWidth));

      // Verify persistence reading from appdata
      expect(appdata.settings['tabCardSize'], equals('large'));
      expect(appdata.settings.tabCardSize, equals('large'));

      // Clean up setting
      appdata.settings['tabCardSize'] = 'adaptive';
    });

    testWidgets('6. Fixed 3:4 card preview geometry holds uniformly across diverse snapshot ratios with real ui.Image', (tester) async {
      appdata.settings['tabPreviewEnabled'] = true;
      final mgr = TabSnapshotManager.instance;
      mgr.clear();

      final wideTab = TabItem(
        id: 'wide_geom_tab',
        title: 'Wide 16:9 Page',
        initialWidget: const Text('Wide'),
      );
      final tabletTab = TabItem(
        id: 'tablet_geom_tab',
        title: 'Tablet 3:4 Page',
        initialWidget: const Text('Tablet'),
      );
      final tallTab = TabItem(
        id: 'tall_geom_tab',
        title: 'Phone 9:20 Page',
        initialWidget: const Text('Phone'),
      );
      final superTallTab = TabItem(
        id: 'supertall_geom_tab',
        title: 'Super Tall Strip Page',
        initialWidget: const Text('Tall'),
      );

      final controller = TabPaneController(
        name: 'geom_pane',
        initialTabs: [wideTab, tabletTab, tallTab, superTallTab],
      );

      // Create real images with distinct aspect ratios
      final wideImg = await createTestImage(1280, 720); // ratio = 16:9 ≈ 1.7778
      final tabletImg = await createTestImage(768, 1024); // ratio = 0.75
      final tallImg = await createTestImage(360, 800); // ratio = 0.45
      final superTallImg = await createTestImage(200, 800); // ratio = 0.25

      mgr.registerTab('wide_geom_tab');
      mgr.registerTab('tablet_geom_tab');
      mgr.registerTab('tall_geom_tab');
      mgr.registerTab('supertall_geom_tab');

      mgr.setSnapshot('wide_geom_tab', wideImg);
      mgr.setSnapshot('tablet_geom_tab', tabletImg);
      mgr.setSnapshot('tall_geom_tab', tallImg);
      mgr.setSnapshot('supertall_geom_tab', superTallImg);

      appdata.settings['tabCardSize'] = 'adaptive';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 1200,
              child: TabOverviewOverlay(controller: controller),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // In 800px width with adaptive: 5 columns -> (800 - 28 - 4 * 12) / 5 = 144.8dp -> 144.8 / 0.75 = 193.07dp.
      const expectedCardWidth = 144.8;
      const expectedCardHeight = expectedCardWidth / 0.75;

      final rawImages = tester.widgetList<RawImage>(find.byType(RawImage)).toList();
      expect(rawImages.length, 4);

      for (final img in rawImages) {
        // Assert all snapshots fill fixed preview box proportionally without distortion
        expect(img.fit, BoxFit.cover);
        expect(img.alignment, Alignment.topCenter);
      }

      // Verify all 4 cards have identical fixed 3:4 preview box dimensions
      for (final key in [
        'dismiss_wide_geom_tab',
        'dismiss_tablet_geom_tab',
        'dismiss_tall_geom_tab',
        'dismiss_supertall_geom_tab',
      ]) {
        final cardFinder = find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(Material),
        );
        final cardSize = tester.getSize(cardFinder.first);
        expect((cardSize.width - expectedCardWidth).abs(), lessThan(1.5));
        expect((cardSize.height - expectedCardHeight).abs(), lessThan(1.5));
        expect((cardSize.width / cardSize.height - 0.75).abs(), lessThan(0.01));
      }

      mgr.clear();
    });

    testWidgets('7. Reader (tall portrait) & ComicDetails (landscape) share identical 3:4 card height and fixed external header row', (tester) async {
      appdata.settings['tabPreviewEnabled'] = true;
      final mgr = TabSnapshotManager.instance;
      mgr.clear();

      final readerTab = TabItem(
        id: 'tab_reader_coexist',
        title: 'Reader Page',
        initialWidget: const Text('Reader Content'),
        intent: const TabIntent(
          type: 'reader',
          title: 'Reader Page',
          params: {'ep': 1, 'page': 5},
        ),
      );
      final comicTab = TabItem(
        id: 'tab_comic_coexist',
        title: 'Comic Details Page',
        initialWidget: const Text('Comic Details Content'),
        intent: const TabIntent(
          type: 'comic',
          title: 'Comic Details Page',
        ),
      );

      final controller = TabPaneController(
        name: 'coexist_pane',
        initialTabs: [readerTab, comicTab],
      );

      // Create vertical reader image (360x800) and landscape comic details image (1280x720)
      final readerImg = await createTestImage(360, 800);
      final comicImg = await createTestImage(1280, 720);

      mgr.registerTab('tab_reader_coexist');
      mgr.registerTab('tab_comic_coexist');
      mgr.setSnapshot('tab_reader_coexist', readerImg);
      mgr.setSnapshot('tab_comic_coexist', comicImg);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 1200,
              child: TabOverviewOverlay(controller: controller),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final readerOuterRect = tester.getRect(find.byKey(const ValueKey('dismiss_tab_reader_coexist')));
      final comicOuterRect = tester.getRect(find.byKey(const ValueKey('dismiss_tab_comic_coexist')));

      final readerCardFinder = find.descendant(
        of: find.byKey(const ValueKey('dismiss_tab_reader_coexist')),
        matching: find.byType(Material),
      );
      final comicCardFinder = find.descendant(
        of: find.byKey(const ValueKey('dismiss_tab_comic_coexist')),
        matching: find.byType(Material),
      );
      final readerCardRect = tester.getRect(readerCardFinder.first);
      final comicCardRect = tester.getRect(comicCardFinder.first);

      // Same row, equal width, equal fixed 3:4 preview height AND equal total card height
      expect((readerCardRect.top - comicCardRect.top).abs(), lessThan(1.0));
      expect(comicCardRect.left, greaterThanOrEqualTo(readerCardRect.right));
      expect(readerCardRect.width, closeTo(144.8, 1.0));
      expect(comicCardRect.width, closeTo(144.8, 1.0));
      expect(readerCardRect.height, closeTo(144.8 / 0.75, 1.0));
      expect((readerCardRect.height - comicCardRect.height).abs(), lessThan(0.5));
      expect((readerOuterRect.height - comicOuterRect.height).abs(), lessThan(0.5));

      // Header row is strictly below card body
      final readerHeaderFinder = find.byKey(const ValueKey('overview_card_header_tab_reader_coexist'));
      final comicHeaderFinder = find.byKey(const ValueKey('overview_card_header_tab_comic_coexist'));

      expect(readerHeaderFinder, findsOneWidget);
      expect(comicHeaderFinder, findsOneWidget);

      final readerHeaderRect = tester.getRect(readerHeaderFinder);
      final comicHeaderRect = tester.getRect(comicHeaderFinder);
      expect(readerHeaderRect.top, greaterThanOrEqualTo(readerCardRect.bottom));
      expect(comicHeaderRect.top, greaterThanOrEqualTo(comicCardRect.bottom));

      // Verify Header Row height of both cards is identical
      final readerHeaderHeight = readerHeaderRect.height;
      final comicHeaderHeight = comicHeaderRect.height;
      expect((readerHeaderHeight - comicHeaderHeight).abs(), lessThan(1.0));
      expect(readerHeaderHeight, greaterThan(25.0));
      expect(readerHeaderHeight, lessThan(45.0));

      // Verify Close buttons have identical dimensions (32x32 in compact mode at 144.8dp < 155dp)
      final readerCloseFinder = find.byKey(const ValueKey('overview_close_tab_reader_coexist'));
      final comicCloseFinder = find.byKey(const ValueKey('overview_close_tab_comic_coexist'));
      expect(tester.getSize(readerCloseFinder), equals(tester.getSize(comicCloseFinder)));
      expect(tester.getSize(readerCloseFinder).width, equals(32.0));
      expect(tester.getSize(readerCloseFinder).height, equals(32.0));

      mgr.clear();
    });

    testWidgets('8. Empty snapshot, pending state, and extreme ratios render safely without overflow', (tester) async {
      appdata.settings['tabPreviewEnabled'] = true;
      final mgr = TabSnapshotManager.instance;
      mgr.clear();

      final emptyTab = TabItem(
        id: 'tab_empty',
        title: 'Empty Snapshot Tab',
        initialWidget: const Text('Empty'),
      );
      final extremeTallTab = TabItem(
        id: 'tab_ext_tall',
        title: 'Extremely Tall Tab (0.1)',
        initialWidget: const Text('Tall'),
      );
      final extremeWideTab = TabItem(
        id: 'tab_ext_wide',
        title: 'Extremely Wide Tab (8.0)',
        initialWidget: const Text('Wide'),
      );

      final controller = TabPaneController(
        name: 'extreme_pane',
        initialTabs: [emptyTab, extremeTallTab, extremeWideTab],
      );

      mgr.registerTab('tab_empty');
      mgr.registerTab('tab_ext_tall');
      mgr.registerTab('tab_ext_wide');

      // tab_empty has no snapshot set
      final extTallImg = await createTestImage(50, 500); // ratio = 0.1
      final extWideImg = await createTestImage(800, 100); // ratio = 8.0
      mgr.setSnapshot('tab_ext_tall', extTallImg);
      mgr.setSnapshot('tab_ext_wide', extWideImg);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 1200,
              child: TabOverviewOverlay(controller: controller),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Zero exceptions / zero overflow
      expect(tester.takeException(), isNull);

      // Empty tab shows fallback preview icon
      expect(find.text('Empty Snapshot Tab'), findsOneWidget);
      expect(find.text('Extremely Tall Tab (0.1)'), findsOneWidget);
      expect(find.text('Extremely Wide Tab (8.0)'), findsOneWidget);

      mgr.clear();
    });

    testWidgets('9. Tab selection, closing, and search filter interaction in overview', (tester) async {
      final controller = TabPaneController(
        name: 'interactive_pane',
        initialTabs: [
          TabItem(id: 'int_1', title: 'Alpha Article', initialWidget: const Text('A')),
          TabItem(id: 'int_2', title: 'Beta Document', initialWidget: const Text('B')),
          TabItem(id: 'int_3', title: 'Gamma Comic', initialWidget: const Text('C')),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 1200,
              child: TabOverviewOverlay(controller: controller),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Search filtering
      await tester.enterText(find.byType(TextField).first, 'beta');
      await tester.pumpAndSettle();

      expect(find.text('Beta Document'), findsOneWidget);
      expect(find.text('Alpha Article'), findsNothing);
      expect(find.text('Gamma Comic'), findsNothing);

      // Clear search
      await tester.tap(find.byIcon(Icons.clear));
      await tester.pumpAndSettle();

      expect(find.text('Alpha Article'), findsOneWidget);
      expect(find.text('Beta Document'), findsOneWidget);
      expect(find.text('Gamma Comic'), findsOneWidget);

      // 2. Select card Alpha -> switches tab and closes overview
      await tester.tap(find.text('Alpha Article'));
      await tester.pumpAndSettle();

      expect(controller.isOverviewOpen, isFalse);
      expect(controller.activeTab?.id, equals('int_1'));

      // Re-open and close a tab
      controller.openOverview();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('overview_close_int_2')));
      await tester.pumpAndSettle();

      expect(controller.tabs.length, equals(2));
      expect(controller.tabs.any((t) => t.id == 'int_2'), isFalse);
    });

    testWidgets('10. Floating close button click isolation: closing non-active tab preserves activeTab and leaves overview open', (tester) async {
      final controller = TabPaneController(
        name: 'close_isolation_pane',
        initialTabs: [
          TabItem(id: 'iso_active', title: 'Active Tab', initialWidget: const Text('Active Tab Content')),
          TabItem(id: 'iso_other', title: 'Other Tab', initialWidget: const Text('Other Tab Content')),
        ],
      );

      // iso_active is at index 0 and active
      expect(controller.activeIndex, 0);
      expect(controller.activeTab?.id, 'iso_active');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 1200,
              child: TabPaneWidget(
                controller: controller,
                showTabBar: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.openOverview();
      await tester.pumpAndSettle();
      expect(controller.isOverviewOpen, isTrue);

      // Tap the close button on the NON-ACTIVE tab (iso_other)
      final closeBtnFinder = find.byKey(const ValueKey('overview_close_iso_other'));
      expect(closeBtnFinder, findsOneWidget);
      await tester.tap(closeBtnFinder);
      await tester.pumpAndSettle();

      // 1. iso_other is removed
      expect(controller.tabs.length, 1);
      expect(controller.tabs.any((t) => t.id == 'iso_other'), isFalse);

      // 2. iso_active is STILL the activeTab (not changed to iso_other or anything else)
      expect(controller.activeTab?.id, 'iso_active');
      expect(controller.activeIndex, 0);

      // 3. overview remains OPEN (closing did not trigger card selection or close overview)
      expect(controller.isOverviewOpen, isTrue);
    });

    testWidgets('11. Subtitle three-state (null, empty, populated) and narrow 375dp card overflow-free rendering', (tester) async {
      tester.view.physicalSize = const Size(375, 1000);
      tester.view.devicePixelRatio = 1.0;

      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final tNull = TabItem(
        id: 'sub_null',
        title: 'Title Null',
        subtitle: null,
        initialWidget: const Text('Null Sub Content'),
      );
      final tEmpty = TabItem(
        id: 'sub_empty',
        title: 'Title Empty',
        subtitle: '',
        initialWidget: const Text('Empty Sub Content'),
      );
      final tPopulated = TabItem(
        id: 'sub_pop',
        title: 'Title Populated',
        subtitle: 'Source EHentai Populated',
        initialWidget: const Text('Populated Sub Content'),
      );
      final tLong = TabItem(
        id: 'sub_long',
        title: 'Extremely Long Comic Title That Would Definitely Overflow If Not Configured Correctly With Ellipsis',
        subtitle: 'Extremely Long Subtitle Providing Detailed Source Information And Metadata That Must Fit Narrow Viewports',
        initialWidget: const Text('Long Content'),
      );

      final controller = TabPaneController(
        name: 'subtitle_test_pane',
        initialTabs: [tNull, tEmpty, tPopulated, tLong],
      );

      // Render in narrow 375dp mobile viewport (2 columns, each card width 167.5dp)
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 375,
              height: 1000,
              child: TabOverviewOverlay(
                controller: controller,
                reserveWindowButtons: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Zero RenderFlex overflow or layout exceptions
      expect(tester.takeException(), isNull);

      // 1. For tNull: subtitle is null -> only 1 Text widget in header (the title)
      final nullHeader = find.byKey(const ValueKey('overview_card_header_sub_null'));
      expect(nullHeader, findsOneWidget);
      final nullTexts = tester.widgetList<Text>(
        find.descendant(of: nullHeader, matching: find.byType(Text)),
      ).toList();
      expect(nullTexts.length, equals(1));
      expect(nullTexts.first.data, equals('Title Null'));

      // 2. For tEmpty: subtitle is empty string -> only 1 Text widget in header (the title)
      final emptyHeader = find.byKey(const ValueKey('overview_card_header_sub_empty'));
      expect(emptyHeader, findsOneWidget);
      final emptyTexts = tester.widgetList<Text>(
        find.descendant(of: emptyHeader, matching: find.byType(Text)),
      ).toList();
      expect(emptyTexts.length, equals(1));
      expect(emptyTexts.first.data, equals('Title Empty'));

      // 3. For tPopulated: subtitle is populated -> 2 Text widgets in header
      final popHeader = find.byKey(const ValueKey('overview_card_header_sub_pop'));
      expect(popHeader, findsOneWidget);
      final popTexts = tester.widgetList<Text>(
        find.descendant(of: popHeader, matching: find.byType(Text)),
      ).toList();
      expect(popTexts.length, equals(2));
      expect(popTexts[0].data, equals('Title Populated'));
      expect(popTexts[1].data, equals('Source EHentai Populated'));
      expect(popTexts[1].maxLines, equals(1));
      expect(popTexts[1].overflow, equals(TextOverflow.ellipsis));
      expect(popTexts[1].style?.fontSize, equals(10.5));

      // Verify subtitle is strictly positioned below title inside header
      final titleRect = tester.getRect(
        find.descendant(of: popHeader, matching: find.text('Title Populated')),
      );
      final subRect = tester.getRect(
        find.descendant(of: popHeader, matching: find.text('Source EHentai Populated')),
      );
      expect(subRect.top, greaterThanOrEqualTo(titleRect.bottom));

      // 4. Narrow 375dp card with extremely long title and subtitle:
      // Zero overflow already checked above; verify bookmark button can still be normally clicked
      final longBmFinder = find.byKey(const ValueKey('overview_bookmark_sub_long'));
      expect(longBmFinder, findsOneWidget);
      expect(TabBookmarkManager.instance.isTabBookmarked(tLong), isFalse);

      await tester.tap(longBmFinder);
      await tester.pumpAndSettle();

      expect(TabBookmarkManager.instance.isTabBookmarked(tLong), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('12. Bookmark button state toggle & event isolation on non-active tab', (tester) async {
      TabBookmarkManager.instance.clearAll();

      final tActive = TabItem(
        id: 'bm_active',
        title: 'Active Primary Tab',
        initialWidget: const Text('Active Tab Body'),
      );
      final tInactive = TabItem(
        id: 'bm_inactive',
        title: 'Inactive Background Tab',
        subtitle: 'Source Background',
        initialWidget: const Text('Inactive Tab Body'),
      );

      final controller = TabPaneController(
        name: 'bm_isolation_pane',
        initialTabs: [tActive, tInactive],
      );

      // tActive is active (index 0)
      controller.selectTab(0);
      expect(controller.activeIndex, 0);
      expect(controller.activeTab?.id, 'bm_active');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 800,
              child: TabPaneWidget(
                controller: controller,
                showTabBar: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      controller.openOverview();
      await tester.pumpAndSettle();
      expect(controller.isOverviewOpen, isTrue);

      final inactiveBmFinder = find.byKey(const ValueKey('overview_bookmark_bm_inactive'));
      expect(inactiveBmFinder, findsOneWidget);

      // 1. Verify initially not bookmarked before click
      expect(TabBookmarkManager.instance.isTabBookmarked(tInactive), isFalse);

      // 2. Click bookmark on the NON-ACTIVE tab
      await tester.tap(inactiveBmFinder);
      await tester.pumpAndSettle();

      // 3. Verify real bookmark state in TabBookmarkManager flipped to true
      expect(TabBookmarkManager.instance.isTabBookmarked(tInactive), isTrue);

      // 4. Verify controller.activeTab is STILL the original active tab (did not switch to inactive tab)
      expect(controller.activeTab?.id, equals('bm_active'));
      expect(controller.activeIndex, equals(0));

      // 5. Verify overview remains OPEN (did not close overview)
      expect(controller.isOverviewOpen, isTrue);

      // 6. Click bookmark again on the NON-ACTIVE tab
      await tester.tap(inactiveBmFinder);
      await tester.pumpAndSettle();

      // 7. Verify real bookmark state flipped back to false
      expect(TabBookmarkManager.instance.isTabBookmarked(tInactive), isFalse);

      // 8. Verify controller.activeTab and overview open state remain unaffected
      expect(controller.activeTab?.id, equals('bm_active'));
      expect(controller.activeIndex, equals(0));
      expect(controller.isOverviewOpen, isTrue);

      TabBookmarkManager.instance.clearAll();
    });

    testWidgets('13. Responsive adaptive geometry matrix across all widths (280, 320, 360, 375, 420, 800, 1200, 1440, 2400)', (tester) async {
      appdata.settings['tabPreviewEnabled'] = true;
      appdata.settings['tabCardSize'] = 'adaptive';
      final mgr = TabSnapshotManager.instance;
      mgr.clear();

      // Host window wide enough to distinguish local constraints from window width
      tester.view.physicalSize = const Size(2500, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final controller = TabPaneController(
        name: 'matrix_pane',
        initialTabs: [
          TabItem(
            id: 'mx_0',
            title: 'Landscape Snap With Long Title For All Widths',
            subtitle: 'Source Alpha',
            initialWidget: const Text('0'),
          ),
          TabItem(
            id: 'mx_1',
            title: 'Portrait Snap With Long Title For All Widths',
            subtitle: 'Source Beta',
            initialWidget: const Text('1'),
          ),
          TabItem(
            id: 'mx_2',
            title: 'Fallback Card Three',
            subtitle: 'Source Gamma',
            initialWidget: const Text('2'),
          ),
          TabItem(
            id: 'mx_3',
            title: 'Search Tab Four',
            subtitle: 'Source Delta',
            initialWidget: const Text('3'),
            intent: const TabIntent(
              type: 'search',
              title: 'Search Tab Four',
              params: {'text': 'Action Query'},
              sourceKey: 's_delta',
            ),
          ),
        ],
      );

      final landscapeImg = await createTestImage(1280, 720); // ratio = 16:9
      final portraitImg = await createTestImage(360, 800); // ratio = 0.45
      mgr.registerTab('mx_0');
      mgr.registerTab('mx_1');
      mgr.setSnapshot('mx_0', landscapeImg);
      mgr.setSnapshot('mx_1', portraitImg);

      final cases = <({double width, int expectedCols, double expectedCardWidth, double expectedGridWidth})>[
        (width: 280.0, expectedCols: 2, expectedCardWidth: 129.0, expectedGridWidth: 280.0),
        (width: 320.0, expectedCols: 2, expectedCardWidth: 149.0, expectedGridWidth: 320.0),
        (width: 360.0, expectedCols: 2, expectedCardWidth: 166.0, expectedGridWidth: 360.0),
        (width: 375.0, expectedCols: 2, expectedCardWidth: 173.5, expectedGridWidth: 375.0),
        (width: 420.0, expectedCols: 3, expectedCardWidth: 128.0, expectedGridWidth: 420.0),
        (width: 800.0, expectedCols: 5, expectedCardWidth: 144.8, expectedGridWidth: 800.0),
        (width: 1200.0, expectedCols: 7, expectedCardWidth: 1100.0 / 7.0, expectedGridWidth: 1200.0),
        (width: 1440.0, expectedCols: 8, expectedCardWidth: 166.0, expectedGridWidth: 1440.0),
        (width: 2400.0, expectedCols: 8, expectedCardWidth: 184.0, expectedGridWidth: 1584.0),
      ];

      for (final c in cases) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: c.width,
                height: 1000,
                child: TabOverviewOverlay(
                  controller: controller,
                  reserveWindowButtons: false,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: 'No overflow or layout exception at ${c.width}dp');

        final grid = tester.widget<MasonryGridView>(find.byType(MasonryGridView));
        final delegate = grid.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount;
        expect(delegate.crossAxisCount, c.expectedCols, reason: 'Adaptive columns mismatch at ${c.width}dp');
        expect(delegate.crossAxisCount, lessThanOrEqualTo(8));

        final gridRect = tester.getRect(find.byType(MasonryGridView));
        expect(gridRect.width, closeTo(c.expectedGridWidth, 0.5), reason: 'Grid width mismatch at ${c.width}dp');
        expect(gridRect.right, lessThanOrEqualTo(c.width + 0.5));
        if (c.width > c.expectedGridWidth) {
          expect(gridRect.left, closeTo((c.width - c.expectedGridWidth) / 2.0, 0.5));
        }

        final cardRects = List.generate(
          4,
          (i) => tester.getRect(
            find.descendant(of: find.byKey(ValueKey('dismiss_mx_$i')), matching: find.byType(Material)).first,
          ),
        );
        final r0 = cardRects[0];
        final r1 = cardRects[1];
        final r2 = cardRects[2];
        final outer0 = tester.getRect(find.byKey(const ValueKey('dismiss_mx_0')));
        final outer1 = tester.getRect(find.byKey(const ValueKey('dismiss_mx_1')));
        final outer2 = tester.getRect(find.byKey(const ValueKey('dismiss_mx_2')));

        final firstRowCount = c.expectedCols < 4 ? c.expectedCols : 4;
        for (var i = 1; i < firstRowCount; i++) {
          expect((r0.top - cardRects[i].top).abs(), lessThan(1.0), reason: 'Card $i must share row 0 at ${c.width}dp');
          expect(cardRects[i].left, greaterThanOrEqualTo(cardRects[i - 1].right), reason: 'Card $i must sit to the right of Card ${i - 1} at ${c.width}dp');
        }
        if (c.expectedCols < 4) {
          expect(cardRects[c.expectedCols].top, greaterThan(r0.bottom), reason: 'Card ${c.expectedCols} must wrap below row 0 at ${c.width}dp');
        }

        // Exact card width (within adaptive min/max bounds) & fixed 3:4 preview height across landscape, portrait, and fallback cards
        expect(r0.width, closeTo(c.expectedCardWidth, 1.0), reason: 'Card 0 width at ${c.width}dp');
        expect(r1.width, closeTo(c.expectedCardWidth, 1.0), reason: 'Card 1 width at ${c.width}dp');
        expect(r0.width, greaterThanOrEqualTo(128.0 - 0.5));
        expect(r0.width, lessThanOrEqualTo(184.0 + 0.5));

        final expectedFixedPreviewH = c.expectedCardWidth / 0.75;
        expect(r0.height, closeTo(expectedFixedPreviewH, 1.0), reason: 'Landscape card fixed 3:4 height at ${c.width}dp');
        expect(r1.height, closeTo(expectedFixedPreviewH, 1.0), reason: 'Portrait card fixed 3:4 height at ${c.width}dp');
        expect(r2.height, closeTo(expectedFixedPreviewH, 1.0), reason: 'Fallback card fixed 3:4 height at ${c.width}dp');
        expect((outer0.height - outer1.height).abs(), lessThan(0.5), reason: 'Row 0 overall card heights must match at ${c.width}dp');
        expect((outer1.height - outer2.height).abs(), lessThan(0.5), reason: 'All cards must have uniform overall height at ${c.width}dp');
        expect(r1.height, lessThanOrEqualTo(520.0));
      }

      mgr.clear();
    });

    testWidgets('14. Ultra-narrow sidebar (280dp & 320dp) compact layout, non-overlap, ellipsis, and interactions', (tester) async {
      appdata.settings['tabPreviewEnabled'] = true;
      appdata.settings['tabCardSize'] = 'large'; // Narrow-pane exception: forced 2 columns even below large minWidth (164dp)
      TabBookmarkManager.instance.clearAll();
      final mgr = TabSnapshotManager.instance;
      mgr.clear();

      // Simulate desktop dual-pane sidebar (~280-320dp) inside a 1400x900 window
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final controller = TabPaneController(
        name: 'ultra_narrow_sidebar',
        initialTabs: [
          TabItem(
            id: 'un_0',
            title: 'Extremely Long Manga Title That Must Ellipsize Without Overflowing',
            subtitle: 'Hidden Compact Subtitle 0',
            initialWidget: const Text('Page Zero'),
            intent: const TabIntent(
              type: 'reader',
              title: 'Extremely Long Manga Title',
              params: {'ep': 4, 'page': 12},
            ),
          ),
          TabItem(
            id: 'un_1',
            title: 'Second Very Long Search Tab Title Exceeding Narrow Width',
            subtitle: 'Hidden Source Chip',
            initialWidget: const Text('Page One'),
            intent: const TabIntent(
              type: 'search',
              title: 'Second Search',
              params: {'text': 'Long Search Keyword Query'},
              sourceKey: 'source_key_extra',
            ),
          ),
          TabItem(
            id: 'un_2',
            title: 'Third Fallback Tab With Long Subtitle',
            subtitle: 'Hidden Fallback Pill',
            initialWidget: const Text('Page Two'),
          ),
          TabItem(
            id: 'un_3',
            title: 'Fourth Agg Search Tab',
            subtitle: 'Sub Four',
            initialWidget: const Text('Page Three'),
            intent: const TabIntent(
              type: 'agg_search',
              title: 'Fourth Agg Search',
              params: {'keyword': 'Aggregated Query Text'},
            ),
          ),
        ],
      );

      final readerSnap = await createTestImage(360, 800);
      mgr.registerTab('un_0');
      mgr.setSnapshot('un_0', readerSnap);

      for (final sidebarWidth in [280.0, 320.0]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: sidebarWidth,
                height: 900,
                child: TabOverviewOverlay(
                  controller: controller,
                  reserveWindowButtons: true,
                  isDesktopTitleBarMode: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: 'Zero exceptions at ${sidebarWidth}dp');

        // 1. Verify forced 2 columns (narrow-pane exception below large minWidth 164dp) and compact hidden text
        final grid = tester.widget<MasonryGridView>(find.byType(MasonryGridView));
        final delegate = grid.gridDelegate as SliverSimpleGridDelegateWithFixedCrossAxisCount;
        expect(delegate.crossAxisCount, equals(2));

        expect(find.text('Hidden Compact Subtitle 0'), findsNothing);
        expect(find.text('Ch. 4 · P. 12'), findsNothing);
        expect(find.text('Hidden Fallback Pill'), findsNothing);

        final c0 = tester.getRect(
          find.descendant(of: find.byKey(const ValueKey('dismiss_un_0')), matching: find.byType(Material)).first,
        );
        final c1 = tester.getRect(
          find.descendant(of: find.byKey(const ValueKey('dismiss_un_1')), matching: find.byType(Material)).first,
        );
        expect((c0.top - c1.top).abs(), lessThan(1.0));
        expect(c1.left, greaterThanOrEqualTo(c0.right));

        final expectedW = (sidebarWidth - 16.0 - 6.0) / 2.0;
        expect(c0.width, closeTo(expectedW, 1.0));
        expect(c0.width, lessThan(164.0));
        expect(c0.height, closeTo(expectedW / 0.75, 1.0));
        expect((c0.height - c1.height).abs(), lessThan(0.5));

        // 2. Check exact card boundaries, single-line title + ellipsis, bookmark & close button non-overlap
        for (final id in ['un_0', 'un_1', 'un_2', 'un_3']) {
          final cardRect = tester.getRect(
            find.descendant(of: find.byKey(ValueKey('dismiss_$id')), matching: find.byType(Material)).first,
          );
          final closeFinder = find.byKey(ValueKey('overview_close_$id'));
          final headerFinder = find.byKey(ValueKey('overview_card_header_$id'));
          final bmFinder = find.byKey(ValueKey('overview_bookmark_$id'));

          final closeRect = tester.getRect(closeFinder);
          final headerRect = tester.getRect(headerFinder);
          final bmRect = tester.getRect(bmFinder);

          // Close button >= 28-32dp touch target, contained inside card top-right, strictly above header
          expect(closeRect.width, greaterThanOrEqualTo(32.0));
          expect(closeRect.height, greaterThanOrEqualTo(32.0));
          expect(closeRect.left, greaterThanOrEqualTo(cardRect.left));
          expect(closeRect.right, lessThanOrEqualTo(cardRect.right));
          expect(closeRect.top, greaterThanOrEqualTo(cardRect.top));
          expect(closeRect.bottom, lessThanOrEqualTo(cardRect.bottom));
          expect(closeRect.bottom, lessThanOrEqualTo(headerRect.top));

          // Title is max 1 line + ellipsis, and bookmark sits strictly to its right & below card preview
          final titleFinder = find.descendant(of: headerFinder, matching: find.byType(Text));
          expect(titleFinder, findsOneWidget);
          final titleWidget = tester.widget<Text>(titleFinder);
          expect(titleWidget.maxLines, equals(1));
          expect(titleWidget.overflow, equals(TextOverflow.ellipsis));

          final titleRect = tester.getRect(titleFinder);
          expect(bmRect.top, greaterThanOrEqualTo(cardRect.bottom));
          expect(bmRect.left, greaterThanOrEqualTo(titleRect.right));
          expect(bmRect.right, lessThanOrEqualTo(cardRect.right + 0.5));
          expect(titleRect.right, lessThanOrEqualTo(bmRect.left));
          expect(bmRect.overlaps(titleRect), isFalse);
          expect(closeRect.overlaps(bmRect), isFalse);
          expect(closeRect.overlaps(titleRect), isFalse);
        }
      }

      // 3. Interactive functionality at 280dp: search, bookmark, close, activate
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 280,
              height: 900,
              child: TabOverviewOverlay(controller: controller),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('overview_bookmark_un_1')));
      await tester.pumpAndSettle();
      expect(TabBookmarkManager.instance.isTabBookmarked(controller.tabs[1]), isTrue);

      await tester.enterText(find.byType(TextField).first, 'Fourth');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('overview_card_header_un_3')), findsOneWidget);
      expect(find.byKey(const ValueKey('overview_card_header_un_0')), findsNothing);

      await tester.tap(find.byIcon(Icons.clear));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('overview_close_un_2')));
      await tester.pumpAndSettle();
      expect(controller.tabs.any((t) => t.id == 'un_2'), isFalse);

      await tester.tap(find.byKey(const ValueKey('overview_card_header_un_1')));
      await tester.pumpAndSettle();
      expect(controller.activeTab?.id, 'un_1');
      expect(controller.isOverviewOpen, isFalse);

      expect(tester.takeException(), isNull);
      appdata.settings['tabCardSize'] = 'adaptive';
      TabBookmarkManager.instance.clearAll();
      mgr.clear();
    });

    testWidgets('15. Card height invariance: changing snapshot dimensions and mixing subtitles leaves card bounds and uniform row height unchanged', (tester) async {
      appdata.settings['tabPreviewEnabled'] = true;
      appdata.settings['tabCardSize'] = 'adaptive';
      final mgr = TabSnapshotManager.instance;
      mgr.clear();

      final controller = TabPaneController(
        name: 'invariance_pane',
        initialTabs: [
          TabItem(
            id: 'inv_a',
            title: 'Dynamic Snapshot Tab',
            subtitle: null,
            initialWidget: const Text('A'),
          ),
          TabItem(
            id: 'inv_b',
            title: 'No Snapshot Tab With Subtitle',
            subtitle: 'Subtitle Should Not Change Row Height',
            initialWidget: const Text('B'),
          ),
        ],
      );

      for (final width in [280.0, 320.0, 375.0, 420.0]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: width,
                height: 900,
                child: TabOverviewOverlay(
                  controller: controller,
                  reserveWindowButtons: false,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final initialOuterA = tester.getRect(find.byKey(const ValueKey('dismiss_inv_a')));
        final initialOuterB = tester.getRect(find.byKey(const ValueKey('dismiss_inv_b')));
        final initialPreviewA = tester.getRect(
          find.descendant(of: find.byKey(const ValueKey('dismiss_inv_a')), matching: find.byType(Material)).first,
        );
        final initialPreviewB = tester.getRect(
          find.descendant(of: find.byKey(const ValueKey('dismiss_inv_b')), matching: find.byType(Material)).first,
        );
        expect((initialOuterA.height - initialOuterB.height).abs(), lessThan(0.5));
        expect((initialPreviewA.height - initialPreviewB.height).abs(), lessThan(0.5));

        // Mutate inv_a snapshot through portrait -> landscape -> ultra-tall -> cleared
        for (final dims in [(360, 800), (1280, 720), (180, 1200)]) {
          final img = await createTestImage(dims.$1, dims.$2);
          mgr.registerTab('inv_a');
          mgr.setSnapshot('inv_a', img);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);

          final raw = tester.widget<RawImage>(find.byType(RawImage));
          expect(raw.fit, equals(BoxFit.cover));
          expect(raw.alignment, equals(Alignment.topCenter));

          final rawRect = tester.getRect(find.byType(RawImage));
          final previewRectA = tester.getRect(
            find.descendant(of: find.byKey(const ValueKey('dismiss_inv_a')), matching: find.byType(Material)).first,
          );
          final outerRectA = tester.getRect(find.byKey(const ValueKey('dismiss_inv_a')));
          final outerRectB = tester.getRect(find.byKey(const ValueKey('dismiss_inv_b')));

          // RawImage stays strictly bounded to previewRectA (zero overflow/stretching)
          expect(rawRect, equals(previewRectA));
          expect((previewRectA.height - initialPreviewA.height).abs(), lessThan(0.5));
          expect((outerRectA.height - initialOuterA.height).abs(), lessThan(0.5));
          expect((outerRectA.height - outerRectB.height).abs(), lessThan(0.5));
        }

        mgr.clear();
        await tester.pumpAndSettle();
        final clearedOuterA = tester.getRect(find.byKey(const ValueKey('dismiss_inv_a')));
        expect((clearedOuterA.height - initialOuterA.height).abs(), lessThan(0.5));
      }
    });
  });
}
