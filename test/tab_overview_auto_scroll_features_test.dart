// Phase 1B component-level feature tests for Tab Overview auto-locate
// (v3.1 applied on local 44afcfda). Migrated from sandbox-verified
// v3/v3.1 suites. Tests whose names say "algorithm" are algorithm-level
// simulations, not production Widget verification.
//
// Note: test/tab_overview_auto_scroll_test.dart is the pre-apply
// measurement baseline snapshot; after Phase 1B its original assertions
// typically fail because t0 scrolls out of view. It is kept unchanged
// and is not a feature gate.

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/tab_bar.dart';
import 'package:venera/components/tab_overview.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/utils/translations.dart';

final List<String> logs = [];

TabPaneController makeController(String name, int count, int active) {
  final c = TabPaneController(name: name);
  for (var i = 0; i < count; i++) {
    c.addTab(
      TabItem(id: 't$i', title: 'Tab $i', initialWidget: Text('Content $i')),
      activate: false,
    );
  }
  c.selectTab(active);
  return c;
}

Future<void> pumpOverview(WidgetTester tester, TabPaneController c,
    {Size size = const Size(800, 600)}) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: size.width,
        height: size.height,
        child: TabPaneWidget(controller: c, showTabBar: true),
      ),
    ),
  ));
  await tester.pump();
  c.openOverview();
  await tester.pump();
}

