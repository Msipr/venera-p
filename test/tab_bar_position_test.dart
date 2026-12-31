import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/tab_bar.dart';
import 'package:venera/components/tab_overview.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/tab_bar_position.dart';
import 'package:venera/foundation/tab_system.dart';

void main() {
  tearDown(() {
    appdata.settings['tabBarPosition'] = 'top';
    appdata.settings['tabBarPositionLeft'] = 'follow';
    appdata.settings['tabBarPositionRight'] = 'follow';
    appdata.settings[kTabBarVerticalWidthKey] = kVerticalTabBarWidth;
  });
  test('parse defaults top, vertical flags', () {
    expect(parseTabBarPosition(null), TabBarPosition.top);
    expect(parseTabBarPosition('junk'), TabBarPosition.top);
    expect(parseTabBarPosition('bottom'), TabBarPosition.bottom);
    expect(parseTabBarPosition('left').isVertical, isTrue);
    expect(parseTabBarPosition('right').isVertical, isTrue);
    expect(kTabBarHeight, lessThan(40));
  });

  Future<TabPaneController> pump(
    WidgetTester tester,
    String pos, {
    double topInset = 0,
  }) async {
    appdata.settings['tabBarPosition'] = pos;
    final c = TabPaneController(name: 'p_$pos');
    c.addTab(
      TabItem(id: 'a', title: 'Alpha', initialWidget: const Text('body')),
    );
    c.addTab(TabItem(id: 'b', title: 'Beta', initialWidget: const Text('b2')));
    c.selectTab(0);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(800, 600),
            padding: EdgeInsets.only(top: topInset),
          ),
          child: Scaffold(body: TabPaneWidget(controller: c)),
        ),
      ),
    );
    await tester.pump();
    return c;
  }

  testWidgets('bottom: bar below body, compact height', (tester) async {
    await pump(tester, 'bottom');
    expect(
      tester.getTopLeft(find.text('Alpha')).dy,
      greaterThan(tester.getTopLeft(find.text('body')).dy),
    );
    final bar = tester.getSize(find.byType(TabBarWidget));
    expect(bar.height, kTabBarHeight);
  });

  testWidgets('left: vertical bar left of body, tabs stacked', (tester) async {
    await pump(tester, 'left');
    expect(
      tester.getTopLeft(find.text('Alpha')).dx,
      lessThan(tester.getTopLeft(find.text('body')).dx),
    );
    expect(
      tester.getTopLeft(find.text('Beta')).dy,
      greaterThan(tester.getTopLeft(find.text('Alpha')).dy),
    );
    expect(
      tester.getSize(find.byType(TabBarWidget)).width,
      kVerticalTabBarWidth,
    );
  });

  testWidgets('right: vertical bar right of body', (tester) async {
    await pump(tester, 'right');
    expect(
      tester.getTopLeft(find.text('Alpha')).dx,
      greaterThan(tester.getTopLeft(find.text('body')).dx),
    );
  });

  testWidgets(
    'right + stale desktop title mode renders vertical, no unbounded error',
    (tester) async {
      // Regression: switching top->right on desktop left
      // isDesktopTitleBarMode true, the horizontal bar landed in a Row
      // with unbounded width and froze/errored instead of showing the
      // browser-style vertical bar.
      appdata.settings['tabBarPosition'] = 'right';
      final c = TabPaneController(name: 'p_right_desktop');
      c.addTab(
        TabItem(id: 'a', title: 'Alpha', initialWidget: const Text('body')),
      );
      c.addTab(
        TabItem(id: 'b', title: 'Beta', initialWidget: const Text('b2')),
      );
      c.selectTab(0);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                const Expanded(child: Text('body')),
                TabBarWidget(
                  controller: c,
                  position: TabBarPosition.right,
                  isDesktopTitleBarMode: true,
                  allowCrossPaneDrag: true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(TabBarWidget)).width,
        kVerticalTabBarWidth,
      );
      expect(
        tester.getTopLeft(find.text('Beta')).dy,
        greaterThan(tester.getTopLeft(find.text('Alpha')).dy),
      );
      expect(tester.getTopLeft(find.text('Alpha')).dx, greaterThan(400));
    },
  );

  testWidgets('switch top to right in place renders vertical bar', (
    tester,
  ) async {
    await pump(tester, 'top');
    expect(tester.getSize(find.byType(TabBarWidget)).height, kTabBarHeight);
    appdata.settings['tabBarPosition'] = 'right';
    // Same tree/state, like App.forceRebuild after the settings change.
    final c = TabPaneController(name: 'p_switch');
    c.addTab(
      TabItem(id: 'a', title: 'Alpha', initialWidget: const Text('body')),
    );
    c.selectTab(0);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TabPaneWidget(controller: c)),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byType(TabBarWidget)).width,
      kVerticalTabBarWidth,
    );
    expect(
      tester.getTopLeft(find.text('Alpha')).dx,
      greaterThan(tester.getTopLeft(find.text('body')).dx),
    );
  });

  testWidgets('right bar in narrow pane does not overflow', (tester) async {
    appdata.settings['tabBarPosition'] = 'right';
    final c = TabPaneController(name: 'p_narrow');
    c.addTab(
      TabItem(id: 'a', title: 'Alpha', initialWidget: const Text('body')),
    );
    c.selectTab(0);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            height: 300,
            child: TabPaneWidget(controller: c),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Alpha'), findsOneWidget);
  });

  testWidgets('top with zero inset has no blank strip', (tester) async {
    await pump(tester, 'top');
    expect(tester.getSize(find.byType(TabBarWidget)).height, kTabBarHeight);
    expect(tester.getTopLeft(find.text('Alpha')).dy, lessThan(kTabBarHeight));
  });

  test('vertical width parse/clamp', () {
    expect(parseVerticalTabBarWidth(null), kVerticalTabBarWidth);
    expect(parseVerticalTabBarWidth('junk'), kVerticalTabBarWidth);
    expect(parseVerticalTabBarWidth(10), kVerticalTabBarMinWidth);
    expect(parseVerticalTabBarWidth(9999), kVerticalTabBarMaxWidth);
    expect(parseVerticalTabBarWidth(200), 200);
  });

  testWidgets('left sidebar drag handle resizes and persists', (tester) async {
    await pump(tester, 'left');
    final handle = find.byKey(const ValueKey('vertical_tab_bar_resize_handle'));
    expect(handle, findsOneWidget);
    await tester.drag(handle, const Offset(60, 0));
    await tester.pump();
    expect(tester.getSize(find.byType(TabBarWidget)).width, 228);
    expect(appdata.settings[kTabBarVerticalWidthKey], 228);
    await tester.pump(const Duration(seconds: 2)); // save debounce
  });

  testWidgets('right sidebar drag leftwards widens', (tester) async {
    await pump(tester, 'right');
    await tester.drag(
      find.byKey(const ValueKey('vertical_tab_bar_resize_handle')),
      const Offset(-40, 0),
    );
    await tester.pump();
    expect(tester.getSize(find.byType(TabBarWidget)).width, 208);
    expect(appdata.settings[kTabBarVerticalWidthKey], 208);
    await tester.pump(const Duration(seconds: 2));
  });

  Future<void> pumpOverview(WidgetTester tester, String pos) async {
    appdata.settings['tabBarPosition'] = pos;
    final c = TabPaneController(name: 'ov_$pos');
    c.addTab(TabItem(id: 'a', title: 'Alpha', initialWidget: const Text('x')));
    c.selectTab(0);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: TabOverviewOverlay(controller: c),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('overview left bar: actions in left sidebar, search/idle top', (
    tester,
  ) async {
    await pumpOverview(tester, 'left');
    final sidebar = find.byKey(const ValueKey('overview_sidebar_actions'));
    expect(sidebar, findsOneWidget);
    final create = find.byKey(const ValueKey('overview_create_group'));
    final close = find.byKey(const ValueKey('overview_header_close'));
    final search = find.byKey(const ValueKey('overview_search_field'));
    final idle = find.byKey(const ValueKey('overview_idle_entry'));
    // Actions stacked vertically inside sidebar, left of search.
    expect(
      tester.getTopLeft(close).dy,
      greaterThan(tester.getTopLeft(create).dy),
    );
    expect(
      tester.getTopLeft(create).dx,
      lessThan(tester.getTopLeft(search).dx),
    );
    // Search + idle unchanged: same top row.
    expect(
      (tester.getTopLeft(search).dy - tester.getTopLeft(idle).dy).abs(),
      lessThan(2),
    );
    expect(
      tester.getTopLeft(idle).dx,
      greaterThan(tester.getTopLeft(search).dx),
    );
  });

  testWidgets('overview right bar: actions in right sidebar', (tester) async {
    await pumpOverview(tester, 'right');
    final create = find.byKey(const ValueKey('overview_create_group'));
    final search = find.byKey(const ValueKey('overview_search_field'));
    expect(
      tester.getTopLeft(create).dx,
      greaterThan(tester.getTopRight(search).dx - 1),
    );
  });

  testWidgets('overview top bar: actions stay in header row', (tester) async {
    await pumpOverview(tester, 'top');
    expect(
      find.byKey(const ValueKey('overview_sidebar_actions')),
      findsNothing,
    );
    final create = find.byKey(const ValueKey('overview_create_group'));
    final close = find.byKey(const ValueKey('overview_header_close'));
    expect(
      (tester.getTopLeft(create).dy - tester.getTopLeft(close).dy).abs(),
      lessThan(2),
    );
  });

  testWidgets(
    'min width collapsed icons, hover expands overlay, leave collapses',
    (tester) async {
      appdata.settings[kTabBarVerticalWidthKey] = kVerticalTabBarMinWidth;
      await pump(tester, 'left');
      expect(
        tester.getSize(find.byType(TabBarWidget)).width,
        kVerticalTabBarMinWidth,
      );
      expect(find.text('Alpha'), findsNothing); // icons only
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: const Offset(400, 300));
      await gesture.moveTo(const Offset(20, 100));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('vertical_tab_bar_hover_overlay')),
        findsOneWidget,
      );
      expect(find.text('Alpha'), findsOneWidget);
      // Layout width stays collapsed while overlay floats.
      expect(
        tester.getSize(find.byType(TabBarWidget)).width,
        kVerticalTabBarMinWidth,
      );
      await gesture.moveTo(const Offset(500, 300));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('vertical_tab_bar_hover_overlay')),
        findsNothing,
      );
      expect(find.text('Alpha'), findsNothing);
      await gesture.removePointer();
    },
  );

  // Overview actions mirror the tab-bar trigger position: close
  // lands where the overview button was, for every bar position.
  for (final pos in ['top', 'bottom', 'left', 'right']) {
    testWidgets('overview close aligns with trigger: $pos', (tester) async {
      final c = await pump(tester, pos);
      final trigger = find.byKey(const ValueKey('tab_bar_overview_trigger'));
      expect(trigger, findsOneWidget);
      final triggerCenter = tester.getCenter(trigger);
      c.openOverview();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final close = find.byKey(const ValueKey('overview_header_close'));
      expect(close, findsOneWidget);
      final closeCenter = tester.getCenter(close);
      expect(
        (closeCenter - triggerCenter).distance,
        lessThan(24),
        reason: '$pos trigger $triggerCenter close $closeCenter',
      );
      if (pos == 'bottom') {
        expect(
          find.byKey(const ValueKey('overview_header_bottom')),
          findsOneWidget,
        );
        expect(closeCenter.dy, greaterThan(500));
      }
      if (pos == 'top') {
        expect(
          find.byKey(const ValueKey('overview_header_top')),
          findsOneWidget,
        );
        expect(closeCenter.dy, lessThan(60));
      }
      expect(tester.takeException(), isNull);
    });
  }

  test('per-pane override resolves, follow/invalid uses global', () {
    expect(resolveTabBarPosition('top', 'follow'), TabBarPosition.top);
    expect(resolveTabBarPosition('left', null), TabBarPosition.left);
    expect(resolveTabBarPosition('left', 'junk'), TabBarPosition.left);
    expect(resolveTabBarPosition('top', 'bottom'), TabBarPosition.bottom);
    expect(resolveTabBarPosition('bottom', 'right'), TabBarPosition.right);
    expect(tabBarPositionKeyForPane('left'), 'tabBarPositionLeft');
    expect(tabBarPositionKeyForPane('right'), 'tabBarPositionRight');
    expect(tabBarPositionKeyForPane(null), isNull);
  });

  testWidgets('dual pane: left override bottom, right follows global top', (
    tester,
  ) async {
    appdata.settings['tabBarPosition'] = 'top';
    appdata.settings['tabBarPositionLeft'] = 'bottom';
    appdata.settings['tabBarPositionRight'] = 'follow';
    TabPaneController make(String name, String title) {
      final c = TabPaneController(name: name);
      c.addTab(
        TabItem(id: name, title: title, initialWidget: Text('body-$title')),
      );
      c.selectTab(0);
      return c;
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              Expanded(
                child: TabPaneWidget(
                  controller: make('pl', 'LeftTab'),
                  paneSide: 'left',
                ),
              ),
              Expanded(
                child: TabPaneWidget(
                  controller: make('pr', 'RightTab'),
                  paneSide: 'right',
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    // Left bar below its body; right bar above its body.
    expect(
      tester.getTopLeft(find.text('LeftTab')).dy,
      greaterThan(tester.getTopLeft(find.text('body-LeftTab')).dy),
    );
    expect(
      tester.getTopLeft(find.text('RightTab')).dy,
      lessThan(tester.getTopLeft(find.text('body-RightTab')).dy),
    );
  });
}
