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
import 'package:venera/utils/translations.dart';

Widget _buildTestApp({
  required Widget child,
  required NaviObserver observer,
  required GlobalKey<NavigatorState> navigatorKey,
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
          observer: observer,
          navigatorKey: navigatorKey,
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
    tempDir = await Directory.systemTemp.createTemp('navi_observer_test_');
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
    appdata.settings['quickNavReaderPagingEnabled'] = true;
    QuickNavController.instance.resetForTest();
  });

  testWidgets(
    '1. Consecutive push, pop, pushReplacement in the same frame do not throw setState during build or widget tree locked',
    (tester) async {
      final observer = NaviObserver();
      final navKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        _buildTestApp(
          observer: observer,
          navigatorKey: navKey,
          child: const Scaffold(
            body: Center(child: Text('Initial Page')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Trigger rapid consecutive route operations in the exact same frame
      // without pumping between them.
      navKey.currentState!.push(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('Page 1')),
        ),
      );
      navKey.currentState!.pushReplacement(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('Page 2 Replaced')),
        ),
      );
      navKey.currentState!.push(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('Page 3')),
        ),
      );
      navKey.currentState!.pop();

      // Pump and settle - should not throw any FlutterError or assertion failure
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Page 2 Replaced'), findsOneWidget);
    },
  );

  testWidgets(
    '2. After consecutive push and pop, sidebar buttons enabled state settles correctly',
    (tester) async {
      final observer = NaviObserver();
      final navKey = GlobalKey<NavigatorState>();
      final scrollController = ScrollController();

      await tester.pumpWidget(
        _buildTestApp(
          observer: observer,
          navigatorKey: navKey,
          child: Scaffold(
            body: PaneScope(
              pane: QuickNavPane.single,
              child: ListView.builder(
                controller: scrollController,
                itemCount: 100,
                itemBuilder: (context, index) => SizedBox(
                  height: 100,
                  child: Text('Item $index'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initially, down button is enabled for the scrollable list on Home
      final downFinder = find.byKey(const ValueKey('quick-nav-down'));
      expect(downFinder, findsOneWidget);
      expect(tester.widget<InkWell>(find.descendant(
        of: downFinder,
        matching: find.byType(InkWell),
      )).onTap, isNotNull);

      // Push Page A (empty container, not scrollable)
      navKey.currentState!.push(
        MaterialPageRoute(
          builder: (_) => const Scaffold(
            body: Center(child: Text('Empty Non-scrollable Page A')),
          ),
        ),
      );
      // Immediately push Page B in the same sequence
      navKey.currentState!.push(
        MaterialPageRoute(
          builder: (_) => const Scaffold(
            body: Center(child: Text('Empty Non-scrollable Page B')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // On Page B, down button should not be able to scroll Home's list
      expect(tester.widget<InkWell>(find.descendant(
        of: downFinder,
        matching: find.byType(InkWell),
      )).onTap, isNull);

      // Now pop Page B and Page A consecutively back to Home
      navKey.currentState!.pop();
      navKey.currentState!.pop();
      await tester.pumpAndSettle();

      // Verify we are back on Home and sidebar down button is correctly re-enabled
      expect(find.text('Item 0'), findsOneWidget);
      expect(tester.widget<InkWell>(find.descendant(
        of: downFinder,
        matching: find.byType(InkWell),
      )).onTap, isNotNull);

      // Tap down button and verify scroll actually works
      await tester.tap(downFinder);
      await tester.pumpAndSettle();
      expect(scrollController.offset, greaterThan(0));
    },
  );

  testWidgets(
    '3. When quickNavEnabled is false, NaviObserver sends zero notifications and preserves original behavior',
    (tester) async {
      appdata.settings['quickNavEnabled'] = false;
      final observer = NaviObserver();

      int quickNavNotifyCount = 0;
      void quickNavListener() {
        quickNavNotifyCount++;
      }

      QuickNavController.instance.addListener(quickNavListener);

      int observerNotifyCount = 0;
      void observerListener() {
        observerNotifyCount++;
      }

      observer.addListener(observerListener);

      final route1 = MaterialPageRoute(builder: (_) => const Text('R1'));
      final route2 = MaterialPageRoute(builder: (_) => const Text('R2'));

      observer.didPush(route1, null);
      observer.didReplace(newRoute: route2, oldRoute: route1);
      observer.didPop(route2, null);
      observer.didRemove(route2, null);

      await tester.pumpAndSettle();

      // QuickNavController must have received ZERO notifications
      expect(quickNavNotifyCount, equals(0));

      // NaviObserver's own listener must have been notified for route changes (original behavior)
      expect(observerNotifyCount, greaterThan(0));

      QuickNavController.instance.removeListener(quickNavListener);
      observer.removeListener(observerListener);
    },
  );

  testWidgets(
    '4. When navigator/widget is unmounted, post-frame callback does not notify QuickNavController',
    (tester) async {
      final observer = NaviObserver();
      final navKey = GlobalKey<NavigatorState>();

      int quickNavNotifyCount = 0;
      void quickNavListener() {
        quickNavNotifyCount++;
      }

      QuickNavController.instance.addListener(quickNavListener);

      // Mount the test app
      await tester.pumpWidget(
        _buildTestApp(
          observer: observer,
          navigatorKey: navKey,
          child: const Scaffold(body: Text('Mounted Page')),
        ),
      );
      await tester.pumpAndSettle();

      // Reset count after initial mount
      quickNavNotifyCount = 0;

      // Push a route, but simultaneously unmount the entire widget tree in the same frame
      navKey.currentState!.push(
        MaterialPageRoute(builder: (_) => const Text('Pushed Page')),
      );

      // Unmount the entire widget tree before the frame ends
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      // Since navigator is unmounted, post-frame callback should skip QuickNavController notification
      expect(quickNavNotifyCount, equals(0));

      QuickNavController.instance.removeListener(quickNavListener);
    },
  );
}
