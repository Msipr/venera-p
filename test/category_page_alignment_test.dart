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
import 'package:venera/foundation/res.dart';
import 'package:venera/utils/translations.dart';

List<Comic> _createMockComics(String prefix, int start, int count) {
  return List.generate(
    count,
    (i) => Comic(
      '$prefix ${start + i}',
      '',
      '${prefix}_id_${start + i}',
      null,
      null,
      'Description for comic ${start + i}',
      'local',
      null,
      null,
    ),
  );
}

Widget _buildCategoryMockApp({
  required Widget child,
  required Size size,
  double topPadding = 0.0,
}) {
  return MaterialApp(
    home: Scaffold(
      body: MediaQuery(
        data: MediaQueryData(
          size: size,
          padding: EdgeInsets.only(top: topPadding),
        ),
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: Column(
            children: [
              Container(
                height: 60,
                width: double.infinity,
                color: Colors.grey.shade800,
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: const Text('TabBar Mock 60px', style: TextStyle(color: Colors.white)),
              ),
              Expanded(
                child: Row(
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
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('category_alignment_test_');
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
    appdata.settings['comicListDisplayMode'] = 'continuous';
    QuickNavController.instance.resetForTest();
  });

  for (final topPadding in [0.0, 60.0]) {
    for (final mode in ['brief', 'detailed']) {
      for (final height in [600.0, 733.0, 900.0]) {
        testWidgets(
          'CategoryPage alignment with 60px TabBar & 116px Sidebar: mode=$mode, height=$height, topPadding=$topPadding',
          (tester) async {
            tester.view.physicalSize = Size(1200, height);
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);

            appdata.settings['comicDisplayMode'] = mode;

            final comics = _createMockComics('CatComic', 0, 100);

            // Replicate CategoryComicsPage structure:
            // Scaffold(
            //   extendBodyBehindAppBar: true,
            //   appBar: Appbar(title: Text('All')),
            //   body: ComicList(leadingSliver: options.paddingTop(...).toSliver()),
            // )
            await tester.pumpWidget(
              _buildCategoryMockApp(
                size: Size(1200, height),
                topPadding: topPadding,
                child: Scaffold(
                  extendBodyBehindAppBar: true,
                  appBar: const Appbar(
                    title: Text('Category All'),
                  ),
                  body: ComicList(
                    leadingSliver: Container(
                      height: 48,
                      color: Colors.amber.withValues(alpha: 0.2),
                      alignment: Alignment.center,
                      child: const Text('Option Chips 48px'),
                    ).paddingTop(56.0 + topPadding).toSliver(),
                    loadPage: (page) async {
                      return Res(comics);
                    },
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            // Locate AppBar and measure its global bottom
            final appBarFinder = find.byType(Appbar);
            expect(appBarFinder, findsOneWidget);
            final appBarBottomGlobal = tester.getBottomLeft(appBarFinder).dy;

            // Locate Viewport and measure its global top and bottom
            final scrollableFinder = find.descendant(
              of: find.byType(ComicList),
              matching: find.byType(Scrollable),
            ).first;
            final scrollableState = tester.state<ScrollableState>(scrollableFinder);
            final position = scrollableState.position;
            final viewportBottomGlobal = tester.getBottomLeft(scrollableFinder).dy;

            final downBtn = find.byKey(const ValueKey('quick-nav-down'));
            final upBtn = find.byKey(const ValueKey('quick-nav-up'));

            // 1. Single click DOWN from offset 0
            expect(position.pixels, equals(0.0));
            await tester.tap(downBtn);
            await tester.pumpAndSettle();

            expect(position.pixels, greaterThan(0.0));

            // Find all visible ComicTiles below or at the AppBar bottom
            final comicTiles = find.byType(ComicTile).evaluate().toList();
            expect(comicTiles, isNotEmpty);

            // Find the top-most visible ComicTile after scroll
            double? firstRowTop;
            for (final tile in comicTiles) {
              final box = tile.findRenderObject() as RenderBox;
              final topGlobal = box.localToGlobal(Offset.zero).dy;
              if (topGlobal >= appBarBottomGlobal - 1.0) {
                if (firstRowTop == null || topGlobal < firstRowTop) {
                  firstRowTop = topGlobal;
                }
              }
            }

            expect(firstRowTop, isNotNull);
            // Assert that the first full row aligns precisely with the AppBar bottom (error <= 0.5px)
            expect(
              (firstRowTop! - appBarBottomGlobal).abs(),
              lessThanOrEqualTo(0.5),
              reason: 'First full row top ($firstRowTop) must align with AppBar bottom ($appBarBottomGlobal)',
            );

            // Assert that no comic tile is partially visible in the gap between viewportTop and appBarBottomGlobal
            // (i.e. No leaked half-rows between appBarBottom and firstRowTop)
            for (final tile in comicTiles) {
              final box = tile.findRenderObject() as RenderBox;
              final top = box.localToGlobal(Offset.zero).dy;
              final bottom = top + box.size.height;
              // If an item is above the first row, it must not extend below the AppBar bottom
              if (top < firstRowTop - 1.0) {
                expect(
                  bottom,
                  lessThanOrEqualTo(appBarBottomGlobal + 0.5),
                  reason: 'No comic item should leak between AppBar bottom and first full row',
                );
              }
            }

            // 2. Perform 5 more DOWN clicks (6 total)
            for (int step = 0; step < 5; step++) {
              final prevMax = position.maxScrollExtent;
              await tester.tap(downBtn);
              await tester.pumpAndSettle();

              final tiles = find.byType(ComicTile).evaluate().toList();
              double? rowTop;
              for (final tile in tiles) {
                final box = tile.findRenderObject() as RenderBox;
                final topGlobal = box.localToGlobal(Offset.zero).dy;
                if (topGlobal >= appBarBottomGlobal - 1.0) {
                  if (rowTop == null || topGlobal < rowTop) {
                    rowTop = topGlobal;
                  }
                }
              }
              if (rowTop != null && position.pixels < prevMax) {
                expect(
                  (rowTop - appBarBottomGlobal).abs(),
                  lessThanOrEqualTo(0.5),
                  reason: 'Step $step DOWN: first row top ($rowTop) must align with AppBar bottom ($appBarBottomGlobal)',
                );
              }
            }

            // 3. Perform 6 UP clicks
            for (int step = 0; step < 6; step++) {
              await tester.tap(upBtn);
              await tester.pumpAndSettle();

              if (position.pixels <= 0.0) break;

              final tiles = find.byType(ComicTile).evaluate().toList();
              double? rowBottom;
              for (final tile in tiles) {
                final box = tile.findRenderObject() as RenderBox;
                final bottomGlobal = box.localToGlobal(Offset(0, box.size.height)).dy;
                if (bottomGlobal <= viewportBottomGlobal + 1.0) {
                  if (rowBottom == null || bottomGlobal > rowBottom) {
                    rowBottom = bottomGlobal;
                  }
                }
              }
              if (rowBottom != null) {
                expect(
                  (rowBottom - viewportBottomGlobal).abs(),
                  lessThanOrEqualTo(0.5),
                  reason: 'Step $step UP: last row bottom ($rowBottom) must align with viewport bottom ($viewportBottomGlobal)',
                );
              }
            }
          },
        );
      }
    }
  }

  testWidgets(
    'Search / Favorites page pinned sliver structure with 60px TabBar & 116px Sidebar continues to snap cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 733);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      appdata.settings['comicDisplayMode'] = 'brief';

      final comics = _createMockComics('FavComic', 0, 100);
      final searchBarController = SearchBarController();

      await tester.pumpWidget(
        _buildCategoryMockApp(
          size: const Size(1200, 733),
          child: PaneScope(
            pane: QuickNavPane.single,
            child: SmoothCustomScrollView(
              slivers: [
                SliverSearchBar(
                  controller: searchBarController,
                ),
                SliverGridComics(
                  comics: comics,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final searchBarBoxFinder = find.descendant(
        of: find.byType(SliverSearchBar),
        matching: find.byType(Container),
      ).first;
      expect(searchBarBoxFinder, findsOneWidget);
      final searchBarBottomGlobal = tester.getBottomLeft(searchBarBoxFinder).dy;

      final downBtn = find.byKey(const ValueKey('quick-nav-down'));
      await tester.tap(downBtn);
      await tester.pumpAndSettle();

      // Verify top-most item aligns to searchBarBottomGlobal
      final comicTiles = find.byType(ComicTile).evaluate().toList();
      double? firstRowTop;
      for (final tile in comicTiles) {
        final box = tile.findRenderObject() as RenderBox;
        final topGlobal = box.localToGlobal(Offset.zero).dy;
        if (topGlobal >= searchBarBottomGlobal - 1.0) {
          if (firstRowTop == null || topGlobal < firstRowTop) {
            firstRowTop = topGlobal;
          }
        }
      }
      expect(firstRowTop, isNotNull);
      expect(
        (firstRowTop! - searchBarBottomGlobal).abs(),
        lessThanOrEqualTo(0.5),
        reason: 'SliverSearchBar pinned header: item top must align with search bar bottom',
      );
    },
  );
}
