import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/app_page_route.dart';
import 'package:venera/foundation/appdata.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    App.debugIsIOSOverride = true;
    appdata.settings['enablePageAnimation'] = true;
    appdata.settings['enableSwipeBack'] = true;
  });

  tearDown(() {
    App.debugIsIOSOverride = null;
  });

  group('iOS edge back gesture regression tests', () {
    testWidgets(
      'T1: Detector State stays mounted during active drag and userGestureInProgress resets to false on release',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        int tapCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Page 1')),
          ),
        );

        final route = AppPageRoute<void>(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => tapCount++,
                child: const Text('Page 2 Action'),
              ),
            ),
          ),
        );
        navKey.currentState!.push(route);
        await tester.pumpAndSettle();

        final detectorFinder = find.byType(IOSBackGestureDetector);
        expect(detectorFinder, findsOneWidget);
        final State detectorState = tester.state(detectorFinder);
        expect(detectorState.mounted, isTrue);
        expect(navKey.currentState!.userGestureInProgress, isFalse);

        final gesture = await tester.startGesture(
          const Offset(10, 300),
          pointer: 1,
        );
        await gesture.moveBy(const Offset(30, 0));
        await tester.pump();

        expect(navKey.currentState!.userGestureInProgress, isTrue);
        // Probe: Detector State must NOT be disposed mid-drag
        expect(detectorFinder, findsOneWidget);
        expect(detectorState.mounted, isTrue);
        expect(identical(tester.state(detectorFinder), detectorState), isTrue);

        await gesture.moveBy(const Offset(40, 0));
        await tester.pump();
        expect(detectorState.mounted, isTrue);

        await gesture.up();
        await tester.pumpAndSettle();

        expect(navKey.currentState!.userGestureInProgress, isFalse);
        expect(route.animation!.value, 1.0);

        await tester.tap(find.text('Page 2 Action'));
        await tester.pump();
        expect(tapCount, 1);
      },
    );

    testWidgets(
      'T2: PointerCancel during drag rebounds without popping and resets userGestureInProgress',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        int tapCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Page 1')),
          ),
        );

        final route = AppPageRoute<void>(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => tapCount++,
                child: const Text('Page 2'),
              ),
            ),
          ),
        );
        navKey.currentState!.push(route);
        await tester.pumpAndSettle();

        final gesture = await tester.startGesture(
          const Offset(10, 300),
          pointer: 1,
        );
        // Drag past 50% width to prove cancel never triggers pop
        await gesture.moveBy(const Offset(450, 0));
        await tester.pump();
        expect(navKey.currentState!.userGestureInProgress, isTrue);

        await gesture.cancel();
        await tester.pumpAndSettle();

        expect(find.text('Page 2'), findsOneWidget);
        expect(route.animation!.value, 1.0);
        expect(navKey.currentState!.userGestureInProgress, isFalse);

        await tester.tap(find.text('Page 2'));
        await tester.pump();
        expect(tapCount, 1);
      },
    );

    testWidgets(
      'T3: removeRoute during active drag resets userGestureInProgress without exception',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Page 1')),
          ),
        );

        final route = AppPageRoute<void>(
          builder: (context) => const Scaffold(body: Text('Page 2')),
        );
        navKey.currentState!.push(route);
        await tester.pumpAndSettle();

        final gesture = await tester.startGesture(
          const Offset(10, 300),
          pointer: 1,
        );
        await gesture.moveBy(const Offset(40, 0));
        await tester.pump();
        expect(navKey.currentState!.userGestureInProgress, isTrue);

        navKey.currentState!.removeRoute(route);
        await tester.pumpAndSettle();

        expect(navKey.currentState!.userGestureInProgress, isFalse);
        expect(tester.takeException(), isNull);

        await gesture.up();
        await tester.pumpAndSettle();

        expect(navKey.currentState!.userGestureInProgress, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'T4a: Consecutive swipes with non-zero pointer IDs both work cleanly',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Page 1')),
          ),
        );

        final route = AppPageRoute<void>(
          builder: (context) => const Scaffold(body: Text('Page 2')),
        );
        navKey.currentState!.push(route);
        await tester.pumpAndSettle();

        // First swipe (pointer 1), rebound
        final g1 = await tester.startGesture(const Offset(10, 300), pointer: 1);
        await g1.moveBy(const Offset(40, 0));
        await tester.pump();
        expect(navKey.currentState!.userGestureInProgress, isTrue);
        await g1.up();
        await tester.pumpAndSettle();
        expect(navKey.currentState!.userGestureInProgress, isFalse);
        expect(find.text('Page 2'), findsOneWidget);

        // Second swipe (pointer 2, non-zero), must still work and pop
        final g2 = await tester.startGesture(const Offset(10, 300), pointer: 2);
        await g2.moveBy(const Offset(40, 0));
        await tester.pump();
        expect(navKey.currentState!.userGestureInProgress, isTrue);
        expect(route.animation!.value, lessThan(1.0));
        await g2.moveBy(const Offset(450, 0));
        await tester.pump();
        await g2.up();
        await tester.pumpAndSettle();

        expect(navKey.currentState!.userGestureInProgress, isFalse);
        expect(find.text('Page 1'), findsOneWidget);
        expect(find.text('Page 2'), findsNothing);
      },
    );

    testWidgets(
      'T4b: Second finger does not overwrite or reset active first finger gesture',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Page 1')),
          ),
        );

        final route = AppPageRoute<void>(
          builder: (context) => const Scaffold(body: Text('Page 2')),
        );
        navKey.currentState!.push(route);
        await tester.pumpAndSettle();

        // Pointer 1 starts and activates swipe
        final g1 = await tester.startGesture(const Offset(10, 300), pointer: 1);
        await g1.moveBy(const Offset(80, 0));
        await tester.pump();
        expect(navKey.currentState!.userGestureInProgress, isTrue);
        final valueAfterG1 = route.animation!.value;
        expect(valueAfterG1, lessThan(1.0));

        // Pointer 2 touches left edge, moves, and lifts: must NOT interfere with pointer 1
        final g2 = await tester.startGesture(const Offset(10, 350), pointer: 2);
        await g2.moveBy(const Offset(200, 0));
        await tester.pump();
        expect(route.animation!.value, closeTo(valueAfterG1, 0.001));
        await g2.up();
        await tester.pump();
        expect(navKey.currentState!.userGestureInProgress, isTrue);

        // Pointer 1 continues and releases cleanly
        await g1.moveBy(const Offset(20, 0));
        await tester.pump();
        expect(route.animation!.value, lessThan(valueAfterG1));
        await g1.up();
        await tester.pumpAndSettle();
        expect(navKey.currentState!.userGestureInProgress, isFalse);
        expect(route.animation!.value, 1.0);
      },
    );

    testWidgets(
      'T5: Edge swipe during incomplete enter animation is rejected without swallowing child gesture or leaking state',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        int childDragStarts = 0;

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Page 1')),
          ),
        );

        final route = AppPageRoute<void>(
          builder: (context) => Scaffold(
            body: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (_) => childDragStarts++,
              child: const SizedBox.expand(child: Text('Page 2')),
            ),
          ),
        );
        navKey.currentState!.push(route);
        // Pump almost to end of 300ms enter transition so Page 2 covers x=15 while still AnimationStatus.forward
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 295));
        expect(route.animation!.status, AnimationStatus.forward);

        final gesture = await tester.startGesture(
          const Offset(18, 300),
          pointer: 1,
        );
        await gesture.moveBy(const Offset(60, 0));
        await tester.pump();

        expect(navKey.currentState!.userGestureInProgress, isFalse);
        expect(childDragStarts, greaterThan(0));

        await gesture.up();
        await tester.pumpAndSettle();

        expect(find.text('Page 2'), findsOneWidget);
        expect(navKey.currentState!.userGestureInProgress, isFalse);

        // After enter animation completes, edge swipe works normally
        final gestureAfter = await tester.startGesture(
          const Offset(10, 300),
          pointer: 2,
        );
        await gestureAfter.moveBy(const Offset(10, 0));
        await tester.pump();
        await gestureAfter.moveBy(const Offset(490, 0));
        await tester.pump();
        expect(navKey.currentState!.userGestureInProgress, isTrue);
        await gestureAfter.up();
        await tester.pumpAndSettle();
        expect(navKey.currentState!.userGestureInProgress, isFalse);
        expect(find.text('Page 1'), findsOneWidget);
      },
    );

    testWidgets(
      'T6 (Scenario B): Switching tab away and back right after swipe release in IndexedStack + TickerMode settles cleanly',
      (tester) async {
        final tab0NavKey = GlobalKey<NavigatorState>();
        final tab1NavKey = GlobalKey<NavigatorState>();
        int activeTab = 0;
        int tab0TapCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                return Scaffold(
                  body: Column(
                    children: [
                      Row(
                        children: [
                          TextButton(
                            onPressed: () => setState(() => activeTab = 0),
                            child: const Text('Tab 0'),
                          ),
                          TextButton(
                            onPressed: () => setState(() => activeTab = 1),
                            child: const Text('Tab 1'),
                          ),
                        ],
                      ),
                      Expanded(
                        child: IndexedStack(
                          index: activeTab,
                          children: [
                            TickerMode(
                              enabled: activeTab == 0,
                              child: Navigator(
                                key: tab0NavKey,
                                onGenerateRoute: (_) => AppPageRoute<void>(
                                  builder: (_) =>
                                      const Scaffold(body: Text('Tab 0 Root')),
                                ),
                              ),
                            ),
                            TickerMode(
                              enabled: activeTab == 1,
                              child: Navigator(
                                key: tab1NavKey,
                                onGenerateRoute: (_) => AppPageRoute<void>(
                                  builder: (_) =>
                                      const Scaffold(body: Text('Tab 1 Root')),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final route = AppPageRoute<void>(
          builder: (_) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => tab0TapCount++,
                child: const Text('Comic Detail Button'),
              ),
            ),
          ),
        );
        tab0NavKey.currentState!.push(route);
        await tester.pumpAndSettle();

        // Swipe slightly and release, then immediately switch away before animation completes
        final gesture = await tester.startGesture(
          const Offset(10, 300),
          pointer: 1,
        );
        await gesture.moveBy(const Offset(60, 0));
        await tester.pump();
        expect(tab0NavKey.currentState!.userGestureInProgress, isTrue);

        await gesture.up();
        await tester.pump();

        // Switch away to Tab 1 immediately while rebound animation is running
        await tester.tap(find.text('Tab 1'));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Tab 1 Root'), findsOneWidget);

        // Switch back to Tab 0 and settle
        await tester.tap(find.text('Tab 0'));
        await tester.pumpAndSettle();

        expect(tab0NavKey.currentState!.userGestureInProgress, isFalse);
        expect(route.animation!.value, 1.0);

        await tester.tap(find.text('Comic Detail Button'));
        await tester.pump();
        expect(tab0TapCount, 1);
      },
    );

    testWidgets(
      'Loading placeholder popped via edge swipe during async load handles late completion safely',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        final completer = Completer<String>();

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Home')),
          ),
        );

        navKey.currentState!.push(
          AppPageRoute<void>(
            builder: (_) => _AsyncLoadingPlaceholder(future: completer.future),
          ),
        );
        // Wait for the 300ms enter transition without pumpAndSettle (spinner animates infinitely)
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        // Swipe back while async load is still pending
        final gesture = await tester.startGesture(
          const Offset(10, 300),
          pointer: 1,
        );
        await gesture.moveBy(const Offset(500, 0));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();

        expect(find.text('Home'), findsOneWidget);
        expect(navKey.currentState!.userGestureInProgress, isFalse);

        // Complete async load after route disposal
        completer.complete('loaded');
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(navKey.currentState!.userGestureInProgress, isFalse);
      },
    );

    testWidgets(
      'PopScope turning canPop=false mid-drag rebounds route animation back to 1.0 and clears userGestureInProgress',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        int tapCount = 0;
        bool canPop = true;
        late StateSetter setPageState;

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Page 1')),
          ),
        );

        final route = AppPageRoute<void>(
          builder: (_) => StatefulBuilder(
            builder: (context, setState) {
              setPageState = setState;
              return PopScope(
                canPop: canPop,
                child: Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () => tapCount++,
                      child: const Text('Blocked Page'),
                    ),
                  ),
                ),
              );
            },
          ),
        );
        navKey.currentState!.push(route);
        await tester.pumpAndSettle();

        final gesture = await tester.startGesture(
          const Offset(10, 300),
          pointer: 1,
        );
        await gesture.moveBy(const Offset(500, 0));
        await tester.pump();
        expect(navKey.currentState!.userGestureInProgress, isTrue);

        // Now block pop before finger lifts
        setPageState(() => canPop = false);
        await tester.pump();

        await gesture.up();
        await tester.pumpAndSettle();

        expect(find.text('Blocked Page'), findsOneWidget);
        expect(route.animation!.value, 1.0);
        expect(navKey.currentState!.userGestureInProgress, isFalse);

        await tester.tap(find.text('Blocked Page'));
        await tester.pump();
        expect(tapCount, 1);
      },
    );

    testWidgets(
      'SideBarRoute edge back gesture cancel and removeRoute clear userGestureInProgress',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final navKey = GlobalKey<NavigatorState>();

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Base')),
          ),
        );

        final route = SideBarRoute<void>(
          const Scaffold(body: Text('SideBar Body')),
          width: 390,
        );
        navKey.currentState!.push(route);
        await tester.pumpAndSettle();

        final gesture = await tester.startGesture(
          const Offset(10, 300),
          pointer: 1,
        );
        await gesture.moveBy(const Offset(40, 0));
        await tester.pump();
        expect(navKey.currentState!.userGestureInProgress, isTrue);

        navKey.currentState!.removeRoute(route);
        await tester.pumpAndSettle();
        expect(navKey.currentState!.userGestureInProgress, isFalse);

        await gesture.up();
        await tester.pumpAndSettle();
        expect(navKey.currentState!.userGestureInProgress, isFalse);
      },
    );

    testWidgets(
      'PopUpWidget edge back gesture cancel and removeRoute clear userGestureInProgress',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final navKey = GlobalKey<NavigatorState>();

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Base')),
          ),
        );

        final route = PopUpWidget<void>(
          const Scaffold(body: Text('PopUp Body')),
        );
        navKey.currentState!.push(route);
        await tester.pumpAndSettle();

        final gesture = await tester.startGesture(
          const Offset(10, 300),
          pointer: 1,
        );
        await gesture.moveBy(const Offset(40, 0));
        await tester.pump();
        expect(navKey.currentState!.userGestureInProgress, isTrue);

        navKey.currentState!.removeRoute(route);
        await tester.pumpAndSettle();
        expect(navKey.currentState!.userGestureInProgress, isFalse);

        await gesture.up();
        await tester.pumpAndSettle();
        expect(navKey.currentState!.userGestureInProgress, isFalse);
      },
    );

    testWidgets(
      'Unmounting entire Navigator during active edge back gesture throws no exception',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();
        var showNav = true;
        late StateSetter setHostState;

        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                if (!showNav) {
                  return const Scaffold(body: Text('Unmounted'));
                }
                return Navigator(
                  key: navKey,
                  onGenerateRoute: (_) => AppPageRoute(
                    builder: (_) => const Scaffold(body: Text('Page 1')),
                  ),
                );
              },
            ),
          ),
        );

        navKey.currentState!.push(
          AppPageRoute(builder: (_) => const Scaffold(body: Text('Page 2'))),
        );
        await tester.pumpAndSettle();

        final gesture = await tester.startGesture(
          const Offset(10, 300),
          pointer: 1,
        );
        await gesture.moveBy(const Offset(40, 0));
        await tester.pump();
        expect(navKey.currentState!.userGestureInProgress, isTrue);

        setHostState(() => showNav = false);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Unmounted'), findsOneWidget);

        await gesture.moveBy(const Offset(20, 0));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'pushReplacement during active edge back gesture resets userGestureInProgress',
      (tester) async {
        final navKey = GlobalKey<NavigatorState>();

        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            home: const Scaffold(body: Text('Page 1')),
          ),
        );

        navKey.currentState!.push(
          AppPageRoute(builder: (_) => const Scaffold(body: Text('Page 2'))),
        );
        await tester.pumpAndSettle();

        final gesture = await tester.startGesture(
          const Offset(10, 300),
          pointer: 1,
        );
        await gesture.moveBy(const Offset(40, 0));
        await tester.pump();
        expect(navKey.currentState!.userGestureInProgress, isTrue);

        navKey.currentState!.pushReplacement(
          AppPageRoute(
            builder: (_) => const Scaffold(body: Text('Replacement')),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(navKey.currentState!.userGestureInProgress, isFalse);
        expect(find.text('Replacement'), findsOneWidget);

        await gesture.up();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(navKey.currentState!.userGestureInProgress, isFalse);
      },
    );
  });
}

class _AsyncLoadingPlaceholder extends StatefulWidget {
  const _AsyncLoadingPlaceholder({required this.future});

  final Future<String> future;

  @override
  State<_AsyncLoadingPlaceholder> createState() =>
      _AsyncLoadingPlaceholderState();
}

class _AsyncLoadingPlaceholderState extends State<_AsyncLoadingPlaceholder> {
  String? _data;

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      final result = await widget.future;
      if (!mounted) return;
      setState(() {
        _data = result;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: _data == null ? const CircularProgressIndicator() : Text(_data!),
      ),
    );
  }
}
