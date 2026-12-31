import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/gesture_buttons.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/gesture_buttons.dart';
import 'package:venera/pages/settings/settings_page.dart';

void main() {
  test(
    'parse defaults corrupt clamp; v1 separate floating migrates to pair',
    () {
      expect(GestureButtonsState.parse(null).order, ['up', 'down']);
      expect(GestureButtonsState.parse('x').floatingPair, isNull);
      // v1: only up floating -> pair floats there, both together
      final v1 = GestureButtonsState.parse({
        'order': ['down', 'down', 'bad'],
        'floating': {
          'up': [2, -1],
          'bad': [0, 0],
        },
        'size': 'large',
        'style': 'invert',
      });
      expect(v1.order, ['down', 'up']);
      expect(v1.floatingPair, const Offset(1, 0));
      expect(v1.size, GestureButtonSize.large);
      // v1: both floating separately -> averaged pair position
      final both = GestureButtonsState.parse({
        'floating': {
          'up': [0.8, 0.2],
          'down': [0.9, 0.4],
        },
      });
      expect(both.floatingPair!.dx, closeTo(0.85, 1e-9));
      expect(both.floatingPair!.dy, closeTo(0.3, 1e-9));
      // v2 round trip incl navIndex
      final s = GestureButtonsState(
        floatingPair: const Offset(0.5, 0.5),
        navIndex: 3,
      );
      final round = GestureButtonsState.parse(s.encode());
      expect(round.floatingPair, const Offset(0.5, 0.5));
      expect(round.navIndex, 3);
      expect(GestureButtonsState.parse({'navIndex': 'x'}).navIndex, -1);
      final custom = GestureButtonsState.parse({
        'style': 'custom',
        'customColor': 0xFFE91E63,
        'customOpacity': 5,
      });
      expect(custom.style, GestureButtonStyle.custom);
      expect(custom.customColor, 0xFFE91E63);
      expect(custom.customOpacity, 1.0); // clamped
      expect(
        GestureButtonsState.parse(custom.encode()).customColor,
        0xFFE91E63,
      );
      for (final style in GestureButtonStyle.values) {
        final st = GestureButtonsState(style: style);
        expect(GestureButtonsState.parse(st.encode()).style, style);
      }
      expect(GestureButtonStyle.transparent.usesCustomColor, isFalse);
      expect(GestureButtonStyle.iconTint.usesCustomColor, isTrue);
      expect(GestureButtonStyle.backgroundTint.usesCustomColor, isTrue);
    },
  );
  test('rectangle shape width/height parse clamp roundtrip', () {
    final r = GestureButtonsState.parse({
      'shape': 'rectangle',
      'buttonWidth': 9999,
      'buttonHeight': 1,
    });
    expect(r.shape, GestureButtonShape.rectangle);
    expect(r.buttonWidth, 200);
    expect(r.buttonHeight, 36);
    expect(r.effectiveWidth, 200);
    expect(r.effectiveHeight, 36);
    final round = GestureButtonsState.parse(
      GestureButtonsState(
        shape: GestureButtonShape.rectangle,
        buttonWidth: 80,
        buttonHeight: 420,
      ).encode(),
    );
    expect(round.shape, GestureButtonShape.rectangle);
    expect(round.buttonWidth, 80);
    expect(round.buttonHeight, 420);
    expect(
      GestureButtonsState.parse({'shape': 'bogus'}).shape,
      GestureButtonShape.circle,
    );
    expect(GestureButtonsState().effectiveWidth, 56); // circle diameter
  });
  testWidgets('rectangle strip full hit area, icon centered', (tester) async {
    final c = GestureButtonsController.instance;
    c.ensureLoaded();
    c.state = GestureButtonsState(
      floatingPair: const Offset(0.92, 0.5),
      shape: GestureButtonShape.rectangle,
      buttonWidth: 90,
      buttonHeight: 240,
      style: GestureButtonStyle.transparent,
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Stack(children: [SizedBox.expand(), FloatingGestureLayer()]),
      ),
    );
    await tester.pumpAndSettle();
    final up = find.byKey(const ValueKey('floating-gesture-up'));
    expect(tester.getSize(up), const Size(90, 240));
    final icon = find.descendant(of: up, matching: find.byType(Icon));
    expect(tester.getCenter(icon), tester.getCenter(up));
    // Tap near strip edge (far from icon) still hits.
    await tester.tapAt(tester.getTopLeft(up) + const Offset(4, 4));
    await tester.pump();
    expect(tester.takeException(), isNull);
    c.state = GestureButtonsState();
  });
  test('direction mapping all modes', () {
    expect(gestureArrowDirection('up', 'galleryLeftToRight'), 'left');
    expect(gestureArrowDirection('down', 'galleryLeftToRight'), 'right');
    expect(gestureArrowDirection('up', 'galleryRightToLeft'), 'right');
    expect(gestureArrowDirection('down', 'continuousRightToLeft'), 'left');
    expect(gestureArrowDirection('up', 'galleryTopToBottom'), 'up');
    expect(gestureArrowDirection('down', 'continuousTopToBottom'), 'down');
    expect(gestureArrowDirection('up', null), 'up');
  });
  testWidgets('floating pair renders together both styles sizes', (
    tester,
  ) async {
    final c = GestureButtonsController.instance;
    c.ensureLoaded();
    c.state = GestureButtonsState(
      floatingPair: const Offset(0.9, 0.4),
      size: GestureButtonSize.large,
      style: GestureButtonStyle.invert,
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Stack(children: [SizedBox.expand(), FloatingGestureLayer()]),
      ),
    );
    expect(find.byKey(const ValueKey('floating-gesture-pair')), findsOneWidget);
    expect(find.byKey(const ValueKey('floating-gesture-up')), findsOneWidget);
    expect(find.byKey(const ValueKey('floating-gesture-down')), findsOneWidget);
    final upY = tester
        .getCenter(find.byKey(const ValueKey('floating-gesture-up')))
        .dy;
    final downY = tester
        .getCenter(find.byKey(const ValueKey('floating-gesture-down')))
        .dy;
    expect(downY - upY, closeTo(72 + 8, 1)); // stacked as one pair
    c.state.style = GestureButtonStyle.frosted;
    c.state.size = GestureButtonSize.small;
    await tester.pumpWidget(
      const MaterialApp(
        home: Stack(children: [SizedBox.expand(), FloatingGestureLayer()]),
      ),
    );
    expect(tester.takeException(), isNull);
    c.state = GestureButtonsState();
  });

  testWidgets(
    'docked pair long-press drag right floats pair together (no tooltip)',
    (tester) async {
      final c = GestureButtonsController.instance;
      c.state = GestureButtonsState();
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: 72,
                child: DockedGesturePair(showTitle: false),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final up = find.byKey(const ValueKey('quick-nav-up'));
      expect(up, findsOneWidget);
      expect(find.byKey(const ValueKey('quick-nav-down')), findsOneWidget);
      expect(
        find.ancestor(of: up, matching: find.byType(Tooltip)),
        findsNothing,
      );
      final gesture = await tester.startGesture(tester.getCenter(up));
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveBy(const Offset(200, 0));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(c.state.isFloating, isTrue, reason: 'pair must drag out together');
      c.state = GestureButtonsState();
    },
  );

  testWidgets(
    'nav slots: pair inserts between individual icons, placeholder shifts',
    (tester) async {
      appdata.settings['quickNavEnabled'] = true;
      final c = GestureButtonsController.instance;
      c.state = GestureButtonsState(navIndex: 1); // between icon0 and icon1
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                SizedBox(
                  width: 72,
                  child: NaviPane(
                    paneItems: [
                      PaneItemEntry(
                        label: 'A',
                        icon: Icons.home,
                        activeIcon: Icons.home,
                      ),
                      PaneItemEntry(
                        label: 'B',
                        icon: Icons.search,
                        activeIcon: Icons.search,
                      ),
                      PaneItemEntry(
                        label: 'C',
                        icon: Icons.settings,
                        activeIcon: Icons.settings,
                      ),
                    ],
                    paneActions: const [],
                    pageBuilder: (_) => const SizedBox.expand(),
                    observer: NaviObserver(),
                    navigatorKey: GlobalKey<NavigatorState>(),
                  ),
                ),
                const Expanded(child: SizedBox.expand()),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      final aY = tester.getCenter(find.byKey(const ValueKey('navi-side-0'))).dy;
      final pairY = tester
          .getCenter(find.byKey(const ValueKey('docked-gesture-pair')))
          .dy;
      final bY = tester.getCenter(find.byKey(const ValueKey('navi-side-1'))).dy;
      expect(pairY, greaterThan(aY));
      expect(
        pairY,
        lessThan(bY),
        reason: 'pair slot sits between individual icons A and B',
      );
      // Regression: desktop switcher strip must not vanish, pair = 2 slots.
      expect(
        find.byKey(const ValueKey('sidebar-desktop-add-btn')),
        findsOneWidget,
        reason: 'desktop add button restored',
      );
      expect(find.byType(SidebarDesktopSwitcher), findsOneWidget);
      final pairSize = tester.getSize(
        find.byKey(const ValueKey('docked-gesture-pair')),
      );
      expect(pairSize.height, 76, reason: 'pair height = 2 icon slots');
      expect(find.byKey(const ValueKey('quick-nav-up')), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-nav-down')), findsOneWidget);
      // Live placeholder at hover index shifts neighbours down
      c.setPairDragging(true);
      c.setHoverNavIndex(0);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('gesture-pair-placeholder')),
        findsOneWidget,
      );
      expect(
        tester
            .getSize(find.byKey(const ValueKey('gesture-pair-placeholder')))
            .height,
        76,
        reason: 'placeholder height = pair height = 2 slots',
      );
      final aY2 = tester
          .getCenter(find.byKey(const ValueKey('navi-side-0')))
          .dy;
      expect(
        aY2,
        greaterThan(aY + 40),
        reason: 'placeholder pushes slot A down',
      );
      c.setPairDragging(false);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('gesture-pair-placeholder')),
        findsNothing,
      );
      // Real long-press drag within nav: hover shows placeholder, drop inserts
      final drag = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('quick-nav-up'))),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await drag.moveTo(
        tester.getCenter(find.byKey(const ValueKey('navi-side-2'))),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('gesture-pair-placeholder')),
        findsOneWidget,
        reason: 'live placeholder while dragging pair over nav slots',
      );
      await drag.up();
      await tester.pump();
      expect(c.state.isFloating, isFalse);
      expect(
        c.state.navIndex,
        inInclusiveRange(2, 3),
        reason: 'drop inserts pair slot around icon C',
      );
      c.state = GestureButtonsState();
    },
  );

  testWidgets('nav pair drag onto panel floats and displays', (tester) async {
    appdata.settings['quickNavEnabled'] = true;
    final c = GestureButtonsController.instance;
    c.state = GestureButtonsState(navIndex: 1);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 72,
                    child: NaviPane(
                      paneItems: [
                        PaneItemEntry(
                          label: 'A',
                          icon: Icons.home,
                          activeIcon: Icons.home,
                        ),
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
                  Expanded(
                    child: DragTarget<Object>(
                      // Mimics dual-pane panel target accepting non-tab drags.
                      onWillAcceptWithDetails: (_) => true,
                      onAcceptWithDetails: (_) {},
                      builder: (_, __, ___) => const SizedBox.expand(),
                    ),
                  ),
                ],
              ),
              const FloatingGestureLayer(),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    final drag = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('quick-nav-up'))),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await drag.moveTo(const Offset(400, 300)); // onto the panel
    await tester.pump();
    await drag.up();
    await tester.pump();
    expect(c.state.isFloating, isTrue, reason: 'drop on panel must float');
    expect(
      find.byKey(const ValueKey('floating-gesture-pair')),
      findsOneWidget,
      reason: 'floating pair must display on panel',
    );
    expect(find.byKey(const ValueKey('floating-gesture-up')), findsOneWidget);
    expect(find.byKey(const ValueKey('floating-gesture-down')), findsOneWidget);
    c.state = GestureButtonsState();
  });

  testWidgets('reader click: other-pane reader prev/next + chapter boundary', (
    tester,
  ) async {
    appdata.settings['quickNavEnabled'] = true;
    appdata.settings['quickNavReaderPagingEnabled'] = true;
    QuickNavController.instance.resetForTest();
    QuickNavController.instance.setDualPaneActive(true);
    QuickNavController.instance.setActivePane(QuickNavPane.left); // nav side
    var chapter = 1, page = 2;
    const pagesPerChapter = 2, chapters = 2;
    late BuildContext readerCtx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) {
            readerCtx = ctx;
            return const SizedBox.expand();
          },
        ),
      ),
    );
    // Reader lives in RIGHT pane while activePane=left (dual-pane screenshot).
    QuickNavController.instance.registerReader(
      Object(),
      QuickNavPane.right,
      readerCtx,
      toNextPage: () {
        // mirrors ReaderState.toNextPage boundary semantics
        if (page >= pagesPerChapter) {
          if (chapter < chapters) {
            chapter++;
            page = 1;
          }
        } else {
          page++;
        }
      },
      toPrevPage: () {
        if (page <= 1) {
          if (chapter > 1) {
            chapter--;
            page = pagesPerChapter;
          }
        } else {
          page--;
        }
      },
      exit: () {},
      modeKeyOf: () => 'galleryRightToLeft',
    );
    expect(
      QuickNavController.instance.resolve().actionType,
      QuickNavActionType.reader,
    );
    QuickNavController.instance.handleDown(); // last page -> next chapter
    expect((chapter, page), (2, 1));
    QuickNavController.instance.handleDown();
    expect((chapter, page), (2, 2));
    QuickNavController.instance.handleUp();
    expect((chapter, page), (2, 1));
    QuickNavController.instance
        .handleUp(); // first page -> prev chapter last page
    expect((chapter, page), (1, 2));
    QuickNavController.instance.resetForTest();
  });

  testWidgets(
    'floating pair over reader: direction icons, tap paging, long-press drag',
    (tester) async {
      appdata.settings['quickNavEnabled'] = true;
      appdata.settings['quickNavReaderPagingEnabled'] = true;
      QuickNavController.instance.resetForTest();
      final c = GestureButtonsController.instance;
      c.ensureLoaded();
      c.state = GestureButtonsState(floatingPair: const Offset(0.85, 0.5));
      var modeKey = 'galleryRightToLeft';
      var page = 1, chapter = 1;
      var readerTaps = 0;
      late BuildContext readerCtx;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) =>
              Stack(children: [child!, const FloatingGestureLayer()]),
          home: Builder(
            builder: (ctx) {
              readerCtx = ctx;
              // Reader-like full-screen translucent listener + tap/scale arena.
              return Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (_) => readerTaps++,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {},
                  onDoubleTap: () {},
                  onScaleUpdate: (_) {},
                  child: const SizedBox.expand(),
                ),
              );
            },
          ),
        ),
      );
      QuickNavController.instance.registerReader(
        Object(),
        QuickNavPane.right,
        readerCtx,
        toNextPage: () {
          if (page >= 2) {
            chapter++;
            page = 1;
          } else {
            page++;
          }
        },
        toPrevPage: () {
          if (page <= 1) {
            chapter--;
            page = 2;
          } else {
            page--;
          }
        },
        exit: () {},
        modeKeyOf: () => modeKey,
      );
      await tester.pump();
      Icon iconOf(String id) => tester.widget<Icon>(
        find.descendant(
          of: find.byKey(ValueKey('floating-gesture-$id')),
          matching: find.byType(Icon),
        ),
      );
      // RTL: prev -> right arrow, next -> left arrow.
      expect(iconOf('up').icon, Icons.keyboard_arrow_right);
      expect(iconOf('down').icon, Icons.keyboard_arrow_left);
      // Tap next (down disc) pages; reader underneath must not get the tap.
      await tester.tap(find.byKey(const ValueKey('floating-gesture-down')));
      await tester.pump();
      expect((chapter, page), (1, 2));
      expect(
        readerTaps,
        0,
        reason: 'floating pair must win hit test over reader',
      );
      await tester.tap(find.byKey(const ValueKey('floating-gesture-down')));
      await tester.pump();
      expect((chapter, page), (2, 1), reason: 'last page tap switches chapter');
      // Live direction change LTR.
      modeKey = 'galleryLeftToRight';
      QuickNavController.instance.notifyReaderModeChanged();
      await tester.pump();
      expect(iconOf('up').icon, Icons.keyboard_arrow_left);
      expect(iconOf('down').icon, Icons.keyboard_arrow_right);
      // Long-press drag moves the floating pair.
      final before = c.state.floatingPair!;
      final drag = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('floating-gesture-up'))),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await drag.moveBy(const Offset(-200, -120));
      await tester.pump();
      await drag.up();
      await tester.pump();
      expect(c.state.isFloating, isTrue);
      expect(
        c.state.floatingPair!.dx,
        lessThan(before.dx - 0.1),
        reason: 'long-press drag must move floating pair in reader',
      );
      expect(c.state.floatingPair!.dy, lessThan(before.dy - 0.05));
      c.state = GestureButtonsState();
      QuickNavController.instance.resetForTest();
    },
  );

  testWidgets(
    'after exiting reader: tap scrolls, long-press drag still moves pair',
    (tester) async {
      appdata.settings['quickNavEnabled'] = true;
      QuickNavController.instance.resetForTest();
      final c = GestureButtonsController.instance;
      c.ensureLoaded();
      c.state = GestureButtonsState(floatingPair: const Offset(0.85, 0.5));
      final scroll = ScrollController();
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          builder: (context, child) =>
              Stack(children: [child!, const FloatingGestureLayer()]),
          home: Scaffold(
            body: ListView.builder(
              controller: scroll,
              itemCount: 100,
              // Comic-card-like long-press menu underneath the pair.
              itemBuilder: (_, i) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onLongPress: () {},
                child: SizedBox(height: 80, child: Text('item $i')),
              ),
            ),
          ),
        ),
      );
      QuickNavController.instance.register(QuickNavPane.single, Object(), (
        dir,
      ) {
        scroll.jumpTo(
          scroll.offset + (dir == QuickNavScrollDirection.down ? 300 : -300),
        );
      });
      // Enter a reader-like fullscreen route and bind, then exit it.
      final token = Object();
      navKey.currentState!.push(
        MaterialPageRoute(
          builder: (ctx) {
            QuickNavController.instance.registerReader(
              token,
              QuickNavPane.single,
              ctx,
              toNextPage: () {},
              toPrevPage: () {},
              exit: () {},
              fullContent: true,
              modeKeyOf: () => 'galleryRightToLeft',
            );
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(
        QuickNavController.instance.activeReaderModeKey,
        'galleryRightToLeft',
      );
      navKey.currentState!.pop();
      await tester.pumpAndSettle();
      QuickNavController.instance.unregisterReader(token);
      await tester.pump();
      expect(
        QuickNavController.instance.activeReaderTarget,
        isNull,
        reason: 'reader binding must not go stale after exit',
      );
      // Tap still scrolls the list (user: click scroll works).
      await tester.tap(find.byKey(const ValueKey('floating-gesture-down')));
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(0), reason: 'tap after exit scrolls');
      // Long-press drag must still move the pair after exit.
      final before = c.state.floatingPair!;
      // Start in the gap between discs: whole pair bounds must be hit-opaque.
      final drag = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('floating-gesture-pair'))),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await drag.moveBy(const Offset(-240, -140));
      await tester.pump();
      await drag.up();
      await tester.pump();
      expect(c.state.isFloating, isTrue);
      expect(
        c.state.floatingPair!.dx,
        lessThan(before.dx - 0.1),
        reason: 'long-press drag after reader exit must move pair',
      );
      expect(c.state.floatingPair!.dy, lessThan(before.dy - 0.05));
      expect(c.pairDragging, isFalse, reason: 'drag state must clear');
      c.state = GestureButtonsState();
      QuickNavController.instance.resetForTest();
    },
  );

  test('v3 pair/trio combo orientation dissolve overlap combine', () {
    final c = GestureButtonsController.instance;
    c.state = GestureButtonsState(floatingPair: const Offset(0.8, 0.5));
    // auto orientation: horizontal LTR/RTL reading, vertical otherwise
    expect(c.state.pairHorizontal('galleryLeftToRight'), isTrue);
    expect(c.state.pairHorizontal('galleryRightToLeft'), isTrue);
    expect(c.state.pairHorizontal('continuousTopToBottom'), isFalse);
    expect(c.state.pairHorizontal(null), isFalse);
    c.setOrientation(GestureOrientation.horizontal);
    expect(c.state.pairHorizontal(null), isTrue);
    c.swapPairOrder();
    expect(c.state.order, ['down', 'up']);
    // dissolve -> singles; overlap drop re-combines
    c.dissolvePair(const Offset(0.8, 0.5));
    expect(c.state.pairCombined, isFalse);
    expect(c.state.floatingSingles.length, 2);
    final other = c.state.floatingSingles['up']!;
    expect(c.setSinglePos('down', other, 0.05), isTrue);
    expect(c.state.pairCombined, isTrue);
    // trio modes + dissolve + overlap combine + dock restore
    expect(trioIdsForMode('panelOnly'), ['panel']);
    expect(trioIdsForMode('tabPair'), ['prevTab', 'nextTab']);
    expect(trioIdsForMode('prevOnly'), ['prevTab']);
    c.setTrioFloating(const Offset(0.7, 0.3));
    expect(c.state.trioIsFloating, isTrue);
    c.dissolveTrio(const Offset(0.7, 0.3));
    expect(c.state.trioSingles.length, 3);
    expect(
      c.setTrioSinglePos('nextTab', c.state.trioSingles['panel']!, 0.05),
      isTrue,
    );
    expect(c.state.trioCombined, isTrue);
    c.dockTrio();
    expect(c.state.trioIsFloating, isFalse);
    // v3 round trip
    final round = GestureButtonsState.parse(c.state.encode());
    expect(round.orientation, GestureOrientation.horizontal);
    expect(round.order, ['down', 'up']);
    c.state = GestureButtonsState();
  });

  test('wide screen physical-pixel overlap auto-merges singles', () {
    final c = GestureButtonsController.instance;
    c.state = GestureButtonsState(floatingPair: const Offset(0.8, 0.5));
    c.dissolvePair(const Offset(0.8, 0.5));
    final other = c.state.floatingSingles['up']!;
    // 40px below the other single on a 1920x1080 screen: normalized
    // dy=0.037 exceeded the old normalized threshold, never merged.
    final drop = Offset(other.dx, other.dy + 40 / 1080);
    expect(
      c.setSinglePos('down', drop, 50, screenSize: const Size(1920, 1080)),
      isTrue,
    );
    expect(c.state.pairCombined, isTrue);
    c.state = GestureButtonsState();
  });

  testWidgets('stationary long-press opens pair menu, dissolve splits', (
    tester,
  ) async {
    final c = GestureButtonsController.instance;
    c.state = GestureButtonsState(floatingPair: const Offset(0.85, 0.4));
    await tester.pumpWidget(
      const MaterialApp(
        home: Stack(children: [SizedBox.expand(), FloatingGestureLayer()]),
      ),
    );
    await tester.pump();
    final g = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('floating-gesture-pair'))),
    );
    await tester.pump(const Duration(milliseconds: 900)); // stationary >800ms
    await g.up();
    await tester.pumpAndSettle();
    expect(find.text('Split gesture pair'), findsOneWidget);
    await tester.tap(find.text('Split gesture pair'));
    await tester.pumpAndSettle();
    expect(c.state.pairCombined, isFalse);
    expect(
      find.byKey(const ValueKey('floating-gesture-single-up')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('floating-gesture-single-down')),
      findsOneWidget,
    );
    c.state = GestureButtonsState();
  });

  testWidgets(
    'trio floats with prev/next tab, hidden in reader, settings sheet',
    (tester) async {
      final c = GestureButtonsController.instance;
      c.state = GestureButtonsState(trioFloating: const Offset(0.85, 0.3));
      await tester.pumpWidget(
        const MaterialApp(
          home: Stack(children: [SizedBox.expand(), FloatingGestureLayer()]),
        ),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('floating-gesture-trio')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('floating-gesture-panel')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('floating-gesture-prevTab')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('floating-gesture-nextTab')),
        findsOneWidget,
      );
      // settings sheet adjusts combination
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showGestureButtonsSettings(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Gesture button settings'), findsOneWidget);
      expect(find.text('Combine gesture pair'), findsOneWidget);
      c.state = GestureButtonsState();
    },
  );

  testWidgets('transparent/icon-tint styles: no disc, full hit area retained', (
    tester,
  ) async {
    final c = GestureButtonsController.instance;
    c.ensureLoaded();
    for (final style in [
      GestureButtonStyle.transparent,
      GestureButtonStyle.iconTint,
      GestureButtonStyle.backgroundTint,
    ]) {
      c.state = GestureButtonsState(
        floatingPair: const Offset(0.5, 0.5),
        style: style,
        customColor: 0xFFE91E63,
        customOpacity: 1,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        const MaterialApp(
          home: Stack(children: [SizedBox.expand(), FloatingGestureLayer()]),
        ),
      );
      await tester.pump();
      expect(
        find.byType(BackdropFilter),
        findsNothing,
        reason: '$style must not blur/invert',
      );
      if (style != GestureButtonStyle.backgroundTint) {
        // Single arrow only: no disc container/outline/contour at all.
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('floating-gesture-up')),
            matching: find.byType(Container),
          ),
          findsNothing,
        );
      }
      final up = find.byKey(const ValueKey('floating-gesture-up'));
      expect(
        tester.getSize(up),
        const Size(56, 56),
        reason: '$style hit area = diameter',
      );
      // Tap near disc edge (outside the arrow glyph): still hits the button.
      await tester.tapAt(tester.getTopLeft(up) + const Offset(3, 28));
      await tester.pump();
      expect(tester.takeException(), isNull);
      final icon = tester.widget<Icon>(
        find.descendant(of: up, matching: find.byType(Icon)),
      );
      if (style == GestureButtonStyle.iconTint) {
        expect(icon.color!.toARGB32(), 0xFFE91E63);
      }
    }
    c.state = GestureButtonsState();
  });

  testWidgets('panel switch long-press drags trio out (no tooltip)', (
    tester,
  ) async {
    final c = GestureButtonsController.instance;
    c.state = GestureButtonsState();
    QuickNavController.instance.setDualPaneActive(true);
    addTearDown(() => QuickNavController.instance.setDualPaneActive(false));
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: 72,
              child: QuickNavButtonGroup(showTitle: false),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final sw = find.byKey(const ValueKey('quick-nav-switch-pane'));
    expect(sw, findsOneWidget);
    expect(
      find.ancestor(of: sw, matching: find.byType(Tooltip)),
      findsNothing,
      reason: 'tooltip long-press must not block trio drag',
    );
    final g = await tester.startGesture(tester.getCenter(sw));
    await tester.pump(const Duration(milliseconds: 600));
    await g.moveBy(const Offset(220, 0));
    await tester.pump();
    await g.up();
    await tester.pump();
    expect(c.state.trioIsFloating, isTrue, reason: 'trio drags out of nav');
    c.state = GestureButtonsState();
  });

  testWidgets('stationary long-press with jitter opens menu on release', (
    tester,
  ) async {
    final c = GestureButtonsController.instance;
    c.state = GestureButtonsState(floatingPair: const Offset(0.85, 0.4));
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
    await g.moveBy(const Offset(10, 8)); // touch jitter, not a drag
    await tester.pump(const Duration(milliseconds: 600));
    await g.up();
    await tester.pumpAndSettle();
    expect(find.text('Split gesture pair'), findsOneWidget);
    expect(
      c.state.floatingPair,
      const Offset(0.85, 0.4),
      reason: 'menu long-press must not move/drop the pair',
    );
    c.state = GestureButtonsState();
  });

  testWidgets('reader settings expose gesture size/style/orientation/combo', (
    tester,
  ) async {
    appdata.settings['readerMode'] = 'galleryLeftToRight';
    final c = GestureButtonsController.instance;
    c.state = GestureButtonsState(style: GestureButtonStyle.iconTint);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ReaderSettings())),
    );
    await tester.pump();
    Future<void> reveal(String key, double dy) async {
      for (
        var i = 0;
        i < 30 && find.byKey(ValueKey(key)).evaluate().isEmpty;
        i++
      ) {
        await tester.drag(find.byType(CustomScrollView).first, Offset(0, dy));
        await tester.pump();
      }
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
    }

    for (final key in [
      'reader-gesture-settings-header',
      'reader-gesture-size',
      'reader-gesture-style',
      'reader-gesture-orientation',
      'reader-gesture-combine',
    ]) {
      await reveal(key, -300);
    }
    await reveal('reader-gesture-style', 300);
    expect(find.text('Transparent'), findsWidgets);
    expect(find.text('Icon tint'), findsOneWidget);
    expect(find.text('Background tint'), findsOneWidget);
    c.state = GestureButtonsState();
  });

  testWidgets(
    'reading button drags out, overlap-combines with pair, docks back',
    (tester) async {
      final c = GestureButtonsController.instance;
      c.state = GestureButtonsState(floatingPair: const Offset(0.7, 0.4));
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: 72,
                child: QuickNavButtonGroup(showTitle: false),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final read = find.byKey(const ValueKey('quick-nav-read'));
      expect(read, findsOneWidget);
      expect(
        find.ancestor(of: read, matching: find.byType(Tooltip)),
        findsNothing,
      );
      final g = await tester.startGesture(tester.getCenter(read));
      await tester.pump(const Duration(milliseconds: 600));
      await g.moveBy(const Offset(220, 0));
      await tester.pump();
      await g.up();
      await tester.pump();
      expect(c.state.readFloating, isNotNull, reason: 'reading button floats');
      // Overlap with pair free-combines and moves with it.
      expect(c.setReadFloating(const Offset(0.7, 0.41), 0.08), isTrue);
      expect(c.state.readAttachedTo, 'pair');
      final attachedY = c.state.readFloating!.dy;
      c.setFloatingPair(const Offset(0.7, 0.6));
      expect(c.state.readFloating!.dy, closeTo(attachedY + 0.2, 1e-9));
      // Persist round trip + dock back.
      final round = GestureButtonsState.parse(c.state.encode());
      expect(round.readAttachedTo, 'pair');
      expect(round.readFloating, c.state.readFloating);
      c.dockRead();
      expect(c.state.readFloating, isNull);
      c.state = GestureButtonsState();
    },
  );

  Future<void> stationaryMenu(WidgetTester tester, Finder f) async {
    final g = await tester.startGesture(tester.getCenter(f));
    await tester.pump(const Duration(milliseconds: 900));
    await g.up();
    await tester.pumpAndSettle();
  }

  testWidgets('regression: pair menu swap + auto orientation trigger', (
    tester,
  ) async {
    final c = GestureButtonsController.instance;
    c.state = GestureButtonsState(
      floatingPair: const Offset(0.85, 0.4),
      orientation: GestureOrientation.vertical,
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Stack(children: [SizedBox.expand(), FloatingGestureLayer()]),
      ),
    );
    await tester.pump();
    await stationaryMenu(
      tester,
      find.byKey(const ValueKey('floating-gesture-pair')),
    );
    await tester.tap(find.text('Swap button positions'));
    await tester.pumpAndSettle();
    expect(c.state.order, ['down', 'up']);
    await stationaryMenu(
      tester,
      find.byKey(const ValueKey('floating-gesture-pair')),
    );
    await tester.tap(find.text('Auto orientation'));
    await tester.pumpAndSettle();
    expect(c.state.orientation, GestureOrientation.auto);
    expect(c.state.pairHorizontal('galleryLeftToRight'), isTrue);
    expect(c.state.pairHorizontal('continuousTopToBottom'), isFalse);
    c.state = GestureButtonsState();
  });

  testWidgets('regression: trio menu simplify, split, dock trigger', (
    tester,
  ) async {
    final c = GestureButtonsController.instance;
    c.ensureLoaded();
    c.state = GestureButtonsState(trioFloating: const Offset(0.85, 0.3));
    await tester.pumpWidget(
      const MaterialApp(
        home: Stack(children: [SizedBox.expand(), FloatingGestureLayer()]),
      ),
    );
    await tester.pump();
    await stationaryMenu(
      tester,
      find.byKey(const ValueKey('floating-gesture-trio')),
    );
    await tester.tap(find.text('Panel button only'));
    await tester.pumpAndSettle();
    expect(c.state.trioMode, 'panelOnly');
    expect(
      find.byKey(const ValueKey('floating-gesture-prevTab')),
      findsNothing,
    );
    await stationaryMenu(
      tester,
      find.byKey(const ValueKey('floating-gesture-trio')),
    );
    await tester.tap(find.text('Split button group'));
    await tester.pumpAndSettle();
    expect(c.state.trioCombined, isFalse);
    // Re-combine via controller overlap then dock via menu.
    c.setTrioFloating(const Offset(0.85, 0.3));
    await tester.pump();
    await stationaryMenu(
      tester,
      find.byKey(const ValueKey('floating-gesture-trio')),
    );
    await tester.tap(find.text('Dock back to navigation bar'));
    await tester.pumpAndSettle();
    expect(c.state.trioIsFloating, isFalse);
    c.state = GestureButtonsState();
  });

  testWidgets('regression: read menu dock + settings sheet style triggers', (
    tester,
  ) async {
    final c = GestureButtonsController.instance;
    c.ensureLoaded();
    c.state = GestureButtonsState(readFloating: const Offset(0.85, 0.3));
    await tester.pumpWidget(
      const MaterialApp(
        home: Stack(children: [SizedBox.expand(), FloatingGestureLayer()]),
      ),
    );
    await tester.pump();
    final read = find.byKey(const ValueKey('floating-gesture-read')).first;
    expect(read, findsOneWidget);
    await stationaryMenu(tester, read);
    await tester.tap(find.text('Dock back to navigation bar'));
    await tester.pumpAndSettle();
    expect(c.state.readFloating, isNull);
    // Settings sheet (sidebar settings long-press target): style/size trigger.
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showGestureButtonsSettings(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Transparent'), findsWidgets);
    await tester.tap(find.text('Transparent').first);
    await tester.pumpAndSettle();
    expect(c.state.style, GestureButtonStyle.transparent);
    c.state = GestureButtonsState();
  });

  // Real app mounts FloatingGestureLayer in MaterialApp.builder, i.e.
  // OUTSIDE (sibling of) the Navigator. Menus must work from there,
  // including over a pushed reader route.
  testWidgets(
    'builder-mounted floating menus: pair/trio/read + reader + right-click',
    (tester) async {
      final c = GestureButtonsController.instance;
      c.ensureLoaded();
      final navKey = GlobalKey<NavigatorState>();
      Future<void> pumpBuilder() => tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          builder: (context, child) =>
              Stack(children: [child!, const FloatingGestureLayer()]),
          home: const Scaffold(body: SizedBox.expand()),
        ),
      );
      // Trio menu outside nav.
      c.state = GestureButtonsState(trioFloating: const Offset(0.85, 0.3));
      await pumpBuilder();
      await tester.pump();
      await stationaryMenu(
        tester,
        find.byKey(const ValueKey('floating-gesture-trio')),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Panel button only'), findsOneWidget);
      await tester.tap(find.text('Panel button only'));
      await tester.pumpAndSettle();
      expect(c.state.trioMode, 'panelOnly');
      // Read menu outside nav.
      c.state = GestureButtonsState(readFloating: const Offset(0.85, 0.3));
      c.setSize(c.state.size); // notify layer to rebuild
      await tester.pump();
      await stationaryMenu(
        tester,
        find.byKey(const ValueKey('floating-gesture-read')).first,
      );
      expect(find.text('Dock back to navigation bar'), findsOneWidget);
      await tester.tap(find.text('Dock back to navigation bar'));
      await tester.pumpAndSettle();
      expect(c.state.readFloating, isNull);
      // Pair menu over pushed reader route + right-click.
      c.state = GestureButtonsState(floatingPair: const Offset(0.85, 0.4));
      c.setSize(c.state.size);
      await tester.pump();
      final token = Object();
      navKey.currentState!.push(
        MaterialPageRoute(
          builder: (ctx) {
            QuickNavController.instance.registerReader(
              token,
              QuickNavPane.single,
              ctx,
              toNextPage: () {},
              toPrevPage: () {},
              exit: () {},
              fullContent: true,
              modeKeyOf: () => 'galleryLeftToRight',
            );
            return const Scaffold(body: SizedBox.expand());
          },
        ),
      );
      await tester.pumpAndSettle();
      await stationaryMenu(
        tester,
        find.byKey(const ValueKey('floating-gesture-pair')),
      );
      expect(tester.takeException(), isNull);
      expect(
        find.text('Split gesture pair'),
        findsOneWidget,
        reason: 'stationary long-press in reader must open pair menu',
      );
      await tester.tap(find.text('Swap button positions'));
      await tester.pumpAndSettle();
      expect(c.state.order, ['down', 'up']);
      // Right-click opens immediately.
      final g = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('floating-gesture-pair'))),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Split gesture pair'),
        findsOneWidget,
        reason: 'right-click in reader must open pair menu',
      );
      await g.up();
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(20, 20)); // dismiss barrier
      await tester.pumpAndSettle();
      expect(find.text('Split gesture pair'), findsNothing);
      // Settings from floating menu (also outside Navigator).
      await stationaryMenu(
        tester,
        find.byKey(const ValueKey('floating-gesture-pair')),
      );
      await tester.tap(find.text('Gesture button settings'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Floating gesture button size'), findsOneWidget);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(find.text('Floating gesture button size'), findsNothing);
      // Move after long-press drags, no menu.
      final before = c.state.floatingPair!;
      final drag = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('floating-gesture-pair'))),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await drag.moveBy(const Offset(-200, -100));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.text('Split gesture pair'), findsNothing);
      expect(c.state.floatingPair!.dx, lessThan(before.dx - 0.05));
      QuickNavController.instance.unregisterReader(token);
      QuickNavController.instance.resetForTest();
      c.state = GestureButtonsState();
    },
  );

  test('rectangle cappedSize keeps trio/pair on screen', () {
    final st = GestureButtonsState.parse({
      'shape': 'rectangle',
      'buttonWidth': 200,
      'buttonHeight': 600,
    });
    final trio = st.cappedSize(const Size(800, 1000), count: 3);
    expect(trio.height * 3 + 16, lessThanOrEqualTo(920));
    final pairH = st.cappedSize(
      const Size(800, 1000),
      count: 2,
      horizontal: true,
    );
    expect(pairH.width * 2 + 8, lessThanOrEqualTo(736));
    expect(pairH.height, lessThanOrEqualTo(920));
  });

  test('cappedSize never throws on tiny/zero pane size', () {
    // Regression: clamp(36, upper<36) threw "Invalid value: 36" when a
    // pane MediaQuery size was tiny during layout.
    final st = GestureButtonsState();
    for (final size in [Size.zero, const Size(30, 30), const Size(50, 39)]) {
      expect(() => st.cappedSize(size), returnsNormally);
      expect(
        () => st.cappedSize(size, count: 3, horizontal: true),
        returnsNormally,
      );
      expect(st.cappedSize(size).width, greaterThanOrEqualTo(0));
    }
  });

  test('autoMergeDock default on, off roundtrips, nav dock geometry', () {
    expect(GestureButtonsState().autoMergeDock, isTrue);
    expect(
      GestureButtonsState.parse({'autoMergeDock': false}).autoMergeDock,
      isFalse,
    );
    expect(
      GestureButtonsState.parse(
        GestureButtonsState(autoMergeDock: false).encode(),
      ).autoMergeDock,
      isFalse,
    );
    final c = GestureButtonsController.instance;
    // Right nav: right edge docks, left edge does not.
    c.registerNavDock(const Rect.fromLTWH(728, 0, 72, 600), NavDockSide.right);
    expect(c.isInNavDock(const Offset(760, 300)), isTrue);
    expect(c.isInNavDock(const Offset(40, 300)), isFalse);
    // Bottom nav.
    c.registerNavDock(const Rect.fromLTWH(0, 542, 800, 58), NavDockSide.bottom);
    expect(c.isInNavDock(const Offset(400, 570)), isTrue);
    expect(c.isInNavDock(const Offset(400, 300)), isFalse);
    c.clearNavDock(const Rect.fromLTWH(0, 542, 800, 58));
    expect(c.isInNavDock(const Offset(400, 570)), isFalse);
  });

  testWidgets(
    'pair long-press menu: visible cancel auto-merge + explicit dock when off',
    (tester) async {
      final c = GestureButtonsController.instance;
      c.ensureLoaded();
      c.state = GestureButtonsState(floatingPair: const Offset(0.85, 0.4));
      await tester.pumpWidget(
        const MaterialApp(
          home: Stack(children: [SizedBox.expand(), FloatingGestureLayer()]),
        ),
      );
      await tester.pump();
      await stationaryMenu(
        tester,
        find.byKey(const ValueKey('floating-gesture-pair')),
      );
      // Visible cancel item (not just a checkmark).
      expect(find.text('Disable auto-merge to navigation bar'), findsOneWidget);
      await tester.tap(find.text('Disable auto-merge to navigation bar'));
      await tester.pumpAndSettle();
      expect(c.state.autoMergeDock, isFalse);
      // Explicit dock still works with auto-merge off.
      await stationaryMenu(
        tester,
        find.byKey(const ValueKey('floating-gesture-pair')),
      );
      expect(find.text('Enable auto-merge to navigation bar'), findsOneWidget);
      await tester.tap(find.text('Dock back to navigation bar'));
      await tester.pumpAndSettle();
      expect(c.state.isFloating, isFalse);
      c.state = GestureButtonsState();
    },
  );

  testWidgets('right nav: drag floating pair to right bar docks, left floats', (
    tester,
  ) async {
    final c = GestureButtonsController.instance;
    c.ensureLoaded();
    c.registerNavDock(const Rect.fromLTWH(728, 0, 72, 600), NavDockSide.right);
    c.state = GestureButtonsState(floatingPair: const Offset(0.5, 0.5));
    await tester.pumpWidget(
      const MaterialApp(
        home: Stack(children: [SizedBox.expand(), FloatingGestureLayer()]),
      ),
    );
    await tester.pump();
    var g = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('floating-gesture-pair'))),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await g.moveTo(const Offset(760, 300));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(c.state.isFloating, isFalse, reason: 'dropped on right nav');
    // Float again, drop on left (no nav there) stays floating.
    c.state = GestureButtonsState(floatingPair: const Offset(0.5, 0.5));
    c.setSize(c.state.size);
    await tester.pump();
    g = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('floating-gesture-pair'))),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await g.moveTo(const Offset(40, 300));
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(c.state.isFloating, isTrue, reason: 'left is not the nav bar');
    c.clearNavDock(const Rect.fromLTWH(728, 0, 72, 600));
    c.state = GestureButtonsState();
  });

  testWidgets(
    'edge-grab rectangle pair docks via nav slot; rejected drag shows '
    'no placeholder; autoMerge off in-bar reorder still works',
    (tester) async {
      appdata.settings['quickNavEnabled'] = true;
      QuickNavController.instance.resetForTest();
      final c = GestureButtonsController.instance;
      c.ensureLoaded();
      Future<void> pumpNav() => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                Row(
                  children: [
                    SizedBox(
                      width: 72,
                      child: NaviPane(
                        paneItems: [
                          PaneItemEntry(
                            label: 'A',
                            icon: Icons.home,
                            activeIcon: Icons.home,
                          ),
                          PaneItemEntry(
                            label: 'B',
                            icon: Icons.search,
                            activeIcon: Icons.search,
                          ),
                          PaneItemEntry(
                            label: 'C',
                            icon: Icons.settings,
                            activeIcon: Icons.settings,
                          ),
                        ],
                        paneActions: const [],
                        pageBuilder: (_) => const SizedBox.expand(),
                        observer: NaviObserver(),
                        navigatorKey: GlobalKey<NavigatorState>(),
                      ),
                    ),
                    const Expanded(child: SizedBox.expand()),
                  ],
                ),
                const FloatingGestureLayer(),
              ],
            ),
          ),
        ),
      );

      // Edge grab: large rectangle pair grabbed at its bottom edge, pointer
      // dropped on a nav slot. The feedback centre ends up far above the
      // nav bar (outside its inflate tolerance), but the slot accepts the
      // drag, so onDragEnd must not revert it to floating by geometry.
      c.state = GestureButtonsState(
        floatingPair: const Offset(0.5, 0.5),
        shape: GestureButtonShape.rectangle,
        buttonWidth: 90,
        buttonHeight: 240,
        orientation: GestureOrientation.vertical,
      );
      await pumpNav();
      await tester.pump();
      final pair = find.byKey(const ValueKey('floating-gesture-pair'));
      expect(pair, findsOneWidget);
      expect(
        tester.getSize(pair),
        const Size(90, 488),
        reason: 'two 240px rectangle buttons + gap',
      );
      final grab = tester.getBottomLeft(pair) + const Offset(45, -4);
      var drag = await tester.startGesture(grab);
      await tester.pump(const Duration(milliseconds: 400));
      await drag.moveTo(
        tester.getCenter(find.byKey(const ValueKey('navi-side-0'))),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('gesture-pair-placeholder')),
        findsOneWidget,
        reason: 'accepted drag shows live placeholder',
      );
      await drag.up();
      await tester.pump();
      expect(
        c.state.isFloating,
        isFalse,
        reason:
            'nav slot accepted the edge-grab drop; centre outside '
            'nav inflate must not undo the dock',
      );
      expect(find.byKey(const ValueKey('docked-gesture-pair')), findsOneWidget);

      // Rejected drag: floating pair with autoMergeDock off hovering the
      // nav bar must not show the insertion placeholder, and must stay
      // floating on drop.
      c.state = GestureButtonsState(
        floatingPair: const Offset(0.5, 0.5),
        autoMergeDock: false,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpNav();
      await tester.pump();
      drag = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('floating-gesture-pair'))),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await drag.moveTo(
        tester.getCenter(find.byKey(const ValueKey('navi-side-1'))),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('gesture-pair-placeholder')),
        findsNothing,
        reason: 'placeholder must not show for a rejected drag',
      );
      await drag.up();
      await tester.pump();
      expect(
        c.state.isFloating,
        isTrue,
        reason: 'autoMergeDock off: floating pair does not dock',
      );

      // autoMergeDock off must not break reordering a docked pair within
      // the bar, even edge-grabbed so the (rectangle) feedback centre
      // lands outside the nav inflate on drop.
      c.state = GestureButtonsState(
        navIndex: 1,
        autoMergeDock: false,
        shape: GestureButtonShape.rectangle,
        buttonWidth: 90,
        buttonHeight: 240,
        orientation: GestureOrientation.vertical,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpNav();
      await tester.pump();
      final docked = find.byKey(const ValueKey('docked-gesture-pair'));
      expect(docked, findsOneWidget);
      final target = tester.getCenter(
        find.byKey(const ValueKey('quick-nav-read')),
      );
      expect(
        target.dy,
        greaterThan(390),
        reason:
            'drop low in the bar so rectangle feedback centre '
            '(target + ~242px) is outside nav inflate',
      );
      drag = await tester.startGesture(
        tester.getTopLeft(docked) + const Offset(24, 2),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await drag.moveTo(target);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('gesture-pair-placeholder')),
        findsOneWidget,
        reason: 'in-bar reorder is accepted even with autoMergeDock off',
      );
      await drag.up();
      await tester.pump();
      expect(
        c.state.isFloating,
        isFalse,
        reason: 'accepted in-bar reorder must not float by geometry',
      );
      expect(
        c.state.navIndex,
        greaterThan(1),
        reason: 'pair reordered to a lower slot',
      );
      c.state = GestureButtonsState();
      QuickNavController.instance.resetForTest();
    },
  );

  testWidgets('bottom bar single entry: tap pages, long-press menu only', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(500, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    appdata.settings['quickNavEnabled'] = true;
    appdata.settings['quickNavReaderPagingEnabled'] = true;
    QuickNavController.instance.resetForTest();
    QuickNavController.instance.setDualPaneActive(true);
    final c = GestureButtonsController.instance;
    c.ensureLoaded();
    c.state = GestureButtonsState();
    var pages = 0;
    late BuildContext readerCtx;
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
          pageBuilder: (_) => Builder(
            builder: (ctx) {
              readerCtx = ctx;
              return const SizedBox.expand();
            },
          ),
          observer: NaviObserver(),
          navigatorKey: GlobalKey<NavigatorState>(),
        ),
      ),
    );
    await tester.pump();
    QuickNavController.instance.registerReader(
      Object(),
      QuickNavPane.single,
      readerCtx,
      toNextPage: () => pages++,
      toPrevPage: () => pages--,
      exit: () {},
      modeKeyOf: () => null,
    );
    await tester.pump();
    // G-2: exactly one compact entry; no read/panel/pair buttons.
    final entry = find.byKey(const ValueKey('bottom-gesture-entry'));
    expect(entry, findsOneWidget);
    expect(find.byKey(const ValueKey('bottom-gesture-down')), findsNothing);
    expect(find.byKey(const ValueKey('bottom-gesture-read')), findsNothing);
    expect(find.byKey(const ValueKey('bottom-gesture-panel')), findsNothing);

    await tester.tap(entry);
    await tester.pump();
    expect(pages, 1, reason: 'short tap scrolls/pages down');

    final g = await tester.startGesture(tester.getCenter(entry));
    await tester.pump(const Duration(milliseconds: 900));
    await g.up();
    await tester.pumpAndSettle();
    expect(find.text('Split gesture pair'), findsOneWidget);
    expect(pages, 1, reason: 'long-press menu must not also tap');
    await tester.tapAt(const Offset(250, 100));
    await tester.pumpAndSettle();
    c.state = GestureButtonsState();
    QuickNavController.instance.resetForTest();
  });
}
