import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/utils/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/gesture_buttons.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/list_scroll_direction.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('h_viewport_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tempDir.path,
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
  test('geometry complete rows/cols no truncation', () {
    final g = horizontalViewportGeometry(width: 900, height: 600, brief: false, scale: 1);
    expect(g.cols, 2); expect(g.rows, 4); expect(g.capacity, 8); // shrunk to fit 4th row
    expect(g.rows * g.itemHeight, lessThanOrEqualTo(600));
    expect(g.cols * g.itemWidth, 900);
    final b = horizontalViewportGeometry(width: 800, height: 600, brief: true, scale: 1);
    expect(b.cols * b.itemWidth, lessThanOrEqualTo(800 + 1e-6)); // shrunk+centered
    expect(b.rows * b.itemHeight, lessThanOrEqualTo(600));
  });
  test('config global + per-surface follow/override + corrupt fallback', () async {
    appdata.settings[ListScrollDirectionPrefs.key] = {'global': 'horizontal',
      'surfaces': {'search': 'vertical', 'ranking': 'bogus'}};
    expect(ListScrollDirectionPrefs.resolve('search'), ListScrollDirection.vertical);
    expect(ListScrollDirectionPrefs.resolve('ranking'), ListScrollDirection.horizontal);
    expect(ListScrollDirectionPrefs.resolve(null), ListScrollDirection.horizontal);
    appdata.settings[ListScrollDirectionPrefs.key] = {'global': 'verticalSwipePage',
      'surfaces': {'search': 'verticalSwipePage'}};
    expect(ListScrollDirectionPrefs.resolve('search'),
        ListScrollDirection.verticalSwipePage);
    expect(ListScrollDirectionPrefs.resolve(null),
        ListScrollDirection.verticalSwipePage);
    appdata.settings[ListScrollDirectionPrefs.key] = 'corrupt';
    expect(ListScrollDirectionPrefs.resolve('search'), ListScrollDirection.vertical);
  });
  test('gesture icon horizontal list, reader priority', () {
    expect(gestureIcon('up', null, horizontalList: true), Icons.keyboard_arrow_left);
    expect(gestureIcon('down', null, horizontalList: true), Icons.keyboard_arrow_right);
    expect(gestureIcon('up', null), Icons.keyboard_arrow_up);
    // Reader mode overrides list axis.
    expect(gestureIcon('down', 'galleryRightToLeft', horizontalList: true),
        isNot(Icons.keyboard_arrow_right));
  });

  test('geometry incl spacing/padding, last row/col complete', () {
    final g = horizontalViewportGeometry(width: 996, height: 640,
        brief: false, scale: 1, horizontalPadding: 96,
        verticalPadding: 20, mainAxisSpacing: 8, crossAxisSpacing: 8);
    expect(g.cols * g.itemWidth + (g.cols - 1) * 8, lessThanOrEqualTo(900 + 1e-6));
    expect(g.rows * g.itemHeight + (g.rows - 1) * 8, lessThanOrEqualTo(620 + 1e-6));
    // Exact-fit height must not lose a row to float error.
    final exact = horizontalViewportGeometry(width: 800, height: 456,
        brief: false, scale: 1);
    expect(exact.rows, 3);
  });
  test('brief cards dynamically shrink to fit extra row, no truncation', () {
    // Natural: 2 cols x ~453 high; 1180 fits 2 rows + partial third.
    final g = horizontalViewportGeometry(width: 580, height: 1050,
        brief: true, scale: 1.5);
    expect(g.rows, 4);
    expect(g.rows * g.itemHeight, lessThanOrEqualTo(1050 + 1e-6));
    expect(g.itemWidth / g.itemHeight, closeTo(0.64, 1e-6));
    expect(g.fittedScale, greaterThanOrEqualTo(0.62));
    expect(g.cols * g.itemWidth, lessThanOrEqualTo(580 + 1e-6));
    // Detailed shrinks height similarly.
    final d = horizontalViewportGeometry(width: 800, height: 500,
        brief: false, scale: 1);
    expect(d.rows * d.itemHeight, lessThanOrEqualTo(500 + 1e-6));
    expect(d.itemHeight, lessThanOrEqualTo(152));
    // Single row taller than viewport shrinks to fit exactly.
    final t = horizontalViewportGeometry(width: 580, height: 300,
        brief: true, scale: 1.5);
    expect(t.rows, 1);
    expect(t.itemHeight, lessThanOrEqualTo(300 + 1e-6));
    // Exact fit unchanged.
    final e = horizontalViewportGeometry(width: 800, height: 456,
        brief: false, scale: 1);
    expect(e.itemHeight, 152); expect(e.fittedScale, 1);
  });
  test('anchor chunk by stable id, fallback index', () {
    final chunks = [['s@1','s@2'],['s@3','s@4'],['s@5']];
    expect(horizontalAnchorChunk(chunks, 's@4', 0), 1);
    expect(horizontalAnchorChunk(chunks, 'gone', 4), 2);
    expect(horizontalAnchorChunk(chunks, null, 99), 2);
    // Resize rechunk: anchor comic stays in restored viewport.
    final rechunked = [['s@1','s@2','s@3'],['s@4','s@5']];
    expect(horizontalAnchorChunk(rechunked, 's@4', 3), 1);
  });
  widgetTests();
  testWidgets('verticalSwipePage: swipe flips page only, no title gesture',
      (tester) async {
    _hSettings();
    appdata.settings[ListScrollDirectionPrefs.key] =
        {'global': 'verticalSwipePage'};
    final titleVis = TitleBarVisibility()..value = false;
    final key = GlobalKey<ComicListState>();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ComicList(
      key: key, surface: 'search', titleVisibility: titleVis,
      initialData: {1: _page(1, 12)}, initialMaxPage: 3,
      loadPage: (p) async => Res(_page(p, 12), subData: 3),
    ))));
    await tester.pumpAndSettle();
    expect(key.currentState!.page, 1);
    // Interior swipe right -> next data page, title untouched.
    await tester.drag(find.byType(ComicList), const Offset(160, 0));
    await tester.pumpAndSettle();
    expect(key.currentState!.page, 2, reason: 'right swipe = next page');
    expect(titleVis.value, isFalse);
    // Interior swipe left -> previous data page.
    await tester.drag(find.byType(ComicList), const Offset(-160, 0));
    await tester.pumpAndSettle();
    expect(key.currentState!.page, 1, reason: 'left swipe = previous page');
    // Edge swipe is system back/drawer: must not flip (double trigger).
    await tester.dragFrom(const Offset(10, 300), const Offset(160, 0));
    await tester.pumpAndSettle();
    expect(titleVis.value, isFalse, reason: 'no cross-axis title gesture');
    expect(key.currentState!.page, 1, reason: 'edge swipe must not flip');
    // Multi-touch: second finger invalidates, lifting one cannot flip.
    final g1 = await tester.startGesture(const Offset(300, 300));
    final g2 = await tester.startGesture(const Offset(320, 340));
    await g1.moveBy(const Offset(160, 0));
    await g2.up();
    await g1.moveBy(const Offset(80, 0));
    await g1.up();
    await tester.pumpAndSettle();
    expect(key.currentState!.page, 1, reason: 'multi-touch must not flip');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 10));
  });
}

