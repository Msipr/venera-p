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
import 'package:venera/foundation/quick_nav.dart';

Widget _buildTestApp({
  required Widget child,
  Size size = const Size(1200, 800),
}) {
  return MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: size.width,
        height: size.height,
        child: child,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('quick_nav_lifecycle_test_');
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

  tearDownAll(() async {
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

  group('QuickNav Lifecycle & Deactivated Context Safety Tests', () {
    testWidgets(
      '1. Normal scroll registration and resolution in PaneScope',
      (tester) async {
        await tester.pumpWidget(
          _buildTestApp(
            child: PaneScope(
              pane: QuickNavPane.single,
              child: ListView.builder(
                itemCount: 50,
                itemBuilder: (context, index) => SizedBox(
                  height: 80,
                  child: Text('Item $index'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(QuickNavController.instance.canScroll(QuickNavPane.single), isTrue);
        final state = QuickNavController.instance.resolve();
        expect(state.actionType, equals(QuickNavActionType.scroll));
        expect(state.canUp, isTrue);
        expect(state.canDown, isTrue);
      },
    );

    testWidgets(
      '2. Deactivated context does not throw assertion error during ancestor lookup',
      (tester) async {
        final showScrollable = ValueNotifier<bool>(true);

        await tester.pumpWidget(
          _buildTestApp(
            child: PaneScope(
              pane: QuickNavPane.single,
              child: ValueListenableBuilder<bool>(
                valueListenable: showScrollable,
                builder: (context, show, _) {
                  if (show) {
                    return ListView.builder(
                      key: const ValueKey('scrollable_view'),
                      itemCount: 60,
                      itemBuilder: (context, index) => SizedBox(
                        height: 60,
                        child: Text('Row $index'),
                      ),
                    );
                  }
                  return const Center(child: Text('Empty Container'));
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(QuickNavController.instance.canScroll(QuickNavPane.single), isTrue);

        // Switch to non-scrollable view, triggering deactivation of ListView element
        showScrollable.value = false;
        await tester.pump();

        // Calling canScroll and resolve while previous candidate element is deactivated
        // Must NOT throw: 'assert(_lifecycleState == _ElementLifecycle.active)'
        expect(() {
          final canScroll = QuickNavController.instance.canScroll(QuickNavPane.single);
          final state = QuickNavController.instance.resolve();
          expect(canScroll, isFalse);
          expect(state.actionType, equals(QuickNavActionType.none));
        }, returnsNormally);

        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      '3. PaneScope dispose safely clears candidates without leaking dead contexts',
      (tester) async {
        final mountPane = ValueNotifier<bool>(true);

        await tester.pumpWidget(
          _buildTestApp(
            child: ValueListenableBuilder<bool>(
              valueListenable: mountPane,
              builder: (context, mounted, _) {
                if (mounted) {
                  return PaneScope(
                    pane: QuickNavPane.single,
                    child: ListView.builder(
                      itemCount: 40,
                      itemBuilder: (context, index) => SizedBox(
                        height: 50,
                        child: Text('Entry $index'),
                      ),
                    ),
                  );
                }
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(QuickNavController.instance.canScroll(QuickNavPane.single), isTrue);

        // Unmount PaneScope completely
        mountPane.value = false;
        await tester.pumpAndSettle();

        expect(QuickNavController.instance.canScroll(QuickNavPane.single), isFalse);
        final state = QuickNavController.instance.resolve();
        expect(state.actionType, equals(QuickNavActionType.none));
      },
    );

    testWidgets(
      '4. Tab switch context protection: switching tabs does not trigger lifecycle assertion',
      (tester) async {
        final currentTabIndex = ValueNotifier<int>(0);

        await tester.pumpWidget(
          _buildTestApp(
            child: PaneScope(
              pane: QuickNavPane.single,
              child: ValueListenableBuilder<int>(
                valueListenable: currentTabIndex,
                builder: (context, tabIdx, _) {
                  return IndexedStack(
                    index: tabIdx,
                    children: [
                      // Tab 0: Scrollable view
                      ListView.builder(
                        key: const ValueKey('tab0_list'),
                        itemCount: 50,
                        itemBuilder: (context, index) => SizedBox(
                          height: 70,
                          child: Text('Tab0 Item $index'),
                        ),
                      ),
                      // Tab 1: Static non-scrollable view
                      const Center(
                        key: ValueKey('tab1_static'),
                        child: Text('Tab1 Static Page'),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(QuickNavController.instance.canScroll(QuickNavPane.single), isTrue);

        // Switch to Tab 1 (TickerMode of Tab 0 is disabled in IndexedStack)
        currentTabIndex.value = 1;
        await tester.pump();

        expect(() {
          final canScroll = QuickNavController.instance.canScroll(QuickNavPane.single);
          final state = QuickNavController.instance.resolve();
          // In IndexedStack tab 0 is inactive / offstage
          expect(canScroll, isFalse);
          expect(state.actionType, equals(QuickNavActionType.none));
        }, returnsNormally);

        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      '5. Multi-candidate coexistence: one candidate deactivated while another stays active',
      (tester) async {
        final showTopList = ValueNotifier<bool>(true);

        await tester.pumpWidget(
          _buildTestApp(
            child: PaneScope(
              pane: QuickNavPane.single,
              child: Column(
                children: [
                  Expanded(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: showTopList,
                      builder: (context, show, _) {
                        if (show) {
                          return ListView.builder(
                            key: const ValueKey('top_list'),
                            itemCount: 30,
                            itemBuilder: (context, index) => SizedBox(
                              height: 40,
                              child: Text('Top $index'),
                            ),
                          );
                        }
                        return const Center(child: Text('Top Placeholder'));
                      },
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      key: const ValueKey('bottom_list'),
                      itemCount: 30,
                      itemBuilder: (context, index) => SizedBox(
                        height: 40,
                        child: Text('Bottom $index'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(QuickNavController.instance.canScroll(QuickNavPane.single), isTrue);

        // Deactivate top list
        showTopList.value = false;
        await tester.pump();

        // Resolving should safely ignore deactivated top list and bind to bottom list
        expect(() {
          final canScroll = QuickNavController.instance.canScroll(QuickNavPane.single);
          final state = QuickNavController.instance.resolve();
          expect(canScroll, isTrue);
          expect(state.actionType, equals(QuickNavActionType.scroll));
        }, returnsNormally);

        await tester.pumpAndSettle();
        expect(QuickNavController.instance.canScroll(QuickNavPane.single), isTrue);
      },
    );

    testWidgets(
      '6. PaneScope change updates candidates and notifies listeners cleanly',
      (tester) async {
        final paneNotifier = ValueNotifier<QuickNavPane>(QuickNavPane.left);

        await tester.pumpWidget(
          _buildTestApp(
            child: ValueListenableBuilder<QuickNavPane>(
              valueListenable: paneNotifier,
              builder: (context, pane, _) {
                return PaneScope(
                  pane: pane,
                  child: ListView.builder(
                    key: ValueKey(pane),
                    itemCount: 30,
                    itemBuilder: (context, index) => SizedBox(
                      height: 50,
                      child: Text('Item $index'),
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(QuickNavController.instance.canScroll(QuickNavPane.left), isTrue);
        expect(QuickNavController.instance.canScroll(QuickNavPane.right), isFalse);

        // Change pane to right
        paneNotifier.value = QuickNavPane.right;
        await tester.pumpAndSettle();

        // Left candidates cleared, right candidates registered
        expect(QuickNavController.instance.canScroll(QuickNavPane.left), isFalse);
        expect(QuickNavController.instance.canScroll(QuickNavPane.right), isTrue);
      },
    );
  });
}
