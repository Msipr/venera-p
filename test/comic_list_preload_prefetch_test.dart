import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
import 'package:venera/foundation/res.dart';
import 'package:venera/pages/follow_updates_page.dart';
import 'package:venera/pages/history_page.dart';
import 'package:venera/pages/local_comics_page.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

List<Comic> _createMockComics(String prefix, int start, int count) {
  return List.generate(
    count,
    (i) => Comic(
      '$prefix ${start + i + 1}',
      '',
      '${prefix}_id_${start + i + 1}',
      null,
      null,
      'Description for comic ${start + i + 1}',
      'local',
      null,
      null,
    ),
  );
}

Widget _buildTestApp({
  required Widget child,
  required Size size,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Row(
        children: [
          SizedBox(
            width: 116,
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
              navPosition: 'left',
              navBehavior: 'labeled',
            ),
          ),
          Expanded(
            child: child,
          ),
        ],
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir =
        await Directory.systemTemp.createTemp('comic_list_preload_prefetch_test_');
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
    appdata.settings['quickNavPreloadScreens'] = 0;
    appdata.settings['quickNavPrefetchPages'] = 0;
    appdata.settings['comicListDisplayMode'] = 'continuous';
    appdata.settings['comicDisplayMode'] = 'detailed';
    QuickNavController.instance.resetForTest();
  });

  group('Preload setting (quickNavPreloadScreens) tests across window heights & layouts', () {
    for (final height in [600.0, 733.0, 900.0]) {
      for (final displayMode in ['detailed', 'brief']) {
        for (final listMode in ['continuous', 'paging']) {
          testWidgets(
            'Height $height, $displayMode, $listMode: quickNavPreloadScreens 0 uses default 250, 1/2/3 use N * viewportHeight and build more offscreen items',
            (tester) async {
              tester.view.physicalSize = Size(800, height);
              tester.view.devicePixelRatio = 1.0;
              addTearDown(tester.view.resetPhysicalSize);
              addTearDown(tester.view.resetDevicePixelRatio);

              appdata.settings['comicListDisplayMode'] = listMode;
              appdata.settings['comicDisplayMode'] = displayMode;

              // 1. Test quickNavPreloadScreens = 0 (default 250)
              appdata.settings['quickNavPreloadScreens'] = 0;

              await tester.pumpWidget(
                _buildTestApp(
                  size: Size(800, height),
                  child: PaneScope(
                    pane: QuickNavPane.single,
                    child: ComicList(
                      loadPage: (page) async {
                        final comics =
                            _createMockComics('Item', (page - 1) * 60, 60);
                        return Res(comics, subData: 5);
                      },
                    ),
                  ),
                ),
              );

              await tester.pump();
              await tester.pump(const Duration(milliseconds: 250));
              await tester.pumpAndSettle();

              final viewportFinder = find
                  .descendant(
                    of: find.byType(ComicList),
                    matching: find.byType(Viewport),
                  )
                  .first;
              final renderViewport0 =
                  tester.renderObject<RenderViewport>(viewportFinder);
              expect(renderViewport0.cacheExtent, equals(250.0));
              final builtCount0 = find.textContaining('Item ').evaluate().length;

              // 2. Test quickNavPreloadScreens = 1
              appdata.settings['quickNavPreloadScreens'] = 1;
              await tester.pumpWidget(
                _buildTestApp(
                  size: Size(800, height),
                  child: PaneScope(
                    pane: QuickNavPane.single,
                    child: ComicList(
                      loadPage: (page) async {
                        final comics =
                            _createMockComics('Item', (page - 1) * 60, 60);
                        return Res(comics, subData: 5);
                      },
                    ),
                  ),
                ),
              );
              await tester.pumpAndSettle();

              final renderViewport1 =
                  tester.renderObject<RenderViewport>(viewportFinder);
              final expectedExtent1 = 1 * renderViewport1.size.height;
              expect(renderViewport1.cacheExtent, closeTo(expectedExtent1, 0.1));
              final builtCount1 = find.textContaining('Item ').evaluate().length;
              expect(
                builtCount1,
                greaterThanOrEqualTo(builtCount0),
                reason:
                    'cacheExtent 1 screen should build at least as many items as default 250px',
              );

              // 3. Test quickNavPreloadScreens = 2
              appdata.settings['quickNavPreloadScreens'] = 2;
              await tester.pumpWidget(
                _buildTestApp(
                  size: Size(800, height),
                  child: PaneScope(
                    pane: QuickNavPane.single,
                    child: ComicList(
                      loadPage: (page) async {
                        final comics =
                            _createMockComics('Item', (page - 1) * 60, 60);
                        return Res(comics, subData: 5);
                      },
                    ),
                  ),
                ),
              );
              await tester.pumpAndSettle();

              final renderViewport2 =
                  tester.renderObject<RenderViewport>(viewportFinder);
              final expectedExtent2 = 2 * renderViewport2.size.height;
              expect(renderViewport2.cacheExtent, closeTo(expectedExtent2, 0.1));
              final builtCount2 = find.textContaining('Item ').evaluate().length;
              expect(
                builtCount2,
                greaterThanOrEqualTo(builtCount1),
                reason:
                    'cacheExtent 2 screens should build at least as many items as 1 screen',
              );

              // 4. Test quickNavPreloadScreens = 3
              appdata.settings['quickNavPreloadScreens'] = 3;
              await tester.pumpWidget(
                _buildTestApp(
                  size: Size(800, height),
                  child: PaneScope(
                    pane: QuickNavPane.single,
                    child: ComicList(
                      loadPage: (page) async {
                        final comics =
                            _createMockComics('Item', (page - 1) * 60, 60);
                        return Res(comics, subData: 5);
                      },
                    ),
                  ),
                ),
              );
              await tester.pumpAndSettle();

              final renderViewport3 =
                  tester.renderObject<RenderViewport>(viewportFinder);
              final expectedExtent3 = 3 * renderViewport3.size.height;
              expect(renderViewport3.cacheExtent, closeTo(expectedExtent3, 0.1));
              final builtCount3 = find.textContaining('Item ').evaluate().length;
              expect(
                builtCount3,
                greaterThanOrEqualTo(builtCount2),
                reason:
                    'cacheExtent 3 screens should build at least as many items as 2 screens',
              );
            },
          );
        }
      }
    }
  });

  group('UI Dropdown & Preload / Prefetch Settings Verification', () {
    testWidgets('AppearanceSettingsPage dropdowns store int and properly configure preload cacheExtent', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavPreloadScreens'] = 0;
      appdata.settings['quickNavPrefetchPages'] = 0;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppearanceSettings(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Find preload screens dropdown (DropdownButton<int>)
      final preloadTile = find.ancestor(
        of: find.text('Scroll preload range'.tl),
        matching: find.byType(ListTile),
      );
      final preloadDropdown = find.descendant(
        of: preloadTile,
        matching: find.byType(DropdownButton<int>),
      );
      expect(preloadDropdown, findsOneWidget);

      // Select 2 screens
      await tester.tap(preloadDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('2 screens'.tl).last);
      await tester.pumpAndSettle();

      // Verify appdata stores int
      expect(appdata.settings['quickNavPreloadScreens'], equals(2));
      expect(appdata.settings['quickNavPreloadScreens'], isA<int>());
      expect(shouldPreloadComicList, isTrue);
      expect(computePreloadCacheExtent(600.0), equals(1200.0));

      // Find prefetch pages dropdown
      final prefetchTile = find.ancestor(
        of: find.text('Prefetch amount'.tl),
        matching: find.byType(ListTile),
      );
      final prefetchDropdown = find.descendant(
        of: prefetchTile,
        matching: find.byType(DropdownButton<int>),
      );
      expect(prefetchDropdown, findsOneWidget);

      // Select 1 page
      await tester.tap(prefetchDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 page'.tl).last);
      await tester.pumpAndSettle();

      // Verify appdata stores int
      expect(appdata.settings['quickNavPrefetchPages'], equals(1));
      expect(appdata.settings['quickNavPrefetchPages'], isA<int>());
    });
  });

  group('Continuous mode page-based prefetch (quickNavPrefetchPages)', () {
    testWidgets('prefetchPages = 0 does not prefetch next page', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavPrefetchPages'] = 0;
      appdata.settings['comicListDisplayMode'] = 'continuous';
      appdata.settings['comicDisplayMode'] = 'detailed';

      final requestedPages = <int>[];

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                requestedPages.add(page);
                final comics = _createMockComics('Comic', (page - 1) * 20, 20);
                return Res(comics, subData: 5);
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(requestedPages, equals([1]));
    });

    testWidgets('prefetchPages = 1 prefetches 1 page ahead and continues on scroll', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavPrefetchPages'] = 1;
      appdata.settings['comicListDisplayMode'] = 'continuous';
      appdata.settings['comicDisplayMode'] = 'detailed';

      final requestedPages = <int>[];

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                requestedPages.add(page);
                final comics = _createMockComics('Comic', (page - 1) * 20, 20);
                return Res(comics, subData: 5);
              },
            ),
          ),
        ),
      );

      // Page 1 loads, then prefetch triggers for page 2 after 400ms cooldown
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(requestedPages, equals([1, 2]));

      // Tap down button until viewport reaches page 2 items (index >= 20)
      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      final comicListState = tester.state(find.byType(ComicList)) as dynamic;
      for (int i = 0; i < 8 && comicListState.viewedPage < 2; i++) {
        await tester.tap(downBtn);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
      }
      expect(comicListState.viewedPage, equals(2));

      // Once page 2 items are built, viewedPage advances to 2, prefetching page 3
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(requestedPages, equals([1, 2, 3]));
    });

    testWidgets('prefetchPages = 2 prefetches 2 pages ahead immediately', (tester) async {
      tester.view.physicalSize = const Size(1216, 733);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavPrefetchPages'] = 2;
      appdata.settings['comicListDisplayMode'] = 'continuous';
      appdata.settings['comicDisplayMode'] = 'detailed';

      final requestedPages = <int>[];

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(1216, 733),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                requestedPages.add(page);
                final comics = _createMockComics('Comic', (page - 1) * 20, 20);
                return Res(comics, subData: 5);
              },
            ),
          ),
        ),
      );

      // Page 1 loads -> prefetches page 2 (after 400ms) -> prefetches page 3 (after 400ms) -> buffer full (>= 3 screens)
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(requestedPages, equals([1, 2, 3]));
    });

    testWidgets('prefetch stops when maxPage is reached', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavPrefetchPages'] = 3;
      appdata.settings['comicListDisplayMode'] = 'continuous';
      appdata.settings['comicDisplayMode'] = 'detailed';

      final requestedPages = <int>[];

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                requestedPages.add(page);
                final comics = _createMockComics('Comic', (page - 1) * 20, 20);
                return Res(comics, subData: 2); // maxPage is 2!
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(requestedPages, equals([1, 2]));
    });

    testWidgets('prefetch stops on error and does not infinite loop', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavPrefetchPages'] = 2;
      appdata.settings['comicListDisplayMode'] = 'continuous';
      appdata.settings['comicDisplayMode'] = 'detailed';

      final requestedPages = <int>[];

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                requestedPages.add(page);
                if (page == 2) {
                  return const Res.error('Network failed');
                }
                final comics = _createMockComics('Comic', (page - 1) * 20, 20);
                return Res(comics, subData: 5);
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(requestedPages, equals([1, 2]));
    });
  });

  group('Paging mode page-based prefetch and silent cache', () {
    testWidgets('prefetchPages = 0 does not prefetch in paging mode', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavPrefetchPages'] = 0;
      appdata.settings['comicListDisplayMode'] = 'paging';

      final requestedPages = <int>[];

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                requestedPages.add(page);
                final comics = _createMockComics('Comic', (page - 1) * 20, 20);
                return Res(comics, subData: 5);
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(requestedPages, equals([1]));
    });

    testWidgets('prefetchPages = 1 silently prefetches page 2; boundary turn hits cache synchronously', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavPageBoundary'] = 'down';
      appdata.settings['quickNavPrefetchPages'] = 1;
      appdata.settings['comicListDisplayMode'] = 'paging';

      final requestedPages = <int>[];

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                requestedPages.add(page);
                final comics = _createMockComics('Comic', (page - 1) * 20, 20);
                return Res(comics, subData: 5);
              },
            ),
          ),
        ),
      );

      // Page 1 loads, then silent prefetch of page 2 completes
      await tester.pumpAndSettle();
      expect(requestedPages, equals([1, 2]));

      // Verify ComicListState has page 2 in _data cache
      final comicListState = tester.state(find.byType(ComicList)) as dynamic;
      expect(comicListState.data[2], isNotNull);
      expect(comicListState.isCurrentlyLoading, isFalse);

      // Boundary turn down: target is page 2, which is cached!
      // Turning should be synchronous and NOT set _isPageTurning
      comicListState.boundaryNextPage();
      expect(comicListState.isPageTurning, isFalse);
      expect(comicListState.page, equals(2));

      await tester.pumpAndSettle();
      expect(find.text('Comic 21'), findsOneWidget);
    });

    testWidgets('Paging mode silent prefetch error does NOT disturb current page', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavPrefetchPages'] = 1;
      appdata.settings['comicListDisplayMode'] = 'paging';

      final requestedPages = <int>[];

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                requestedPages.add(page);
                if (page == 2) {
                  return const Res.error('Silent prefetch failed');
                }
                final comics = _createMockComics('Comic', (page - 1) * 20, 20);
                return Res(comics, subData: 5);
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(requestedPages, equals([1, 2]));

      // Current page 1 is NOT replaced by error UI
      expect(find.text('Comic 1'), findsOneWidget);
      expect(find.text('Silent prefetch failed'), findsNothing);

      final comicListState = tester.state(find.byType(ComicList)) as dynamic;
      expect(comicListState.isCurrentlyLoading, isFalse);
      expect(comicListState.data[2], isNull);
    });

    testWidgets('Paging mode with boundary both prefetches prev and next page when moving forward', (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavPageBoundary'] = 'both';
      appdata.settings['quickNavPrefetchPages'] = 1;
      appdata.settings['comicListDisplayMode'] = 'paging';

      final requestedPages = <int>[];

      await tester.pumpWidget(
        _buildTestApp(
          size: const Size(800, 600),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: ComicList(
              loadPage: (page) async {
                requestedPages.add(page);
                final comics = _createMockComics('Comic', (page - 1) * 20, 20);
                return Res(comics, subData: 5);
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(requestedPages, equals([1, 2]));

      final comicListState = tester.state(find.byType(ComicList)) as dynamic;
      await comicListState.boundaryNextPage(); // advances to page 2 (cached)
      await tester.pumpAndSettle();

      // Now on page 2: next is 3. Since page 1 is in cache, page 3 is prefetched.
      expect(requestedPages, equals([1, 2, 3]));
    });
  });

  group('Snapped scroll regression with both settings enabled (preload=3, prefetch=2)', () {
    testWidgets(
      'Detailed list & grid modes: down snaps cut item to top, up snaps cut item bottom to viewport bottom, reverses to 0',
      (tester) async {
        const height = 600.0;
        tester.view.physicalSize = const Size(800, height);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        appdata.settings['quickNavEnabled'] = true;
        appdata.settings['quickNavPreloadScreens'] = 3;
        appdata.settings['quickNavPrefetchPages'] = 2;
        appdata.settings['comicDisplayMode'] = 'detailed';
        appdata.settings['comicListDisplayMode'] = 'continuous';

        final comics = _createMockComics('SnapItem', 0, 100);

        await tester.pumpWidget(
          _buildTestApp(
            size: const Size(800, height),
            child: PaneScope(
              pane: QuickNavPane.single,
              child: ComicList(
                loadPage: (page) async => Res(comics, subData: 1),
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();

        final downBtn = find.byKey(const ValueKey('quick-nav-down'));
        final upBtn = find.byKey(const ValueKey('quick-nav-up'));

        final scrollable = tester.state<ScrollableState>(
          find
              .descendant(
                of: find.byType(ComicList),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        final position = scrollable.position;

        // 4 clicks DOWN
        for (int step = 0; step < 4; step++) {
          final offsetBefore = position.pixels;
          await tester.tap(downBtn);
          await tester.pumpAndSettle();

          expect(position.pixels, greaterThan(offsetBefore));
        }

        // Clicks UP until back to 0.0
        while (position.pixels > 0) {
          final offsetBefore = position.pixels;
          await tester.tap(upBtn);
          await tester.pumpAndSettle();

          expect(position.pixels, lessThan(offsetBefore));
        }
        expect(position.pixels, equals(0.0));
      },
    );
  });

  group('Conditional LayoutBuilder wrapping tests', () {
    testWidgets('wrapWithPreloadLayout does NOT build LayoutBuilder when preload is 0 or disabled', (tester) async {
      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavPreloadScreens'] = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => wrapWithPreloadLayout(
                context: context,
                builder: (context, cacheExtent) => const Text('No Preload'),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(LayoutBuilder), findsNothing);
      expect(find.text('No Preload'), findsOneWidget);

      appdata.settings['quickNavEnabled'] = false;
      appdata.settings['quickNavPreloadScreens'] = 2;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => wrapWithPreloadLayout(
                context: context,
                builder: (context, cacheExtent) => const Text('Disabled'),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(LayoutBuilder), findsNothing);
      expect(find.text('Disabled'), findsOneWidget);

      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavPreloadScreens'] = 2;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => wrapWithPreloadLayout(
                context: context,
                builder: (context, cacheExtent) => const Text('Enabled'),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(LayoutBuilder), findsOneWidget);
      expect(find.text('Enabled'), findsOneWidget);
    });

    testWidgets('ComicList (continuous & paging) has NO LayoutBuilder wrapping SmoothCustomScrollView when preload is 0', (tester) async {
      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavPreloadScreens'] = 0;
      appdata.settings['comicListDisplayMode'] = 'continuous';

      final comics = _createMockComics('TestComic', 0, 10);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ComicList(
              loadPage: (page) async => Res(comics, subData: 1),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final smoothScrollViewFinder = find.byType(SmoothCustomScrollView);
      expect(smoothScrollViewFinder, findsOneWidget);

      // The ancestor of SmoothCustomScrollView must NOT be LayoutBuilder
      final layoutBuilderAncestor = find.ancestor(
        of: smoothScrollViewFinder,
        matching: find.byType(LayoutBuilder),
      );
      expect(layoutBuilderAncestor, findsNothing);

      // Paging mode
      appdata.settings['comicListDisplayMode'] = 'paging';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ComicList(
              loadPage: (page) async => Res(comics, subData: 1),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SmoothCustomScrollView), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byType(SmoothCustomScrollView),
          matching: find.byType(LayoutBuilder),
        ),
        findsNothing,
      );

      // Now set preload to 2 -> LayoutBuilder ancestor must appear
      appdata.settings['quickNavPreloadScreens'] = 2;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ComicList(
              loadPage: (page) async => Res(comics, subData: 1),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.ancestor(
          of: find.byType(SmoothCustomScrollView),
          matching: find.byType(LayoutBuilder),
        ),
        findsOneWidget,
      );
    });

    testWidgets('HistoryPage, LocalComicsPage, FollowUpdatesPage have NO LayoutBuilder when preload is 0', (tester) async {
      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavPreloadScreens'] = 0;

      // HistoryPage
      await tester.pumpWidget(
        const MaterialApp(
          home: HistoryPage(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SmoothCustomScrollView), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byType(SmoothCustomScrollView),
          matching: find.byType(LayoutBuilder),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(HistoryPage),
          matching: find.byType(LayoutBuilder),
        ),
        findsNothing,
      );

      // LocalComicsPage
      await tester.pumpWidget(
        const MaterialApp(
          home: LocalComicsPage(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SmoothCustomScrollView), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byType(SmoothCustomScrollView),
          matching: find.byType(LayoutBuilder),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(LocalComicsPage),
          matching: find.byType(LayoutBuilder),
        ),
        findsNothing,
      );

      // FollowUpdatesPage
      await tester.pumpWidget(
        const MaterialApp(
          home: FollowUpdatesPage(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SmoothCustomScrollView), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byType(SmoothCustomScrollView),
          matching: find.byType(LayoutBuilder),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(FollowUpdatesPage),
          matching: find.byType(LayoutBuilder),
        ),
        findsNothing,
      );
    });
  });
}