// Widget regression: no side buttons, paging viewport reset, tall header.

Comic _c(int i) => Comic('T$i', '', '$i', '', const [], '', 'local', null, null);
List<Comic> _page(int p, int n) =>
    [for (var i = 1; i <= n; i++) _c((p - 1) * 100 + i)];

void _hSettings() {
  appdata.settings['comicListDisplayMode'] = 'paging';
  appdata.settings['quickNavEnabled'] = false;
  appdata.settings['comicDisplayMode'] = 'brief';
  appdata.settings[ListScrollDirectionPrefs.key] = {'global': 'horizontal'};
}

Widget _hList(GlobalKey<ComicListState> key, {Widget? leading}) =>
    MaterialApp(home: Scaffold(body: ComicList(
      key: key, surface: 'search',
      leadingSliver: leading,
      initialData: {1: _page(1, 12)},
      initialMaxPage: 3,
      loadPage: (p) async => Res(_page(p, 12), subData: 3),
    )));

void widgetTests() {
  testWidgets('horizontal: no side buttons, paging next->viewport0 prev->last',
      (tester) async {
    _hSettings();
    final key = GlobalKey<ComicListState>();
    await tester.pumpWidget(_hList(key));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('h-list-next')), findsNothing);
    expect(find.byKey(const ValueKey('h-list-prev')), findsNothing);
    expect(find.byKey(const ValueKey('horizontal-comic-list')), findsOneWidget);
    expect(find.text('T1'), findsWidgets);
    expect(find.byKey(const ValueKey('h-bottom-paging')), findsNothing,
        reason: 'no bottom paging before last viewport');
    await tester.drag(find.byType(PageView), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('h-bottom-paging')), findsOneWidget);
    expect(find.text('Page 1 / 3'), findsWidgets);
    await tester.tap(find.text('Next').last);
    await tester.pumpAndSettle();
    expect(find.text('T101'), findsWidgets,
        reason: 'new data page starts at viewport 0');
    await tester.drag(find.byType(PageView), const Offset(-600, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back').last);
    await tester.pumpAndSettle();
    expect(find.text('T12'), findsWidgets,
        reason: 'prev data page lands on last viewport');
    expect(find.text('T1'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 10));
  });

  testWidgets('horizontal: header taller than viewport loses no cards',
      (tester) async {
    _hSettings();
    final key = GlobalKey<ComicListState>();
    await tester.pumpWidget(_hList(key,
        leading: const SliverToBoxAdapter(
            child: SizedBox(height: 900, child: Text('BIGHEADER')))));
    await tester.pumpAndSettle();
    expect(find.text('BIGHEADER'), findsWidgets);
    await tester.drag(find.byType(PageView), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('T1'), findsWidgets,
        reason: 'first card on next viewport, not lost under header');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 10));
  });

  testWidgets('blank space shifts list down, title auto-shows on top',
      (tester) async {
    _hSettings();
    final titleVis = TitleBarVisibility()..value = false;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ComicList(
      surface: 'search', titleVisibility: titleVis,
      initialData: {1: _page(1, 2)},
      initialMaxPage: 1,
      loadPage: (p) async => Res(_page(p, 2), subData: 1),
    ))));
    await tester.pumpAndSettle();
    expect(titleVis.value, isTrue,
        reason: 'single viewport + blank -> title auto-shows in top blank');
    expect(tester.getBottomLeft(find.text('T1').first).dy,
        greaterThan(500),
        reason: 'grid bottom-aligned, blank collects at top');
    expect(find.text('T1'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 10));
  });

  testWidgets('appbar hides on scroll up, shows on down, ignores horizontal',
      (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      extendBodyBehindAppBar: true,
      appBar: Appbar(title: const Text('TITLEBAR'),
          titleVisibility: TitleBarVisibility()..value = false),
      body: ListView.builder(
          itemCount: 60,
          itemBuilder: (_, i) => SizedBox(height: 80, child: Text('row$i'))),
    )));
    await tester.pumpAndSettle();
    AnimatedSlide slide() =>
        tester.widget(find.byKey(const ValueKey('appbar-slide')));
    expect(slide().offset.dy, lessThan(0), reason: 'list title default hidden via controller');
    await tester.fling(find.byType(ListView), const Offset(0, 600), 2000);
    await tester.pumpAndSettle();
    expect(slide().offset, Offset.zero, reason: 'swipe down shows');
    await tester.fling(find.byType(ListView), const Offset(0, -900), 3000);
    await tester.pumpAndSettle();
    expect(slide().offset.dy, lessThan(0), reason: 'swipe up hides');
  });

  testWidgets('second show-swipe opens filter, direction follows swipe',
      (tester) async {
    // Vertical list: swipe right shows title, again -> callback (1,0).
    appdata.settings[ListScrollDirectionPrefs.key] = null;
    final titleVis = TitleBarVisibility()..value = false;
    Offset? again;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ComicList(
      surface: 'category', titleVisibility: titleVis,
      onTitleShowGestureAgain: (d) => again = d,
      initialData: {1: _page(1, 20)},
      initialMaxPage: 1,
      loadPage: (p) async => Res(_page(p, 20), subData: 1),
    ))));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ComicList), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(titleVis.value, isTrue, reason: 'first swipe right shows title');
    expect(again, isNull, reason: 'same drag must not open filter');
    await tester.drag(find.byType(ComicList), const Offset(120, 0));
    await tester.pumpAndSettle();
    expect(again, const Offset(1, 0),
        reason: 'second swipe right -> filter from left');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 10));
  });

  testWidgets('directional filter panel enters from swipe side',
      (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
      ctx = c;
      return const Scaffold(body: SizedBox.expand());
    })));
    showDirectionalFilterPanel(ctx,
        swipeDirection: const Offset(1, 0),
        builder: (_) => const SizedBox(
            key: ValueKey('panel-body'), width: 300, height: 200));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    var rect = tester.getRect(find.byKey(const ValueKey('directional-filter-panel')));
    expect(rect.left, 0, reason: 'swipe right -> panel anchored left');
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();
    showDirectionalFilterPanel(ctx,
        swipeDirection: const Offset(0, 1),
        builder: (_) => const SizedBox(
            key: ValueKey('panel-body'), width: 300, height: 200));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    rect = tester.getRect(find.byKey(const ValueKey('directional-filter-panel')));
    expect(rect.top, 0, reason: 'swipe down -> panel anchored top');
  });

  testWidgets('filter panel stays inside its pane in dual pane',
      (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    var rightTaps = 0;
    Widget pane(String label, {VoidCallback? onTap}) => Navigator(
          onGenerateRoute: (_) => MaterialPageRoute(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: ValueKey('pane-$label'),
                  onPressed: onTap ??
                      () => showDirectionalFilterPanel(ctx,
                          swipeDirection: const Offset(0, 1),
                          // Wide content: must be clamped to the pane.
                          builder: (_) => const SizedBox(
                              width: 800, height: 200)),
                  child: Text(label),
                ),
              ),
            ),
          ),
        );
    await tester.pumpWidget(MaterialApp(
      home: Row(children: [
        Expanded(
            child: MediaQuery(
                data: const MediaQueryData(size: Size(400, 600)),
                child: pane('left'))),
        Expanded(
            child: MediaQuery(
                data: const MediaQueryData(size: Size(400, 600)),
                child: pane('right', onTap: () => rightTaps++))),
      ]),
    ));
    await tester.tap(find.byKey(const ValueKey('pane-left')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final rect =
        tester.getRect(find.byKey(const ValueKey('directional-filter-panel')));
    expect(rect.left, 0);
    expect(rect.right, lessThanOrEqualTo(400),
        reason: 'panel must not cross into the right pane');
    expect(rect.top, 0, reason: 'direction preserved: enters from top');
    // Barrier is pane-local too: right pane stays interactive.
    await tester.tap(find.byKey(const ValueKey('pane-right')));
    await tester.pump();
    expect(rightTaps, 1, reason: 'other pane not blocked by barrier');
    expect(find.byKey(const ValueKey('directional-filter-panel')),
        findsOneWidget);
  });

  Future<void> dragSteps(WidgetTester tester, Offset start, Offset total,
      {int steps = 3}) async {
    final g = await tester.startGesture(start);
    for (var i = 0; i < steps; i++) {
      await g.moveBy(total / steps.toDouble());
      await tester.pump();
    }
    await g.up();
    await tester.pumpAndSettle();
  }

  testWidgets('horizontal guards: edge drags must not flip viewport',
      (tester) async {
    _hSettings();
    final key = GlobalKey<ComicListState>();
    await tester.pumpWidget(_hList(key));
    await tester.pumpAndSettle();
    expect(key.currentState!.horizontalViewportIndex, 0);
    // Right-edge drag leftwards: system gesture zone, no flip.
    await dragSteps(tester, const Offset(790, 300), const Offset(-600, 0));
    expect(key.currentState!.horizontalViewportIndex, 0,
        reason: 'right-edge drag must not flip viewport');
    expect(find.byKey(const ValueKey('h-bottom-paging')), findsNothing);
    expect(find.text('T1'), findsWidgets);
    // Interior drag still flips to the last viewport.
    await tester.drag(find.byType(PageView), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('h-bottom-paging')), findsOneWidget);
    final lastIndex = key.currentState!.horizontalViewportIndex;
    expect(lastIndex, greaterThan(0));
    // Left-edge drag rightwards is system back: must not also flip back.
    await dragSteps(tester, const Offset(10, 300), const Offset(600, 0));
    expect(key.currentState!.horizontalViewportIndex, lastIndex,
        reason: 'left-edge drag must not double-trigger back + flip');
    expect(find.byKey(const ValueKey('h-bottom-paging')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 10));
  });

  testWidgets('horizontal guards: editable/search drag must not flip',
      (tester) async {
    _hSettings();
    final key = GlobalKey<ComicListState>();
    await tester.pumpWidget(_hList(key,
        leading: const SliverToBoxAdapter(
            child: SizedBox(height: 80, child: TextField()))));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    final fieldCenter = tester.getCenter(find.byType(TextField));
    await dragSteps(tester, fieldCenter, const Offset(-600, 0));
    expect(key.currentState!.horizontalViewportIndex, 0,
        reason: 'horizontal drag in search field must not flip viewport');
    expect(find.byKey(const ValueKey('h-bottom-paging')), findsNothing);
    // Interior drag afterwards still flips (guard is per-pointer).
    await tester.drag(find.byType(PageView), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(key.currentState!.horizontalViewportIndex, greaterThan(0));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 10));
  });

  testWidgets('horizontal guards: multitouch must not flip, snaps back',
      (tester) async {
    _hSettings();
    final key = GlobalKey<ComicListState>();
    await tester.pumpWidget(_hList(key));
    await tester.pumpAndSettle();
    final g1 = await tester.startGesture(const Offset(400, 300));
    await g1.moveBy(const Offset(-300, 0));
    await tester.pump();
    // Second finger invalidates the whole gesture.
    final g2 = await tester.startGesture(const Offset(420, 340));
    await tester.pump();
    await g1.moveBy(const Offset(-300, 0));
    await tester.pump();
    await g2.up();
    await g1.moveBy(const Offset(-100, 0));
    await tester.pump();
    await g1.up();
    await tester.pumpAndSettle();
    expect(key.currentState!.horizontalViewportIndex, 0,
        reason: 'multitouch drag must not flip viewport');
    expect(find.byKey(const ValueKey('h-bottom-paging')), findsNothing);
    expect(find.text('T1'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 10));
  });

  testWidgets(
      'horizontal guards: long-press then drag must not flip or show title',
      (tester) async {
    _hSettings();
    final key = GlobalKey<ComicListState>();
    final titleVis = TitleBarVisibility()..value = false;
    await tester.pumpWidget(MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        // Test font is wider than device fonts; keep menu entries
        // from overflowing their fixed-width row.
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(0.5)),
            child: child!),
        home: Scaffold(body: ComicList(
      key: key, surface: 'search', titleVisibility: titleVis,
      initialData: {1: _page(1, 12)},
      initialMaxPage: 3,
      loadPage: (p) async => Res(_page(p, 12), subData: 3),
    ))));
    await tester.pumpAndSettle();
    expect(titleVis.value, isFalse);
    // Hold past the long-press timeout (tile menu appears ~500ms),
    // then drag horizontally with the same pointer.
    final g = await tester.startGesture(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 600));
    for (var i = 0; i < 3; i++) {
      await g.moveBy(const Offset(-200, 0));
      await tester.pump();
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(key.currentState!.horizontalViewportIndex, 0,
        reason: 'drag after long-press menu must not flip viewport');
    expect(titleVis.value, isFalse,
        reason: 'drag after long-press menu must not toggle title');
    expect(find.byKey(const ValueKey('h-bottom-paging')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 10));
  });

  testWidgets(
      'vertical list: drag right after long-press menu must not show title',
      (tester) async {
    // Guard window aligned to kLongPressTimeout (~500ms): at 600ms
    // the menu is already up, so the drag is not a title swipe.
    appdata.settings['comicListDisplayMode'] = 'paging';
    appdata.settings['quickNavEnabled'] = false;
    appdata.settings['comicDisplayMode'] = 'brief';
    appdata.settings[ListScrollDirectionPrefs.key] = null;
    final titleVis = TitleBarVisibility()..value = false;
    await tester.pumpWidget(MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        // Test font is wider than device fonts; keep menu entries
        // from overflowing their fixed-width row.
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(0.5)),
            child: child!),
        home: Scaffold(body: ComicList(
      surface: 'category', titleVisibility: titleVis,
      initialData: {1: _page(1, 20)},
      initialMaxPage: 1,
      loadPage: (p) async => Res(_page(p, 20), subData: 1),
    ))));
    await tester.pumpAndSettle();
    final g = await tester.startGesture(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 600));
    await g.moveBy(const Offset(160, 0));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(titleVis.value, isFalse,
        reason: 'post-menu drag must not trigger title gesture');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 10));
  });

  testWidgets(
      'horizontal continuous: later-page error has retry, does not block',
      (tester) async {
    _hSettings();
    appdata.settings['comicListDisplayMode'] = 'continuous';
    final key = GlobalKey<ComicListState>();
    final requested = <int>[];
    var failPage2 = true;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ComicList(
      key: key, surface: 'search',
      initialData: {1: _page(1, 12)},
      initialMaxPage: 2,
      loadPage: (p) async {
        requested.add(p);
        if (p == 2 && failPage2) return Res.error('page2 down');
        return Res(_page(p, 12), subData: 2);
      },
    ))));
    await tester.pumpAndSettle();
    // Near-end auto-load attempted page 2 and failed: retry entry is
    // visible and auto-loading does not loop on the error.
    expect(requested, [2]);
    expect(find.byKey(const ValueKey('h-continuous-error')), findsOneWidget);
    expect(find.text('page2 down'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(requested, [2], reason: 'error must not auto-retry in a loop');
    // Explicit retry loads the failed page.
    failPage2 = false;
    await tester.tap(find.byKey(const ValueKey('h-continuous-retry')));
    await tester.pumpAndSettle();
    expect(requested, [2, 2]);
    expect(find.byKey(const ValueKey('h-continuous-error')), findsNothing);
    expect(key.currentState!.errorMessage, isNull);
    expect(key.currentState!.data.keys, contains(2));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 10));
  });
}
