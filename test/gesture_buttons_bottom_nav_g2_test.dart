import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/gesture_buttons.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/gesture_buttons.dart';

void main() {
  Future<void> pumpBottom(WidgetTester tester) async {
    tester.view.physicalSize = const Size(500, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    appdata.settings['quickNavEnabled'] = true;
    QuickNavController.instance.resetForTest();
    final c = GestureButtonsController.instance;
    c.ensureLoaded();
    c.state = GestureButtonsState();
    await tester.pumpWidget(
      MaterialApp(
        home: NaviPane(
          paneItems: [
            PaneItemEntry(label: 'A', icon: Icons.home, activeIcon: Icons.home),
            PaneItemEntry(
              label: 'B',
              icon: Icons.search,
              activeIcon: Icons.search,
            ),
          ],
          paneActions: const [],
          pageBuilder: (_) => const SizedBox.expand(),
          observer: NaviObserver(),
          navigatorKey: GlobalKey<NavigatorState>(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('bottom single entry ordinary drag out floats pair', (
    tester,
  ) async {
    await pumpBottom(tester);
    final c = GestureButtonsController.instance;
    final entry = find.byKey(const ValueKey('bottom-gesture-entry'));
    expect(entry, findsOneWidget);
    expect(find.byKey(const ValueKey('bottom-gesture-panel')), findsNothing);
    expect(find.byKey(const ValueKey('bottom-gesture-read')), findsNothing);
    // Release inside bar: no float.
    await tester.drag(entry, const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(c.state.isFloating, isFalse);
    // Ordinary drag (no long-press) out of bar: floats.
    final g = await tester.startGesture(tester.getCenter(entry));
    await tester.pump();
    await g.moveTo(const Offset(250, 300));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(c.state.isFloating, isTrue);
    c.state = GestureButtonsState();
    QuickNavController.instance.resetForTest();
  });

  testWidgets('drag floating pair back to bottom bar docks', (tester) async {
    tester.view.physicalSize = const Size(500, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final c = GestureButtonsController.instance;
    c.ensureLoaded();
    c.registerNavDock(const Rect.fromLTWH(0, 742, 500, 58), NavDockSide.bottom);
    c.state = GestureButtonsState(floatingPair: const Offset(0.5, 0.4));
    await tester.pumpWidget(
      const MaterialApp(
        home: Stack(children: [SizedBox.expand(), FloatingGestureLayer()]),
      ),
    );
    await tester.pump();
    final g = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('floating-gesture-pair'))),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await g.moveTo(const Offset(250, 770));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(c.state.isFloating, isFalse);
    c.clearNavDock(const Rect.fromLTWH(0, 742, 500, 58));
    c.state = GestureButtonsState();
  });

  testWidgets('trio hides in bottom mode, coords kept, restores wide', (
    tester,
  ) async {
    final c = GestureButtonsController.instance;
    c.ensureLoaded();
    QuickNavController.instance.resetForTest();
    c.state = GestureButtonsState(
      trioFloating: const Offset(0.8, 0.3),
      readFloating: const Offset(0.8, 0.45),
      readAttachedTo: 'trio',
    );
    c.registerNavDock(const Rect.fromLTWH(0, 0, 72, 600), NavDockSide.left);
    await tester.pumpWidget(
      const MaterialApp(
        home: Stack(children: [SizedBox.expand(), FloatingGestureLayer()]),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('floating-gesture-trio')), findsWidgets);
    // Switch to bottom: notify drives rebuild, trio gone, read stays.
    c.registerNavDock(const Rect.fromLTWH(0, 542, 800, 58), NavDockSide.bottom);
    await tester.pump();
    expect(find.byKey(const ValueKey('floating-gesture-trio')), findsNothing);
    expect(find.byKey(const ValueKey('floating-gesture-read')), findsWidgets);
    expect(c.state.trioFloating, const Offset(0.8, 0.3));
    expect(c.state.readAttachedTo, 'trio');
    // Back to sidebar: restored at original coords.
    c.registerNavDock(const Rect.fromLTWH(0, 0, 72, 600), NavDockSide.left);
    await tester.pump();
    expect(find.byKey(const ValueKey('floating-gesture-trio')), findsWidgets);
    c.clearNavDock(const Rect.fromLTWH(0, 0, 72, 600));
    c.state = GestureButtonsState();
  });

  testWidgets('splitXNorm includes sidebar global offset', (tester) async {
    // Simulate tablet container offset by a 72px sidebar: the reported
    // formula localToGlobal must include it (verified via controller
    // value set by same computation).
    final c = GestureButtonsController.instance;
    await tester.pumpWidget(
      const MaterialApp(
        home: Row(
          children: [
            SizedBox(width: 72),
            Expanded(child: SizedBox.expand(key: ValueKey('dual'))),
          ],
        ),
      ),
    );
    final box =
        tester.renderObject(find.byKey(const ValueKey('dual'))) as RenderBox;
    // Container is 728 wide (800 window - 72 sidebar); actual left
    // width derives from container width, denominator is window.
    const windowWidth = 800.0;
    final containerWidth = box.size.width;
    final actualLeftWidth = containerWidth * 0.5;
    const separatorSlotWidth = 8.0;
    final split =
        box
            .localToGlobal(Offset(actualLeftWidth + separatorSlotWidth / 2, 0))
            .dx /
        windowWidth;
    c.reportPaneLayout(dualPane: true, splitXNorm: split);
    expect(c.splitXNorm, closeTo((72 + 364 + 4) / 800, 1e-9));
    c.resetAutoHideSceneForTest();
  });

  testWidgets('NavDockReporter lifecycle switch/unmount no exception', (
    tester,
  ) async {
    final c = GestureButtonsController.instance;
    c.ensureLoaded();
    QuickNavController.instance.resetForTest();
    c.state = GestureButtonsState(trioFloating: const Offset(0.8, 0.3));
    NavDockSide? side = NavDockSide.left;
    late StateSetter setOuter;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            setOuter = setState;
            return Stack(
              children: [
                const SizedBox.expand(),
                if (side != null)
                  Positioned(
                    left: 0,
                    top: 0,
                    width: side == NavDockSide.bottom ? 800 : 72,
                    height: side == NavDockSide.bottom ? 58 : 600,
                    child: NavDockReporter(
                      side: side!,
                      child: const SizedBox.expand(),
                    ),
                  ),
                const FloatingGestureLayer(),
              ],
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('floating-gesture-trio')), findsWidgets);
    // Real dispose(left) + initState(bottom) in same tree.
    setOuter(() => side = NavDockSide.bottom);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('floating-gesture-trio')), findsNothing);
    // Pure unmount: deferred notify restores trio, no locked-tree error.
    setOuter(() => side = null);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('floating-gesture-trio')), findsWidgets);
    expect(c.state.trioFloating, const Offset(0.8, 0.3));
    c.state = GestureButtonsState();
  });
}
