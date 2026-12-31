import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/dual_pane_layout.dart';
import 'package:venera/foundation/quick_nav.dart';
import 'package:venera/pages/tablet_dual_pane.dart';

void main() {
  test('mode parse legacy', () {
    expect(parseDualPaneLayoutMode(null), DualPaneLayoutMode.original);
    expect(
      parseDualPaneLayoutMode(null, legacyEnabled: true),
      DualPaneLayoutMode.horizontal,
    );
    expect(parseDualPaneLayoutMode('vertical'), DualPaneLayoutMode.vertical);
    expect(parseDualPaneLayoutMode('auto'), DualPaneLayoutMode.auto);
    expect(parseDualPaneLayoutMode('junk'), DualPaneLayoutMode.original);
  });

  test('L-1 fresh default horizontal, old archives preserved', () {
    final savedMode = appdata.settings['dualPaneLayoutMode'];
    final savedEnabled = appdata.settings['tabletDualPaneEnabled'];
    addTearDown(() {
      appdata.settings['dualPaneLayoutMode'] = savedMode;
      appdata.settings['tabletDualPaneEnabled'] = savedEnabled;
    });
    // Fresh install: real _data defaults (mode null + enabled true),
    // read through a brand-new Settings instance, not hand-written.
    final fresh = Settings.freshDefaults();
    expect(fresh['dualPaneLayoutMode'], isNull);
    expect(fresh['tabletDualPaneEnabled'], isTrue);
    appdata.settings['dualPaneLayoutMode'] = fresh['dualPaneLayoutMode'];
    appdata.settings['tabletDualPaneEnabled'] = fresh['tabletDualPaneEnabled'];
    expect(TabletDualPaneController.layoutMode, DualPaneLayoutMode.horizontal);
    expect(TabletDualPaneController.enabled, isTrue);
    expect(
      dualPaneIsVertical(DualPaneLayoutMode.horizontal, 1200, 800),
      isFalse,
    );
    expect(
      dualPaneIsVertical(DualPaneLayoutMode.horizontal, 800, 1200),
      isFalse,
    );
    // Very old empty archive: no split, stays original.
    final empty = Settings.fromJson({});
    expect(empty['dualPaneLayoutMode'], isNull);
    expect(empty['tabletDualPaneEnabled'], isFalse);
    expect(
      parseDualPaneLayoutMode(
        empty['dualPaneLayoutMode'],
        legacyEnabled: empty['tabletDualPaneEnabled'] == true,
      ),
      DualPaneLayoutMode.original,
    );
    // Old archive null+false: original.
    final old = Settings.fromJson({
      'dualPaneLayoutMode': null,
      'tabletDualPaneEnabled': false,
    });
    expect(old['dualPaneLayoutMode'], isNull);
    expect(old['tabletDualPaneEnabled'], isFalse);
    // Explicit original, enabled missing: synced false, no split.
    final explicit = Settings.fromJson({'dualPaneLayoutMode': 'original'});
    expect(explicit['dualPaneLayoutMode'], 'original');
    expect(explicit['tabletDualPaneEnabled'], isFalse);
    // Explicit non-original, enabled missing: synced true.
    expect(
      Settings.fromJson({
        'dualPaneLayoutMode': 'vertical',
      })['tabletDualPaneEnabled'],
      isTrue,
    );
    // Manual modes persist/parse.
    for (final m in ['original', 'vertical', 'auto', 'horizontal']) {
      expect(
        Settings.fromJson({'dualPaneLayoutMode': m})['dualPaneLayoutMode'],
        m,
      );
      expect(parseDualPaneLayoutMode(m).name, m);
    }
  });
  test('auto orientation', () {
    expect(dualPaneIsVertical(DualPaneLayoutMode.auto, 800, 1200), isTrue);
    expect(dualPaneIsVertical(DualPaneLayoutMode.auto, 1200, 800), isFalse);
    expect(dualPaneIsVertical(DualPaneLayoutMode.vertical, 1200, 800), isTrue);
    expect(
      dualPaneIsVertical(DualPaneLayoutMode.horizontal, 800, 1200),
      isFalse,
    );
  });
  test('detail target fixed vs opposite, role swap', () {
    // fixed: detail role pane regardless source
    expect(
      detailTargetIsFirst(
        strategy: DetailOpenStrategy.fixedDetailPane,
        detailFirst: false,
        sourceFirst: true,
      ),
      isFalse,
    );
    expect(
      detailTargetIsFirst(
        strategy: DetailOpenStrategy.fixedDetailPane,
        detailFirst: false,
        sourceFirst: false,
      ),
      isFalse,
    );
    expect(
      detailTargetIsFirst(
        strategy: DetailOpenStrategy.fixedDetailPane,
        detailFirst: true,
        sourceFirst: false,
      ),
      isTrue,
    );
    // opposite: other than source (left->right, right->left, top->bottom, bottom->top)
    expect(
      detailTargetIsFirst(
        strategy: DetailOpenStrategy.oppositePane,
        detailFirst: false,
        sourceFirst: true,
      ),
      isFalse,
    );
    expect(
      detailTargetIsFirst(
        strategy: DetailOpenStrategy.oppositePane,
        detailFirst: false,
        sourceFirst: false,
      ),
      isTrue,
    );
  });
  test('smart wide-short layout default on, toggle off keeps original', () {
    expect(useSmartWideShortLayout(null, 1200, 500), isTrue);
    expect(useSmartWideShortLayout(true, 1200, 500), isTrue);
    expect(useSmartWideShortLayout(false, 1200, 500), isFalse);
    expect(useSmartWideShortLayout('off', 1200, 500), isFalse);
    expect(useSmartWideShortLayout('auto', 1200, 500), isTrue);
    expect(useSmartWideShortLayout('auto', 1000, 600), isFalse);
    // force: two columns whenever width allows, even tall panes
    expect(useSmartWideShortLayout('force', 1000, 900), isTrue);
    expect(useSmartWideShortLayout('force', 800, 700), isTrue);
    expect(useSmartWideShortLayout('force', 500, 900), isFalse);
    expect(parseSmartPaneLayoutMode(true), SmartPaneLayoutMode.auto);
    expect(parseSmartPaneLayoutMode(null), SmartPaneLayoutMode.auto);
    // tall/narrow panes keep original vertical layout
    expect(useSmartWideShortLayout(true, 500, 900), isFalse);
    expect(useSmartWideShortLayout(true, 800, 700), isFalse);
    // only ultra-wide height-starved panes trigger (aspect >= 2.0,
    // height <= 640, width >= 900); ordinary top/bottom panes do not
    expect(isWideShortPane(900, 450), isTrue);
    expect(isWideShortPane(1200, 600), isTrue);
    expect(isWideShortPane(1199, 600), isFalse);
    expect(isWideShortPane(1000, 600), isFalse);
    expect(isWideShortPane(1600, 700), isFalse);
    expect(isWideShortPane(899, 400), isFalse);
    expect(isWideShortPane(1400, 450), isTrue);
  });

  test('left-right extreme detail split auto/off/on, default auto', () {
    // default (null / junk / legacy true) = auto: only extreme wide
    expect(useSmartLeftRightDetailLayout(null, 1200, 800), isTrue);
    expect(useSmartLeftRightDetailLayout('auto', 1200, 800), isTrue);
    expect(useSmartLeftRightDetailLayout(true, 1200, 800), isTrue);
    // ordinary half-width detail pane keeps single column in auto
    expect(useSmartLeftRightDetailLayout('auto', 800, 900), isFalse);
    expect(useSmartLeftRightDetailLayout('auto', 1000, 900), isFalse);
    expect(useSmartLeftRightDetailLayout('auto', 899, 600), isFalse);
    expect(isExtremeWideDetailPane(900, 750), isTrue);
    expect(isExtremeWideDetailPane(900, 751), isFalse);
    // off never, on (force) whenever two columns fit
    expect(useSmartLeftRightDetailLayout('off', 1400, 700), isFalse);
    expect(useSmartLeftRightDetailLayout(false, 1400, 700), isFalse);
    expect(useSmartLeftRightDetailLayout('force', 800, 900), isTrue);
    expect(useSmartLeftRightDetailLayout('force', 500, 900), isFalse);
  });

  test('detail split obeys only its own orientation setting', () {
    // left-right pane, short landscape window: top-bottom force must
    // not override left-right off, and left-right auto still splits
    expect(
      useSmartDetailSplit(
        paneVertical: false,
        topBottomSetting: 'force',
        leftRightSetting: 'off',
        width: 1200,
        height: 500,
      ),
      isFalse,
    );
    expect(
      useSmartDetailSplit(
        paneVertical: false,
        topBottomSetting: 'off',
        leftRightSetting: 'auto',
        width: 1200,
        height: 800,
      ),
      isTrue,
    );
    // top-bottom pane: left-right force must not override its off
    expect(
      useSmartDetailSplit(
        paneVertical: true,
        topBottomSetting: 'off',
        leftRightSetting: 'force',
        width: 1200,
        height: 500,
      ),
      isFalse,
    );
    expect(
      useSmartDetailSplit(
        paneVertical: true,
        topBottomSetting: 'auto',
        leftRightSetting: 'off',
        width: 1200,
        height: 500,
      ),
      isTrue,
    );
    // single pane keeps wide-short behaviour
    expect(
      useSmartDetailSplit(
        paneVertical: null,
        topBottomSetting: 'auto',
        leftRightSetting: 'off',
        width: 1200,
        height: 500,
      ),
      isTrue,
    );
  });

  test('smart detail split ratio parse/clamp, actions config default on', () {
    expect(parseSmartDetailSplitRatio(null), 0.55);
    expect(parseSmartDetailSplitRatio('junk'), 0.55);
    expect(parseSmartDetailSplitRatio(0.6), 0.6);
    expect(parseSmartDetailSplitRatio(0.1), 0.3);
    expect(parseSmartDetailSplitRatio(0.95), 0.7);
    expect(smartDetailActionsAboveChaptersEnabled(null), isTrue);
    expect(smartDetailActionsAboveChaptersEnabled(true), isTrue);
    expect(smartDetailActionsAboveChaptersEnabled(false), isFalse);
  });

  testWidgets('PaneScope carries dual-pane orientation to detail', (
    tester,
  ) async {
    bool? seen;
    await tester.pumpWidget(
      MaterialApp(
        home: PaneScope(
          pane: QuickNavPane.right,
          vertical: false,
          child: Builder(
            builder: (context) {
              seen = PaneScope.verticalOf(context);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(seen, isFalse);
  });

  testWidgets('detail menu stays in its pane (bottom pane)', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget pane(String label, {bool menu = false}) => Navigator(
      onGenerateRoute: (_) => MaterialPageRoute(
        builder: (ctx) => Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: menu
                ? IconButton(
                    key: const ValueKey('more'),
                    icon: const Icon(Icons.more_horiz),
                    onPressed: () => showMenuX(
                      ctx,
                      Offset(MediaQuery.sizeOf(ctx).width - 16, 52),
                      [MenuEntry(text: 'Favorite', onClick: () {})],
                      useRootNavigator: false,
                    ),
                  )
                : Text(label),
          ),
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            Expanded(child: pane('top')),
            Expanded(child: pane('bottom', menu: true)),
          ],
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('more')));
    await tester.pumpAndSettle();
    final rect = tester.getRect(find.text('Favorite'));
    // menu inside bottom pane (y >= 300), not top pane
    expect(rect.top, greaterThanOrEqualTo(300));
    expect(rect.right, lessThanOrEqualTo(800));
  });

  testWidgets(
    'menu clamped inside pane even if location/MediaQuery exceed it',
    (tester) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // Right pane is only 300x200, but MediaQuery inside it still reports
      // the full 800x600 window (the clipped-menu bug): the requested
      // location is window-based and far outside the pane overlay.
      await tester.pumpWidget(
        MaterialApp(
          home: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Expanded(child: SizedBox()),
              SizedBox(
                width: 300,
                height: 200,
                child: MediaQuery(
                  data: const MediaQueryData(size: Size(800, 600)),
                  child: Navigator(
                    onGenerateRoute: (_) => MaterialPageRoute(
                      builder: (ctx) => Scaffold(
                        body: IconButton(
                          key: const ValueKey('more2'),
                          icon: const Icon(Icons.more_horiz),
                          onPressed: () =>
                              showMenuX(ctx, const Offset(784, 552), [
                                for (var i = 0; i < 10; i++)
                                  MenuEntry(
                                    icon: Icons.star,
                                    text:
                                        'Entry $i with a very long label text',
                                    onClick: () {},
                                  ),
                              ], useRootNavigator: false),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('more2')));
      await tester.pumpAndSettle();
      final rect = tester.getRect(find.byKey(const ValueKey('menu_x_popup')));
      // Fully inside the right pane (x 500..800, y 0..200) and the window.
      expect(rect.left, greaterThanOrEqualTo(500));
      expect(rect.right, lessThanOrEqualTo(800));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(200));
      expect(tester.takeException(), isNull);
    },
  );
  test('divider enlarged hit area disabled for mouse', () {
    expect(
      TabletDualPaneShell.touchDividerDevices,
      isNot(contains(PointerDeviceKind.mouse)),
    );
    expect(
      TabletDualPaneShell.touchDividerDevices,
      isNot(contains(PointerDeviceKind.trackpad)),
    );
    expect(
      TabletDualPaneShell.mouseDividerDevices,
      containsAll([PointerDeviceKind.mouse, PointerDeviceKind.trackpad]),
    );
    expect(TabletDualPaneShell.touchHitWidth, greaterThan(32 - 1));
    expect(TabletDualPaneShell.separatorSlotWidth, lessThan(8));
  });
}
