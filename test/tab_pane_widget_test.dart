import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:window_manager/window_manager.dart';
import 'package:venera/components/tab_bar.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/tab_system.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Test A: TabPaneWidget with allowCrossPaneDrag: true displays hello',
    (tester) async {
      final controller = TabPaneController(name: 'test_a');
      final tab = TabItem(
        id: 'tab_a',
        title: 'Tab A',
        initialWidget: const Text('hello'),
      );
      controller.addTab(tab);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabPaneWidget(
              controller: controller,
              allowCrossPaneDrag: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('hello'), findsOneWidget);
    },
  );

  testWidgets(
    'Test B: TabPaneWidget with allowCrossPaneDrag: false displays hello',
    (tester) async {
      final controller = TabPaneController(name: 'test_b');
      final tab = TabItem(
        id: 'tab_b',
        title: 'Tab B',
        initialWidget: const Text('hello'),
      );
      controller.addTab(tab);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabPaneWidget(
              controller: controller,
              allowCrossPaneDrag: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('hello'), findsOneWidget);
    },
  );

  testWidgets(
    'WindowFrame shows Venera text when titleStripOwners is 0 and hides when 1',
    (tester) async {
      WindowFrame.titleStripOwners.value = 0;

      await tester.pumpWidget(
        const MaterialApp(
          home: WindowFrame(Scaffold(body: Text('window content'))),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Venera'), findsOneWidget);

      WindowFrame.titleStripOwners.value = 1;
      await tester.pumpAndSettle();

      expect(find.text('Venera'), findsNothing);

      WindowFrame.titleStripOwners.value = 0;
    },
  );

  testWidgets('TabPaneWidget create/destroy keeps titleStripOwners at zero', (
    tester,
  ) async {
    final controller = TabPaneController(name: 'destroy_count');
    controller.addTab(
      TabItem(id: 'tab_a', title: 'Tab A', initialWidget: const Text('A')),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TabPaneWidget(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();

    expect(WindowFrame.titleStripOwners.value, equals(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Two TabPaneWidgets keep correct owner count after sequential disposal',
    (tester) async {
      final controllerA = TabPaneController(name: 'a');
      controllerA.addTab(
        TabItem(id: 'a', title: 'A', initialWidget: const Text('A')),
      );
      final controllerB = TabPaneController(name: 'b');
      controllerB.addTab(
        TabItem(id: 'b', title: 'B', initialWidget: const Text('B')),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                Expanded(child: TabPaneWidget(controller: controllerA)),
                Expanded(child: TabPaneWidget(controller: controllerB)),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump();

      expect(WindowFrame.titleStripOwners.value, equals(0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'TabPaneWidget showTabBar toggling keeps owner count consistent',
    (tester) async {
      final controller = TabPaneController(name: 'toggle');
      controller.addTab(
        TabItem(
          id: 'toggle',
          title: 'Toggle',
          initialWidget: const Text('Toggle'),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabPaneWidget(controller: controller, showTabBar: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TabPaneWidget(controller: controller, showTabBar: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(WindowFrame.titleStripOwners.value, equals(0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Rapid remount and disposal does not leak owner count', (
    tester,
  ) async {
    for (var i = 0; i < 5; i++) {
      final controller = TabPaneController(name: 'rapid_$i');
      controller.addTab(
        TabItem(
          id: 'rapid_$i',
          title: 'Rapid $i',
          initialWidget: const Text('Rapid'),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TabPaneWidget(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(WindowFrame.titleStripOwners.value, equals(0));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    '3 Tabs at Width 900: all visible, plus button after 3rd tab, trailing DragToMoveArea',
    (tester) async {
      final controller = TabPaneController(
        name: 'test_3_tabs',
        initialTabs: List.generate(
          3,
          (i) => TabItem(
            id: 't$i',
            title: 'Tab $i',
            initialWidget: Text('Content $i'),
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 900,
                child: TabBarWidget(
                  controller: controller,
                  onNewTabPressed: () {},
                  isDesktopTitleBarMode: true,
                  reserveWindowButtons: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Tab 0'), findsOneWidget);
      expect(find.text('Tab 1'), findsOneWidget);
      expect(find.text('Tab 2'), findsOneWidget);
      expect(find.byIcon(Icons.grid_view_rounded), findsOneWidget);
      expect(find.byType(DragToMoveArea), findsOneWidget);

      final tab2Right = tester.getTopRight(find.text('Tab 2')).dx;
      final overviewBtnLeft =
          tester.getTopLeft(find.byIcon(Icons.grid_view_rounded)).dx;
      expect(overviewBtnLeft, greaterThanOrEqualTo(tab2Right));
    },
  );

  testWidgets(
    '20 Tabs at Width 600: scrollable, plus button visible, drag area >= 48',
    (tester) async {
      final controller = TabPaneController(
        name: 'test_20_tabs',
        initialTabs: List.generate(
          20,
          (i) => TabItem(
            id: 't$i',
            title: 'Tab $i',
            initialWidget: Text('Content $i'),
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 600,
                child: TabBarWidget(
                  controller: controller,
                  onNewTabPressed: () {},
                  isDesktopTitleBarMode: true,
                  reserveWindowButtons: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ListView), findsOneWidget);
      expect(find.byIcon(Icons.grid_view_rounded), findsOneWidget);

      final dragAreaFinder = find.byType(DragToMoveArea);
      expect(dragAreaFinder, findsOneWidget);
      final dragAreaSize = tester.getSize(dragAreaFinder);
      expect(dragAreaSize.width, greaterThanOrEqualTo(48.0));
    },
  );

  testWidgets(
    'Mouse wheel PointerScrollEvent changes ScrollController.offset',
    (tester) async {
      final controller = TabPaneController(
        name: 'test_scroll',
        initialTabs: List.generate(
          20,
          (i) => TabItem(
            id: 't$i',
            title: 'Tab $i',
            initialWidget: Text('Content $i'),
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 600,
                child: TabBarWidget(
                  controller: controller,
                  onNewTabPressed: () {},
                  isDesktopTitleBarMode: true,
                  reserveWindowButtons: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final listViewFinder = find.byType(ListView);
      expect(listViewFinder, findsOneWidget);
      final ScrollController scrollController = tester
          .widget<ListView>(listViewFinder)
          .controller!;

      expect(scrollController.offset, equals(0.0));

      final pointerSignalEvent = PointerScrollEvent(
        position: tester.getCenter(listViewFinder),
        scrollDelta: const Offset(0, 150),
      );

      await tester.sendEventToBinding(pointerSignalEvent);
      await tester.pumpAndSettle();

      expect(scrollController.offset, greaterThan(0.0));
    },
  );

  testWidgets('Adding 21st tab auto-scrolls it into view', (tester) async {
    final controller = TabPaneController(
      name: 'test_auto_scroll',
      initialTabs: List.generate(
        20,
        (i) => TabItem(
          id: 't$i',
          title: 'Tab $i',
          initialWidget: Text('Content $i'),
        ),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 600,
              child: TabBarWidget(
                controller: controller,
                onNewTabPressed: () {},
                isDesktopTitleBarMode: true,
                reserveWindowButtons: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tab 20'), findsNothing);

    controller.addTab(
      TabItem(
        id: 't20',
        title: 'Tab 20',
        initialWidget: const Text('Content 20'),
      ),
      activate: true,
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text('Tab 20'), findsOneWidget);
  });
}
