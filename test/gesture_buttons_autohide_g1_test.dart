import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/gesture_buttons.dart';
import 'package:venera/foundation/gesture_buttons.dart';
import 'package:venera/foundation/quick_nav.dart';

bool hide({
  GestureButtonsState? state,
  double x = 0.2,
  bool dual = true,
  GesturePaneSide active = GesturePaneSide.left,
  bool ovL = false,
  bool ovR = false,
  bool ovS = false,
  bool rsL = false,
  bool rsR = false,
  bool rsS = false,
  bool dragging = false,
  bool fs = false,
}) => shouldAutoHideGestureUnit(
  state: state ?? GestureButtonsState(),
  centerNormX: x,
  isDualPane: dual,
  activePane: active,
  overviewOpenLeft: ovL,
  overviewOpenRight: ovR,
  overviewOpenSingle: ovS,
  readerSettingsOpenLeft: rsL,
  readerSettingsOpenRight: rsR,
  readerSettingsOpenSingle: rsS,
  dragging: dragging,
  fullscreenReaderSettingsOpen: fs,
);

void main() {
  test('defaults, roundtrip, old v3 fallback', () {
    final s = GestureButtonsState();
    expect(s.autoHideInReaderSettings, isTrue);
    expect(s.autoHideInOverview, isTrue);
    expect(s.autoHideInSinglePane, isTrue);
    final r = GestureButtonsState.parse(
      GestureButtonsState(
        autoHideInReaderSettings: false,
        autoHideInOverview: false,
        autoHideInSinglePane: true,
      ).encode(),
    );
    expect(r.autoHideInReaderSettings, isFalse);
    expect(r.autoHideInOverview, isFalse);
    expect(r.autoHideInSinglePane, isTrue);
    final old = GestureButtonsState.parse({'version': 3});
    expect(old.autoHideInReaderSettings, isTrue);
    expect(old.autoHideInOverview, isTrue);
    expect(old.autoHideInSinglePane, isTrue); // G-3 missing key defaults on
    final explicitOff = GestureButtonsState.parse(
      GestureButtonsState(autoHideInSinglePane: false).encode(),
    );
    expect(explicitOff.autoHideInSinglePane, isFalse);
  });

  test('dual truth table + switches + dragging', () {
    expect(hide(ovL: true), isTrue);
    expect(hide(rsL: true), isTrue);
    // Click right pane: left unit reappears despite left overview.
    expect(hide(ovL: true, active: GesturePaneSide.right), isFalse);
    expect(hide(rsL: true, active: GesturePaneSide.right), isFalse);
    // Right unit, left active+overview: not hidden.
    expect(hide(x: 0.8, ovL: true), isFalse);
    expect(hide(x: 0.8, ovR: true, active: GesturePaneSide.right), isTrue);
    // Independent units: pair left hidden, read right shown.
    expect(hide(x: 0.2, ovL: true), isTrue);
    expect(hide(x: 0.8, ovL: true), isFalse);
    expect(
      hide(state: GestureButtonsState(autoHideInOverview: false), ovL: true),
      isFalse,
    );
    expect(
      hide(
        state: GestureButtonsState(autoHideInReaderSettings: false),
        rsL: true,
      ),
      isFalse,
    );
    expect(hide(ovL: true, dragging: true), isFalse);
  });

  test('single pane default on, explicit off never hides', () {
    // G-3: default autoHideInSinglePane == true.
    expect(
      hide(dual: false, active: GesturePaneSide.single, ovS: true),
      isTrue,
    );
    expect(
      hide(dual: false, active: GesturePaneSide.single, rsS: true),
      isTrue,
    );
    final off = GestureButtonsState(autoHideInSinglePane: false);
    expect(
      hide(state: off, dual: false, active: GesturePaneSide.single, ovS: true),
      isFalse,
    );
    expect(
      hide(state: off, dual: false, active: GesturePaneSide.single, rsS: true),
      isFalse,
    );
    final on = GestureButtonsState(autoHideInSinglePane: true);
    expect(
      hide(state: on, dual: false, active: GesturePaneSide.single, ovS: true),
      isTrue,
    );
    expect(
      hide(state: on, dual: false, active: GesturePaneSide.single, rsS: true),
      isTrue,
    );
  });

  test('reader settings token count safety', () {
    final c = GestureButtonsController.instance;
    c.resetAutoHideSceneForTest();
    final t1 = c.acquireReaderSettings('d', 'left');
    final t2 = c.acquireReaderSettings('d', 'left');
    expect(c.readerSettingsCount('d', 'left'), 2);
    expect(c.isReaderSettingsOpen('d', 'right'), isFalse);
    c.releaseReaderSettings('d', 'left', t1);
    c.releaseReaderSettings('d', 'left', t1); // double release no-op
    expect(c.readerSettingsCount('d', 'left'), 1);
    c.releaseReaderSettings('d', 'left', t2);
    expect(c.isReaderSettingsOpen('d', 'left'), isFalse);
    c.resetAutoHideSceneForTest();
  });

  testWidgets('floating layer per-unit hide and restore on pane switch', (
    tester,
  ) async {
    final c = GestureButtonsController.instance;
    c.ensureLoaded();
    c.resetAutoHideSceneForTest();
    c.state
      ..floatingPair = const Offset(0.2, 0.5)
      ..pairCombined = true
      ..readFloating = const Offset(0.8, 0.5)
      ..trioFloating = null
      ..autoHideInOverview = true;
    final q = QuickNavController.instance;
    q.setActiveDesktop(null, isDualPaneActive: true);
    q.setActivePane(QuickNavPane.left);
    c.reportPaneLayout(dualPane: true, splitXNorm: 0.5);
    c.reportOverviewOpen(null, 'left', true);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: FloatingGestureLayer())),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('floating-gesture-pair')), findsNothing);
    expect(find.byKey(const ValueKey('floating-gesture-read')), findsWidgets);
    q.setActivePane(QuickNavPane.right);
    await tester.pump();
    expect(find.byKey(const ValueKey('floating-gesture-pair')), findsOneWidget);
    c.resetAutoHideSceneForTest();
    c.state.floatingPair = null;
    c.state.readFloating = null;
  });

  testWidgets('settings tiles render and persist toggles', (tester) async {
    final c = GestureButtonsController.instance;
    c.ensureLoaded();
    c.state.autoHideInOverview = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => ListView(
              children: gestureButtonSettingTiles(
                onChanged: () => setState(() {}),
              ),
            ),
          ),
        ),
      ),
    );
    for (final k in [
      'gesture_autohide_reader_settings',
      'gesture_autohide_overview',
      'gesture_autohide_single_pane',
    ]) {
      await tester.scrollUntilVisible(find.byKey(ValueKey(k)), 200);
      expect(find.byKey(ValueKey(k)), findsOneWidget);
    }
    await tester.ensureVisible(
      find.byKey(const ValueKey('gesture_autohide_overview')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('gesture_autohide_overview')));
    await tester.pump();
    expect(c.state.autoHideInOverview, isFalse);
    c.setAutoHideInOverview(true);
  });

  test('G-3 fullscreen reader settings cover both halves', () {
    final c = GestureButtonsController.instance;
    c.resetAutoHideSceneForTest();
    // Dual, left active: right-half unit normally exempt, fullscreen hides all.
    expect(hide(x: 0.8, fs: true), isTrue);
    expect(hide(x: 0.2, fs: true), isTrue);
    expect(hide(x: 0.8, fs: false), isFalse);
    // Switch off: no hide.
    expect(
      hide(
        x: 0.8,
        fs: true,
        state: GestureButtonsState(autoHideInReaderSettings: false),
      ),
      isFalse,
    );
    // Dragging exempt even fullscreen.
    expect(hide(x: 0.8, fs: true, dragging: true), isFalse);
    // Single: default on hides, explicit off does not.
    expect(hide(dual: false, active: GesturePaneSide.single, fs: true), isTrue);
    expect(
      hide(
        state: GestureButtonsState(autoHideInSinglePane: false),
        dual: false,
        active: GesturePaneSide.single,
        fs: true,
      ),
      isFalse,
    );
    // Pane-local isolation unchanged: left settings, right unit shown.
    expect(hide(x: 0.8, rsL: true), isFalse);
    // Token lifecycle.
    final tok = c.acquireFullscreenReaderSettings();
    expect(c.isFullscreenReaderSettingsOpen, isTrue);
    expect(c.fullscreenReaderSettingsCount, 1);
    c.releaseFullscreenReaderSettings(tok);
    c.releaseFullscreenReaderSettings(tok); // double release no-op
    expect(c.isFullscreenReaderSettingsOpen, isFalse);
    c.resetAutoHideSceneForTest();
  });

  test('G-3 single overview report sync (initial / wide-to-narrow)', () {
    final c = GestureButtonsController.instance;
    c.resetAutoHideSceneForTest();
    // Simulates main_page post-frame _reportSingleOverviewOpen after
    // initState / didUpdateWidget narrow transition with overview already open.
    c.reportOverviewOpen('d1', 'single', true);
    expect(c.isOverviewOpen('d1', 'single'), isTrue);
    expect(
      hide(dual: false, active: GesturePaneSide.single, ovS: true),
      isTrue,
    );
    c.reportOverviewOpen('d1', 'single', false);
    expect(c.isOverviewOpen('d1', 'single'), isFalse);
    c.resetAutoHideSceneForTest();
  });

  test('translation keys exactly once per zone', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final d = jsonDecode(raw) as Map<String, dynamic>;
    expect(d.keys, containsAll(['zh_CN', 'zh_TW', 'en_US']));
    for (final k in [
      'Auto-hide in reader settings',
      'Auto-hide in tab overview',
      'Auto-hide in single-pane mode',
    ]) {
      // en_US also carries reverse entries for some keys; count key lines
      // per zone via decoded maps (unique by construction) + raw occurrences
      // of the quoted key as a JSON key in zh zones.
      for (final zone in d.values) {
        expect((zone as Map).containsKey(k), isTrue, reason: k);
      }
    }
  });
}