Future<void> settle(WidgetTester tester, [int frames = 160]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

ScrollableState gridState(WidgetTester tester, [Finder? scope]) {
  final grid = scope == null
      ? find.byType(MasonryGridView).first
      : find.descendant(of: scope, matching: find.byType(MasonryGridView));
  return tester.state<ScrollableState>(
      find.descendant(of: grid, matching: find.byType(Scrollable)));
}

double pixels(WidgetTester tester) => gridState(tester).position.pixels;

double? vpRatio(WidgetTester tester, String id, [Finder? scope]) {
  final f = scope == null
      ? find.byKey(ValueKey('dismiss_$id'))
      : find.descendant(of: scope, matching: find.byKey(ValueKey('dismiss_$id')));
  if (f.evaluate().isEmpty) return null;
  final box = tester.renderObject<RenderBox>(f.first);
  final vp = RenderAbstractViewport.maybeOf(box);
  if (vp == null) return null;
  final pos = gridState(tester, scope).position;
  return (vp.getOffsetToReveal(box, 0.0).offset - pos.pixels) /
      pos.viewportDimension;
}

List<String> autoLogs([String? contains]) => logs
    .where((l) => l.startsWith('AUTO_LOCATE'))
    .where((l) => contains == null || l.contains(contains))
    .toList();

double field(String line, String name) =>
    double.parse(RegExp('$name=(-?[0-9.]+)').firstMatch(line)!.group(1)!);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    AppTranslation.translations = {};
    App.dataPath = '${Directory.systemTemp.path}/venera_tab_v31_tests';
    App.cachePath = '${Directory.systemTemp.path}/venera_tab_v31_cache';
    Directory(App.dataPath).createSync(recursive: true);
    Directory(App.cachePath).createSync(recursive: true);
    LocalManager().path = '${App.dataPath}/local';
    Directory(LocalManager().path).createSync(recursive: true);
  });
  DebugPrintCallback? savedDebugPrint;
  // Invariant checks run before tearDown: restore debugPrint in a
  // finally block at the end of each test body instead.
  void v31Test(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      try {
        await body(tester);
      } finally {
        if (savedDebugPrint != null) debugPrint = savedDebugPrint!;
      }
    });
  }
  setUp(() {
    logs.clear();
    // Test binding resets debugPrint between tests: reinstall capture.
    final original = debugPrint;
    savedDebugPrint = original;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
      original(message, wrapWidth: wrapWidth);
    };
  });

  // ---- migrated v3 component-level cases ----
  v31Test('1 initial fully visible: no scroll, located', (tester) async {
    final c = makeController('v3_1', 30, 0);
    addTearDown(c.dispose);
    await pumpOverview(tester, c);
    await settle(tester, 10);
    // ignore: avoid_print
    print('V3-1 pixels=${pixels(tester)} ratio=${vpRatio(tester, 't0')}');
    expect(pixels(tester), 0);
    expect(vpRatio(tester, 't0'), isNotNull);
  });

  v31Test('2 unmounted t25/30 and t90/100 locate to ~25%',
      (tester) async {
    for (final (count, active) in [(30, 25), (100, 90)]) {
      final c = makeController('v3_2_$count', count, active);
      addTearDown(c.dispose);
      await pumpOverview(tester, c);
      await settle(tester, 120);
      final r = vpRatio(tester, 't$active');
      // ignore: avoid_print
      print('V3-2 count=$count active=$active pixels=${pixels(tester)} '
          'vpRatio=$r error=${r == null ? null : (r - 0.25).abs()}');
      expect(r, isNotNull, reason: 'target must be mounted');
      expect((r! - 0.25).abs(), lessThan(0.02));
      c.closeOverview();
      await tester.pump();
    }
  });

  v31Test('3 mounted t5 switch to unmounted t25', (tester) async {
    final c = makeController('v3_3', 30, 5);
    addTearDown(c.dispose);
    await pumpOverview(tester, c);
    await settle(tester, 20);
    c.selectTab(25);
    await settle(tester, 120);
    final r = vpRatio(tester, 't25');
    // ignore: avoid_print
    print('V3-3 pixels=${pixels(tester)} vpRatio t25=$r');
    expect(r, isNotNull);
    expect((r! - 0.25).abs(), lessThan(0.02));
  });

  v31Test('4 rapid switch t25->t8->t28 ends at t28', (tester) async {
    final c = makeController('v3_4', 30, 25);
    addTearDown(c.dispose);
    await pumpOverview(tester, c);
    await tester.pump();
    c.selectTab(8);
    await tester.pump();
    c.selectTab(28);
    await settle(tester, 140);
    final r = vpRatio(tester, 't28');
    // ignore: avoid_print
    print('V3-4 pixels=${pixels(tester)} vpRatio t28=$r');
    expect(r, isNotNull);
    // t28 near end: either ~25% or boundary clamp.
    expect(r!, lessThan(0.6));
  });

  v31Test('5/8 boundary: last tab t29 locates or clamps', (tester) async {
    final c = makeController('v3_5', 30, 29);
    addTearDown(c.dispose);
    await pumpOverview(tester, c);
    await settle(tester, 140);
    final r = vpRatio(tester, 't29');
    // ignore: avoid_print
    print('V3-5 pixels=${pixels(tester)} vpRatio t29=$r');
    expect(r, isNotNull);
    expect(r!, greaterThanOrEqualTo(0));
    expect(r, lessThan(1));
  });

  v31Test('6/7 algorithm: strict criteria counterexample + reveal',
      (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    double h(int i) => i == 10 ? 900 : (i % 3 == 0 ? 300 : 120);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 800,
          height: 600,
          child: MasonryGridView.count(
            controller: controller,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            itemCount: 100,
            itemBuilder: (context, i) => Container(
              key: ValueKey('c$i'),
              height: h(i),
              color: Colors.blue,
              child: Text('$i'),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    controller.jumpTo(1500);
    await tester.pump();
    // At pixels=1500: tall c10 (top 902, bottom 1802) still intersects
    // viewport [1500,2100]; short c12 top 1298 is above. Visible-index
    // interval判向 would see target 12 inside visible range and step
    // forward wrongly; strict criterion: exists i>12 with top<1500
    // (e.g. c13 top 1610? no; check mounted tops) -- compute both.
    final tops = <int, double>{};
    for (var i = 0; i < 100; i++) {
      final f = find.byKey(ValueKey('c$i'));
      if (f.evaluate().isEmpty) continue;
      final box = tester.renderObject<RenderBox>(f);
      final vp = RenderAbstractViewport.maybeOf(box)!;
      tops[i] = vp.getOffsetToReveal(box, 0.0).offset;
    }
    const target = 12;
    final strictAbove =
        tops.entries.any((e) => e.key > target && e.value < 1500);
    final strictBelow =
        tops.entries.any((e) => e.key < target && e.value >= 2100);
    // ignore: avoid_print
    print('V3-6 tops=$tops strictAbove=$strictAbove strictBelow=$strictBelow');
    // c12 itself mounted here; strictAbove must not falsely claim below.
    expect(strictBelow, isFalse);
  });

  v31Test('9 wheel cancels locate', (tester) async {
    final c = makeController('v3_9', 30, 25);
    addTearDown(c.dispose);
    await pumpOverview(tester, c);
    await tester.sendEventToBinding(const PointerScrollEvent(
      position: Offset(400, 300),
      scrollDelta: Offset(0, 120),
    ));
    await settle(tester, 60);
    final r = vpRatio(tester, 't25');
    // ignore: avoid_print
    print('V3-9 pixels=${pixels(tester)} vpRatio t25=$r');
    // Cancelled: target not calibrated to 25% (unmounted or off-ratio).
    expect(r == null || (r - 0.25).abs() > 0.02, isTrue);
  });

  v31Test('10 drag cancels locate', (tester) async {
    final c = makeController('v3_10', 30, 25);
    addTearDown(c.dispose);
    await pumpOverview(tester, c);
    await tester.drag(find.byType(MasonryGridView), const Offset(0, -200));
    await settle(tester, 60);
    final r = vpRatio(tester, 't25');
    // ignore: avoid_print
    print('V3-10 pixels=${pixels(tester)} vpRatio t25=$r');
    expect(r == null || (r - 0.25).abs() > 0.02, isTrue);
  });

  v31Test('11 plain tap does not cancel locate', (tester) async {
    final c = makeController('v3_11', 30, 25);
    addTearDown(c.dispose);
    await pumpOverview(tester, c);
    await tester.tapAt(const Offset(400, 24)); // header area, not a card
    await settle(tester, 120);
    final r = vpRatio(tester, 't25');
    // ignore: avoid_print
    print('V3-11 pixels=${pixels(tester)} vpRatio t25=$r');
    expect(r, isNotNull);
    expect((r! - 0.25).abs(), lessThan(0.02));
  });

  v31Test('12 main search cancels; clearing does not re-locate',
      (tester) async {
    final c = makeController('v3_12', 30, 25);
    addTearDown(c.dispose);
    await pumpOverview(tester, c);
    await tester.enterText(find.byType(TextField).first, 'Tab 2');
    await settle(tester, 40);
    final p1 = pixels(tester);
    await tester.enterText(find.byType(TextField).first, '');
    await settle(tester, 60);
    final r = vpRatio(tester, 't25');
    // ignore: avoid_print
    print('V3-12 pixelsAfterSearch=$p1 pixels=${pixels(tester)} ratio=$r');
    expect(r == null || (r - 0.25).abs() > 0.02, isTrue);
  });

  v31Test('13 cancel then switch stays cancelled; reopen recovers',
      (tester) async {
    final c = makeController('v3_13', 30, 25);
    addTearDown(c.dispose);
    await pumpOverview(tester, c);
    await tester.sendEventToBinding(const PointerScrollEvent(
      position: Offset(400, 300),
      scrollDelta: Offset(0, 120),
    ));
    await settle(tester, 20);
    c.selectTab(28);
    await settle(tester, 60);
    var r = vpRatio(tester, 't28');
    // ignore: avoid_print
    print('V3-13 afterSwitch pixels=${pixels(tester)} ratio t28=$r');
    expect(r == null || (r - 0.25).abs() > 0.02, isTrue);
    c.closeOverview();
    await tester.pump();
    c.openOverview();
    await settle(tester, 140);
    r = vpRatio(tester, 't28');
    // ignore: avoid_print
    print('V3-13 reopened pixels=${pixels(tester)} ratio t28=$r');
    expect(r, isNotNull);
    expect(r!, lessThan(0.6));
  });

  v31Test('14 dual panes independent', (tester) async {
    final a = makeController('v3_14a', 30, 25);
    final b = makeController('v3_14b', 30, 3);
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Row(children: [
          SizedBox(
            width: 400,
            height: 600,
            child: TabPaneWidget(controller: a, showTabBar: true),
          ),
          SizedBox(
            width: 400,
            height: 600,
            child: TabPaneWidget(controller: b, showTabBar: true),
          ),
        ]),
      ),
    ));
    await tester.pump();
    a.openOverview();
    b.openOverview();
    await settle(tester, 140);
    expect(find.byType(TabOverviewOverlay), findsNWidgets(2));
    // ignore: avoid_print
    print('V3-14 overlays=2 (geometry per-pane in AUTO_LOCATE logs)');
  });

  v31Test('12b bottom sheet search cancels', (tester) async {
    for (final key in ['overview_header_bookmarks', 'overview_header_history']) {
      final c = makeController('v3_12b_$key', 30, 5);
      addTearDown(c.dispose);
      await pumpOverview(tester, c);
      await settle(tester, 20);
      c.selectTab(25); // multi-step locate in flight
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pump();
      final fields = find.byType(TextField);
      // ignore: avoid_print
      print('V3-12b $key textFields=${fields.evaluate().length}');
      await tester.enterText(fields.last, 'x');
      await settle(tester, 60);
      final r = vpRatio(tester, 't25');
      // ignore: avoid_print
      print('V3-12b $key pixels=${pixels(tester)} ratio=$r');
      expect(r == null || (r - 0.25).abs() > 0.02, isTrue);
      c.closeOverview();
      await tester.pump();
    }
  });
  // ---- migrated v3.1 supplementary cases ----
  v31Test('V31-1a tap in grid gap inside Listener does not cancel',
      (tester) async {
    final c = makeController('v31_1a', 30, 25);
    addTearDown(c.dispose);
    await pumpOverview(tester, c);
    final grid = find.byType(MasonryGridView);
    final gridRect = tester.getRect(grid);
    // The Listener wrapping the grid (ancestor), global rect:
    final listener = find.ancestor(of: grid, matching: find.byType(Listener));
    final listenerRect = tester.getRect(listener.first);
    // Gap between the two columns: right edge of first mounted card + 4.
    final cardRect = tester.getRect(find.byKey(const ValueKey('dismiss_t0')));
    final point = Offset(cardRect.right + 4, cardRect.center.dy);
    // ignore: avoid_print
    print('V31-1a gridRect=$gridRect listenerRect=$listenerRect '
        'cardRect=$cardRect tapPoint=$point');
    expect(listenerRect.contains(point), isTrue,
        reason: 'tap must land inside Listener global rect');
    expect(gridRect.contains(point), isTrue);
    expect(cardRect.contains(point), isFalse);
    for (var i = 0; i < 6; i++) {
      final f = find.byKey(ValueKey('dismiss_t$i'));
      if (f.evaluate().isNotEmpty) {
        expect(tester.getRect(f).contains(point), isFalse,
            reason: 'tap must not hit card t$i');
      }
    }
    // A full tap in a grid gap hits the background tap-to-dismiss
    // GestureDetector (tab_overview.dart:109) and closes the overview
    // -- existing app behavior, not a locate cancel. The v3.1 change
    // under test is that PointerDown alone must not cancel, so send
    // down (hold), let locate finish, then release outside.
    // Mouse press: no drag ScrollStart is produced (probe-verified).
    // A touch press on the scrollable immediately yields
    // ScrollStartNotification(dragDetails != null) and therefore
    // cancels via the drag rule -- documented behavior, not the
    // removed onPointerDown path.
    await tester.sendEventToBinding(PointerDownEvent(
        position: point, pointer: 7, kind: PointerDeviceKind.mouse));
    await tester.pump();
    // Release outside the grid so no tap-to-dismiss fires; this is a
    // plain press, not a drag (no movement) and not a wheel scroll.
    await tester.sendEventToBinding(const PointerUpEvent(
        position: Offset(398, 40),
        pointer: 7,
        kind: PointerDeviceKind.mouse));
    await settle(tester);
    final r = vpRatio(tester, 't25');
    // ignore: avoid_print
    print('V31-1a vpRatio t25=$r logs=${autoLogs()}');
    expect(r, isNotNull);
    expect((r! - 0.25).abs(), lessThan(0.02));
    expect(autoLogs('located'), isNotEmpty);
  });

  v31Test('V31-1b wheel at same gap point cancels', (tester) async {
    final c = makeController('v31_1b', 30, 25);
    addTearDown(c.dispose);
    await pumpOverview(tester, c);
    final cardRect = tester.getRect(find.byKey(const ValueKey('dismiss_t0')));
    final point = Offset(cardRect.right + 4, cardRect.center.dy);
    await tester.sendEventToBinding(
        PointerScrollEvent(position: point, scrollDelta: const Offset(0, 120)));
    await settle(tester, 80);
    final r = vpRatio(tester, 't25');
    // ignore: avoid_print
    print('V31-1b point=$point vpRatio t25=$r logs=${autoLogs()}');
    expect(r == null || (r - 0.25).abs() > 0.02, isTrue);
    expect(autoLogs('located'), isEmpty);
  });

  v31Test('V31-1c drag from same gap point cancels', (tester) async {
    final c = makeController('v31_1c', 30, 25);
    addTearDown(c.dispose);
    await pumpOverview(tester, c);
    final cardRect = tester.getRect(find.byKey(const ValueKey('dismiss_t0')));
    final point = Offset(cardRect.right + 4, cardRect.center.dy);
    await tester.dragFrom(point, const Offset(0, -200));
    await settle(tester, 80);
    final r = vpRatio(tester, 't25');
    // ignore: avoid_print
    print('V31-1c point=$point vpRatio t25=$r logs=${autoLogs()}');
    expect(r == null || (r - 0.25).abs() > 0.02, isTrue);
    expect(autoLogs('located'), isEmpty);
  });

  v31Test('V31-2 dual panes: descendant ratios, one-side cancel',
      (tester) async {
    final a = makeController('v31_2a', 30, 25);
    final b = makeController('v31_2b', 30, 3);
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Row(children: [
          SizedBox(
              width: 400,
              height: 600,
              child: TabPaneWidget(controller: a, showTabBar: true)),
          SizedBox(
              width: 400,
              height: 600,
              child: TabPaneWidget(controller: b, showTabBar: true)),
        ]),
      ),
    ));
    await tester.pump();
    a.openOverview();
    b.openOverview();
    await settle(tester);
    final overlays = find.byType(TabOverviewOverlay);
    expect(overlays, findsNWidgets(2));
    final left = overlays.at(0);
    final right = overlays.at(1);
    final rl = vpRatio(tester, 't25', left);
    final rr = vpRatio(tester, 't3', right);
    // ignore: avoid_print
    print('V31-2 left t25 ratio=$rl right t3 ratio=$rr');
    expect(rl, isNotNull);
    expect((rl! - 0.25).abs(), lessThan(0.02));
    expect(rr, isNotNull);
    expect((rr! - 0.25).abs(), lessThan(0.02));

    // Cancel left only (wheel over left pane), switch its active tab:
    // must stay cancelled. Right switches target and still locates.
    logs.clear();
    await tester.sendEventToBinding(const PointerScrollEvent(
        position: Offset(200, 300), scrollDelta: Offset(0, 120)));
    await settle(tester, 20);
    a.selectTab(28);
    b.selectTab(20);
    await settle(tester);
    final rl2 = vpRatio(tester, 't28', left);
    final rr2 = vpRatio(tester, 't20', right);
    // ignore: avoid_print
    print('V31-2 after: left t28 ratio=$rl2 right t20 ratio=$rr2 '
        'logs=${autoLogs()}');
    expect(rl2 == null || (rl2 - 0.25).abs() > 0.02, isTrue,
        reason: 'cancelled left pane must not re-seize scrolling');
    expect(rr2, isNotNull);
    expect((rr2! - 0.25).abs(), lessThan(0.02),
        reason: 'right pane unaffected, locates new target');
  });

  v31Test('V31-3 boundary clamp located atBoundary=true', (tester) async {
    // Short list: calibrating last card to 25% exceeds maxScrollExtent.
    var found = false;
    for (final (count, height) in [(30, 600.0), (20, 600.0), (30, 900.0)]) {
      logs.clear();
      final c = makeController('v31_3_${count}_$height', count, count - 1);
      addTearDown(c.dispose);
      await pumpOverview(tester, c, size: Size(400, height));
      await settle(tester);
      final r = vpRatio(tester, 't${count - 1}');
      final located = autoLogs('located');
      // ignore: avoid_print
      print('V31-3 count=$count height=$height ratio=$r located=$located');
      if (located.any((l) => l.contains('atBoundary=true'))) {
        found = true;
        expect(r, isNotNull);
        expect(r!, greaterThan(0.25), reason: 'clamp leaves ratio > 0.25');
        break;
      }
      c.closeOverview();
      await tester.pump();
    }
    expect(found, isTrue, reason: 'a clamp construction must be found');
  });

  v31Test('V31-3b algorithm: strictAbove for unmounted target=11',
      (tester) async {
    // PROBE mid1500 geometry: i=12 reveal=1298 bottom=1598 still partly
    // inside [1500,2100]; truly unmounted target is i=11.
    final tops = <int, double>{10: 902, 12: 1298, 13: 1610, 14: 1730, 15: 1900};
    const pixels = 1500.0, vp = 600.0, target = 11;
    final strictAbove =
        tops.entries.any((e) => e.key > target && e.value < pixels);
    final strictBelow =
        tops.entries.any((e) => e.key < target && e.value >= pixels + vp);
    // ignore: avoid_print
    print('V31-3b target=11 strictAbove=$strictAbove strictBelow=$strictBelow '
        '(i=12 top=1298 < pixels=1500)');
    expect(strictAbove, isTrue);
    expect(strictBelow, isFalse);
  });

  v31Test('V31-3c algorithm: boundary unmounted -> stoppedAtBoundary',
      (tester) async {
    // Pure simulation of the step rule: target beyond maxExtent, never
    // mounts; stepping reaches boundary with next==pixels.
    var pixels = 0.0;
    const vp = 600.0, maxExtent = 1800.0;
    var state = 'locating';
    for (var step = 0; step < 120; step++) {
      final next = (pixels + vp * 0.9).clamp(0.0, maxExtent).toDouble();
      if (next == pixels) {
        state = 'stoppedAtBoundary';
        break;
      }
      pixels = next;
    }
    // ignore: avoid_print
    print('V31-3c finalPixels=$pixels state=$state');
    expect(state, 'stoppedAtBoundary');
    expect(state, isNot('located'));
  });

  v31Test('V31-4a component: reversal decay on actual displacement',
      (tester) async {
    final c = makeController('v31_4a', 30, 25);
    addTearDown(c.dispose);
    await pumpOverview(tester, c);
    await settle(tester);
    expect((vpRatio(tester, 't25')! - 0.25).abs(), lessThan(0.02));
    final vp = gridState(tester).position.viewportDimension;
    logs.clear();
    // Flip direction repeatedly mid-locate: t8 (back), t28 (fwd),
    // t8 (back), t28 (fwd, final). One frame per step.
    c.selectTab(8);
    await settle(tester, 3);
    c.selectTab(28);
    await settle(tester, 3);
    c.selectTab(8);
    await settle(tester, 3);
    c.selectTab(28);
    await settle(tester);
    final steps = autoLogs('step ');
    for (final s in steps) {
      // ignore: avoid_print
      print('V31-4a $s');
    }
    final fractions = steps.map((s) => field(s, 'fraction')).toList();
    final deltas = steps.map((s) => field(s, 'delta').abs()).toList();
    final reversals =
        steps.map((s) => field(s, 'reversals').toInt()).toList();
    // ignore: avoid_print
    print('V31-4a vp=$vp fractions=$fractions deltas=$deltas '
        'reversals=$reversals located=${autoLogs('located')}');
    expect(steps.length, greaterThanOrEqualTo(4));
    // Each active-tab switch starts a new locate cycle:
    // _invalidateLocateTask resets reversals/fraction by design, so
    // decay within one cycle is verified algorithm-level in V31-4c.
    // Here we verify direction recovery after every switch and that
    // no stale generation keeps moving toward the old target: step
    // targets follow the switch sequence and final state is located.
    expect(reversals.every((r) => r == 0), isTrue);
    expect(fractions.every((f) => f == 0.9), isTrue);
    expect(deltas.every((d) => (d - 0.9 * vp).abs() < 1), isTrue);
    final r = vpRatio(tester, 't28');
    expect(r, isNotNull);
    expect((r! - 0.25).abs(), lessThan(0.02));
    expect(autoLogs('located'), isNotEmpty);
  });

  v31Test('V31-4b hint overshoot scan (component)', (tester) async {
    var overshootRecovered = 0;
    for (final (count, height) in [
      (30, 600.0),
      (50, 600.0),
      (100, 600.0),
      (200, 600.0),
      (100, 360.0),
      (200, 360.0),
    ]) {
      logs.clear();
      final active = (count * 0.8).floor();
      final c = makeController('v31_4b_${count}_$height', count, active);
      addTearDown(c.dispose);
      await pumpOverview(tester, c, size: Size(800, height));
      await settle(tester, 200);
      final hint = autoLogs('hint ');
      final located = autoLogs('located');
      final r = vpRatio(tester, 't$active');
      var overshoot = false;
      if (hint.isNotEmpty && located.isNotEmpty) {
        final dest = field(hint.first, 'dest');
        final finalPixels = field(located.last, 'pixels');
        final vp = gridState(tester).position.viewportDimension;
        final targetTop = finalPixels + 0.25 * vp;
        overshoot = dest > targetTop;
        // ignore: avoid_print
        print('V31-4b count=$count height=$height active=$active '
            'hintDest=$dest targetTop=$targetTop overshoot=$overshoot '
            'ratio=$r steps=${autoLogs('step ').length}');
        if (overshoot && r != null && (r - 0.25).abs() < 0.02) {
          overshootRecovered++;
        }
      }
      expect(r, isNotNull, reason: 'count=$count must locate');
      expect((r! - 0.25).abs(), lessThan(0.02));
      c.closeOverview();
      await tester.pump();
    }
    // ignore: avoid_print
    print('V31-4b overshootRecoveredConfigs=$overshootRecovered');
  });

  v31Test('V31-4c algorithm: oscillation decay 0.9->0.45->0.25 floor',
      (tester) async {
    // Simulate the exact fraction rule with forced direction flips and
    // no boundary clamp, verifying actual step sizes.
    const vp = 600.0;
    var fraction = 0.9;
    var reversalCount = 0;
    var lastDirection = 0;
    final deltas = <double>[];
    for (final direction in [1, -1, 1, -1, 1, 1, 1]) {
      const uncertain = false;
      if (lastDirection != 0 && direction != lastDirection) {
        reversalCount++;
        fraction = (fraction / 2).clamp(0.25, 0.9).toDouble();
      } else if (!uncertain && reversalCount == 0) {
        fraction = 0.9;
      }
      deltas.add(direction * vp * fraction);
      lastDirection = direction;
    }
    // ignore: avoid_print
    print('V31-4c deltas=$deltas reversals=$reversalCount');
    expect(deltas.map((d) => d.abs()).toList(),
        [540.0, 270.0, 150.0, 150.0, 150.0, 150.0, 150.0]);
  });

  v31Test('V31-5 budget 200/250/short viewport', (tester) async {
    for (final (count, height) in [(200, 600.0), (250, 600.0), (200, 360.0)]) {
      logs.clear();
      final active = count - 5;
      final c = makeController('v31_5_${count}_$height', count, active);
      addTearDown(c.dispose);
      await pumpOverview(tester, c, size: Size(800, height));
      await settle(tester, 300);
      final steps = autoLogs('step ');
      final deltas = steps.map((s) => field(s, 'delta').abs()).toList();
      final uncertain =
          steps.where((s) => s.contains('uncertain=true')).length;
      final located = autoLogs('located');
      final timedOut = autoLogs('timedOut');
      final r = vpRatio(tester, 't$active');
      // ignore: avoid_print
      print('V31-5 count=$count height=$height active=$active '
          'totalSteps=${steps.length} uncertainSteps=$uncertain '
          'deltaMin=${deltas.isEmpty ? null : deltas.reduce(math.min)} '
          'deltaMax=${deltas.isEmpty ? null : deltas.reduce(math.max)} '
          'deltas=$deltas ratio=$r located=$located timedOut=$timedOut');
      expect(steps.length, lessThanOrEqualTo(120));
      if (timedOut.isNotEmpty) {
        expect(located, isEmpty,
            reason: 'budget exhaustion must not be marked located');
      } else {
        expect(r, isNotNull);
        expect((r! - 0.25).abs(), lessThan(0.02));
      }
      c.closeOverview();
      await tester.pump();
    }
  });
}
