import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/reader_badges.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/reader_badges.dart';

void main() {
  test('parse defaults corrupt and roundtrip all slots/contents', () {
    expect(ReaderBadgesState.parse(null).anyEnabled, isFalse);
    expect(ReaderBadgesState.parse('x')[ReaderBadgeSlot.topLeft], isEmpty);
    // v1 single-string migration -> one-item list.
    expect(
      ReaderBadgesState.parse({
        'version': 1,
        'slots': {'topLeft': 'ocrStatus'},
      })[ReaderBadgeSlot.topLeft],
      [ReaderBadgeContent.ocrStatus],
    );
    expect(
      ReaderBadgesState.parse({
        'slots': {'topLeft': 'bogus', 'bottomRight': 'pageNumber'},
      })[ReaderBadgeSlot.bottomRight],
      [ReaderBadgeContent.pageNumber],
    );
    for (final content in ReaderBadgeContent.values) {
      final s = ReaderBadgesState({
        for (final slot in ReaderBadgeSlot.values)
          slot: [content, ReaderBadgeContent.clock],
      });
      final round = ReaderBadgesState.parse(s.encode());
      for (final slot in ReaderBadgeSlot.values) {
        expect(
          round[slot],
          (content == ReaderBadgeContent.none ||
                  content == ReaderBadgeContent.clock)
              ? [ReaderBadgeContent.clock]
              : [content, ReaderBadgeContent.clock],
        );
      }
    }
    expect(ReaderBadgeSlot.values.length, 6);
  });

  testWidgets('overlay shows six slots, ignores touches, hides empty', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => taps++,
                child: const ColoredBox(color: Colors.black),
              ),
            ),
            const Positioned.fill(
              child: ReaderBadgeOverlay(
                items: {
                  ReaderBadgeSlot.topLeft: [ReaderCornerInfoText('OCR 1/2')],
                  ReaderBadgeSlot.topCenter: [ReaderCornerInfoText('Title')],
                  ReaderBadgeSlot.topRight: [ReaderCornerInfoText('→')],
                  ReaderBadgeSlot.bottomLeft: [ReaderCornerInfoText('↓ 42%')],
                  ReaderBadgeSlot.bottomCenter: [ReaderCornerInfoText('预 3/5')],
                  ReaderBadgeSlot.bottomRight: [
                    ReaderCornerInfoText('Ch.3 12/40'),
                  ],
                },
              ),
            ),
          ],
        ),
      ),
    );
    for (final slot in ReaderBadgeSlot.values) {
      expect(find.byKey(ValueKey('reader-badge-${slot.name}')), findsOneWidget);
    }
    final topLeft = tester.getTopLeft(
      find.byKey(const ValueKey('reader-badge-topLeft')),
    );
    final bottomRight = tester.getBottomRight(
      find.byKey(const ValueKey('reader-badge-bottomRight')),
    );
    expect(topLeft.dx, lessThan(40));
    expect(topLeft.dy, lessThan(40));
    expect(bottomRight.dx, greaterThan(700));
    expect(bottomRight.dy, greaterThan(500));
    await tester.tap(find.byKey(const ValueKey('reader-badge-bottomRight')));
    expect(taps, 1); // IgnorePointer: tap reaches reader below
  });

  testWidgets('same corner badge + originals one row, no overlap', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ReaderBadgeOverlay(
            items: {
              // Multiple badges per region incl. originals, one row in order.
              ReaderBadgeSlot.bottomLeft: [
                ReaderCornerInfoText('E1 : 6/102'),
                ReaderCornerInfoText('OCR 1/2'),
                ReaderCornerInfoText('Ch.3'),
              ],
              ReaderBadgeSlot.bottomRight: [
                ReaderCornerInfoText('↓ 42%'),
                ReaderCornerInfoText('04:12'),
                ReaderCornerInfoText('85%'),
              ],
            },
          ),
        ),
      ),
    );
    Rect r(String t) => tester.getRect(find.text(t).first);
    // Bottom-left: original page, then badge to its right, disjoint.
    expect(r('E1 : 6/102').right, lessThanOrEqualTo(r('OCR 1/2').left));
    // Bottom-right: badge, then clock, then battery at extreme corner.
    expect(r('OCR 1/2').right, lessThanOrEqualTo(r('Ch.3').left));
    expect(r('↓ 42%').right, lessThanOrEqualTo(r('04:12').left));
    expect(r('04:12').right, lessThanOrEqualTo(r('85%').left));
    expect(r('85%').right, greaterThan(700));
    for (final t in ['E1 : 6/102', 'OCR 1/2', 'Ch.3', '04:12', '85%']) {
      expect(r(t).bottom, greaterThan(500), reason: '$t same bottom row');
    }
  });

  testWidgets('settings tiles list six slots with all contents', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(children: readerBadgeSettingTiles(onChanged: () {})),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('reader-badges-header')), findsOneWidget);
    for (final slot in ReaderBadgeSlot.values) {
      expect(
        find.byKey(ValueKey('reader-badge-setting-${slot.name}')),
        findsOneWidget,
      );
    }
  });

  testWidgets('settings multi-select per region incl originals', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Overlay(
          initialEntries: [
            OverlayEntry(
              builder: (_) => Scaffold(
                body: ListView(
                  children: readerBadgeSettingTiles(onChanged: () {}),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('reader-badge-setting-topLeft')),
    );
    await tester.pumpAndSettle();
    for (final name in ['pageNumber', 'clock', 'battery', 'ocrStatus']) {
      final check = find.byKey(ValueKey('reader-badge-check-topLeft-$name'));
      await tester.ensureVisible(check);
      await tester.pumpAndSettle();
      await tester.tap(check);
      await tester.pumpAndSettle();
    }
    expect(
      ReaderBadgesController.instance.state[ReaderBadgeSlot.topLeft],
      containsAll([
        ReaderBadgeContent.pageNumber,
        ReaderBadgeContent.clock,
        ReaderBadgeContent.battery,
        ReaderBadgeContent.ocrStatus,
      ]),
    );
    for (final c in [
      ReaderBadgeContent.pageNumber,
      ReaderBadgeContent.clock,
      ReaderBadgeContent.battery,
      ReaderBadgeContent.ocrStatus,
    ]) {
      ReaderBadgesController.instance.toggleContent(
        ReaderBadgeSlot.topLeft,
        c,
        false,
      );
    }
  });

  testWidgets('badge dropdown stays on small screen', (tester) async {
    tester.view.physicalSize = const Size(400, 500);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: OverlayMenuButton<ReaderBadgeContent>(
              value: ReaderBadgeContent.none,
              items: ReaderBadgeContent.values,
              labelOf: (c) => c.name,
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(OverlayMenuButton<ReaderBadgeContent>));
    await tester.pumpAndSettle();
    final menu = find.byType(SingleChildScrollView).last;
    final rect = tester.getRect(menu);
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(500));
  });

  testWidgets('badges use original corner-info stroked text, no capsule', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ReaderBadgeOverlay(
            items: {
              ReaderBadgeSlot.bottomLeft: [ReaderCornerInfoText('E1 : P6')],
              ReaderBadgeSlot.bottomRight: [ReaderCornerInfoText('04:12')],
            },
          ),
        ),
      ),
    );
    expect(find.byType(ReaderCornerInfoText), findsNWidgets(2));
    // No black capsule decoration anywhere in the overlay.
    for (final c in tester.widgetList<Container>(
      find.descendant(
        of: find.byType(ReaderBadgeOverlay),
        matching: find.byType(Container),
      ),
    )) {
      expect(c.decoration, isNull);
    }
    final bl = tester.getBottomLeft(
      find.byKey(const ValueKey('reader-badge-bottomLeft')),
    );
    expect(bl.dx, 25, reason: 'same left offset as original page info');
  });

  test('migration: corrupt seeds originals, v1 elsewhere keeps defaults', () {
    final corrupt = ReaderBadgesState.migrate(
      'garbage',
      showPage: true,
      showClockBattery: true,
    );
    expect(corrupt[ReaderBadgeSlot.bottomLeft], [
      ReaderBadgeContent.pageNumber,
    ]);
    expect(corrupt[ReaderBadgeSlot.bottomRight], [
      ReaderBadgeContent.clock,
      ReaderBadgeContent.battery,
    ]);
    // v1 page badge at top was in addition to original bottom-left.
    final v1 = ReaderBadgesState.migrate(
      {
        'version': 1,
        'slots': {'topLeft': 'pageNumber', 'topRight': 'clock'},
      },
      showPage: true,
      showClockBattery: true,
    );
    expect(v1[ReaderBadgeSlot.topLeft], [ReaderBadgeContent.pageNumber]);
    expect(v1[ReaderBadgeSlot.bottomLeft], [ReaderBadgeContent.pageNumber]);
    expect(v1[ReaderBadgeSlot.bottomRight], [
      ReaderBadgeContent.clock,
      ReaderBadgeContent.battery,
    ]);
    // Legacy switches off: no seeding.
    final off = ReaderBadgesState.migrate(
      null,
      showPage: false,
      showClockBattery: false,
    );
    expect(off.anyEnabled, isFalse);
    // v2 user deleted originals everywhere: stays deleted.
    final v2 = ReaderBadgesState.migrate(
      ReaderBadgesState().encode(),
      showPage: true,
      showClockBattery: true,
    );
    expect(v2.anyEnabled, isFalse);
  });

  testWidgets('narrow 360: many badges ellipsize, corners do not overlap', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ReaderBadgeOverlay(
            items: {
              ReaderBadgeSlot.bottomLeft: [
                ReaderCornerInfoText('A very long comic title here'),
                ReaderCornerInfoText('OCR 12/40'),
                ReaderCornerInfoText('Ch.123 456/789'),
                ReaderCornerInfoText('custom signature text'),
              ],
              ReaderBadgeSlot.bottomCenter: [ReaderCornerInfoText('→')],
              ReaderBadgeSlot.bottomRight: [
                ReaderCornerInfoText('↓ 42%'),
                ReaderCornerInfoText('04:12'),
                ReaderCornerInfoText('85%'),
                ReaderCornerInfoText('预 3/5'),
              ],
              // Originals movable to top/custom slots, multi-select.
              ReaderBadgeSlot.topLeft: [
                ReaderCornerInfoText('E1 : 6/102'),
                ReaderCornerInfoText('04:12'),
                ReaderCornerInfoText('85%'),
              ],
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    final left = tester.getRect(
      find.byKey(const ValueKey('reader-badge-bottomLeft')),
    );
    final center = tester.getRect(
      find.byKey(const ValueKey('reader-badge-bottomCenter')),
    );
    final right = tester.getRect(
      find.byKey(const ValueKey('reader-badge-bottomRight')),
    );
    expect(left.right, lessThanOrEqualTo(center.left + 1));
    expect(center.right, lessThanOrEqualTo(right.left + 1));
    expect(right.right, lessThanOrEqualTo(360 - 25 + 1));
  });

  testWidgets('narrow 360 full-select one region wraps, battery at corner', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    // All 18 contents in one region, battery last (settings order).
    // A single Row overflowed here: spacing alone is 17*10=170dp.
    const labels = [
      'OCR 12/40',
      '译 ✓',
      '↓ 42%',
      '预 3/5',
      '→',
      'E1 : 6/102',
      '98%',
      'Ch.3 40/40',
      'A very long comic title here',
      'SourceName',
      '⇄ ✓',
      'custom signature',
      'Ch.3/12',
      'Ch 25%',
      'Page 98%',
      '12:34',
      '04:12',
      '85%',
    ];
    expect(labels.length, ReaderBadgeContent.values.length - 1);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderBadgeOverlay(
            items: {
              ReaderBadgeSlot.bottomRight: [
                for (final label in labels) ReaderCornerInfoText(label),
              ],
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    final region = tester.getRect(
      find.byKey(const ValueKey('reader-badge-bottomRight')),
    );
    expect(region.left, greaterThanOrEqualTo(25));
    expect(region.right, 360 - 25);
    expect(region.bottom, 640 - 13);
    expect(region.height, greaterThan(30), reason: 'wrapped, not one row');
    for (final label in labels) {
      final r = tester.getRect(find.text(label).first);
      expect(r.left, greaterThanOrEqualTo(25), reason: label);
      expect(r.right, lessThanOrEqualTo(360 - 25 + 1), reason: label);
    }
    // Battery (last item) stays at the extreme bottom-right corner.
    final battery = tester.getRect(find.text('85%').first);
    expect(battery.right, 360 - 25);
    expect(battery.bottom, 640 - 13);
  });

  testWidgets('top-center badge avoids safe area, bottom offset unchanged', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: Size(360, 640),
            padding: EdgeInsets.only(top: 47),
          ),
          child: ReaderBadgeOverlay(
            items: {
              ReaderBadgeSlot.topCenter: [ReaderCornerInfoText('Title')],
              ReaderBadgeSlot.bottomLeft: [ReaderCornerInfoText('E1 : 6/102')],
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    final top = tester.getRect(
      find.byKey(const ValueKey('reader-badge-topCenter')),
    );
    expect(top.top, 13 + 47);
    expect(top.center.dx, closeTo(180, 1));
    final bottom = tester.getRect(
      find.byKey(const ValueKey('reader-badge-bottomLeft')),
    );
    expect(bottom.bottom, 640 - 13);
    expect(bottom.left, 25);
  });

  test('partially corrupt v2 seeds originals, intact v2 does not', () {
    // Missing slots + an unknown entry: valid entries preserved,
    // originals re-seeded into their default corners.
    final partial = ReaderBadgesState.migrate(
      {
        'version': 2,
        'slots': {
          'topLeft': ['ocrStatus'],
          'bottomRight': ['clock', 'bogus'],
        },
        'customTexts': <String, dynamic>{},
      },
      showPage: true,
      showClockBattery: true,
    );
    expect(partial[ReaderBadgeSlot.topLeft], [ReaderBadgeContent.ocrStatus]);
    expect(partial[ReaderBadgeSlot.bottomLeft], [
      ReaderBadgeContent.pageNumber,
    ]);
    expect(partial[ReaderBadgeSlot.bottomRight], [
      ReaderBadgeContent.clock,
      ReaderBadgeContent.battery,
    ]);
    // Intact v2 (all six slots, originals deleted): no re-seeding.
    final intact = ReaderBadgesState.migrate(
      ReaderBadgesState({
        ReaderBadgeSlot.topLeft: [ReaderBadgeContent.ocrStatus],
      }).encode(),
      showPage: true,
      showClockBattery: true,
    );
    expect(intact[ReaderBadgeSlot.bottomLeft], isEmpty);
    expect(intact[ReaderBadgeSlot.bottomRight], isEmpty);
    // Legacy switches off: partial corruption seeds nothing.
    final off = ReaderBadgesState.migrate(
      {
        'version': 2,
        'slots': {
          'topLeft': ['ocrStatus'],
        },
      },
      showPage: false,
      showClockBattery: false,
    );
    expect(off[ReaderBadgeSlot.bottomLeft], isEmpty);
    expect(off[ReaderBadgeSlot.bottomRight], isEmpty);
  });

  test('migration persists v2 to settings on load, then is stable', () {
    final c = ReaderBadgesController.instance;
    final prev = appdata.settings[readerBadgesPrefsKey];
    try {
      c.resetForTest();
      appdata.settings[readerBadgesPrefsKey] = {
        'version': 2,
        'slots': {
          'topLeft': ['ocrStatus'],
        },
      };
      c.ensureLoaded();
      final saved = appdata.settings[readerBadgesPrefsKey];
      expect(ReaderBadgesState.isValidV2(saved), isTrue);
      expect(saved, c.state.encode());
      expect(ReaderBadgesState.parse(saved)[ReaderBadgeSlot.bottomRight], [
        ReaderBadgeContent.clock,
        ReaderBadgeContent.battery,
      ]);
      // Reloading the persisted v2 must not re-migrate/rewrite it.
      c.resetForTest();
      c.ensureLoaded();
      expect(appdata.settings[readerBadgesPrefsKey], same(saved));
      expect(c.state[ReaderBadgeSlot.bottomLeft], [
        ReaderBadgeContent.pageNumber,
      ]);
    } finally {
      c.resetForTest();
      appdata.settings[readerBadgesPrefsKey] = prev;
      c.ensureLoaded();
    }
  });
}
