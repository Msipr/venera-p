import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  bool resolve(
    double width, {
    bool configured = true,
    int items = 3,
    MultiCoverLayoutMode layout = MultiCoverLayoutMode.leftAligned,
    int count = 3,
    bool? currentlyActive,
  }) => resolveEffectiveMultiCover(
    configuredMultiCover: configured,
    itemCount: items,
    availableWidth: width,
    layoutMode: layout,
    multiCoverCount: count,
    currentlyActive: currentlyActive,
  );

  test('pure breakpoint and hysteresis matrix (Phase 11-1)', () {
    // Unified ultra-narrow fallback: exit 220, restore 236.
    for (final (layout, count) in [
      (MultiCoverLayoutMode.leftAligned, 2),
      (MultiCoverLayoutMode.leftAligned, 3),
      (MultiCoverLayoutMode.centeredPeek, 2),
      (MultiCoverLayoutMode.centeredPeek, 3),
    ]) {
      expect(resolve(219, layout: layout, count: count), isFalse);
      expect(resolve(220, layout: layout, count: count), isTrue);
      expect(
        resolve(235, layout: layout, count: count, currentlyActive: false),
        isFalse,
      );
      expect(
        resolve(236, layout: layout, count: count, currentlyActive: false),
        isTrue,
      );
      expect(
        resolve(220, layout: layout, count: count, currentlyActive: true),
        isTrue,
      );
      expect(
        resolve(219, layout: layout, count: count, currentlyActive: true),
        isFalse,
      );
      // iPad split-pane left widths stay on MultiCoverKenBurns.
      expect(resolve(300, layout: layout, count: count), isTrue);
      expect(resolve(320, layout: layout, count: count), isTrue);
      expect(resolve(340, layout: layout, count: count), isTrue);
      expect(resolve(360, layout: layout, count: count), isTrue);
    }
    // Config / pool / non-finite gates.
    expect(resolve(800, configured: false), isFalse);
    expect(resolve(800, items: 1), isFalse);
    expect(resolve(800, items: 0), isFalse);
    expect(resolve(double.infinity), isFalse);
    expect(resolve(double.nan), isFalse);
  });

  test('narrow adaptive effectiveTileFraction keeps wide untouched', () {
    expect(
      MultiCoverKenBurns.effectiveTileFraction(const Size(380, 237.5), 0.60),
      0.60,
    );
    expect(
      MultiCoverKenBurns.effectiveTileFraction(const Size(800, 500), 0.60),
      0.60,
    );
    expect(
      MultiCoverKenBurns.effectiveTileFraction(const Size(800, 500), 0.72),
      0.72,
    );
    for (final w in [320.0, 340.0, 360.0]) {
      final fStd = MultiCoverKenBurns.effectiveTileFraction(
        Size(w, 220),
        0.60,
      );
      final renderedStd = fStd * MultiCoverKenBurns.wideScale * w;
      expect(renderedStd / w, greaterThan(0.55), reason: 'std w=$w');
      if (w <= 340.0) {
        expect(renderedStd / 220, greaterThanOrEqualTo(0.72), reason: 'std w=$w');
      }
      final fTall = MultiCoverKenBurns.effectiveTileFraction(
        Size(w, 320),
        0.60,
      );
      final renderedTall = fTall * MultiCoverKenBurns.wideScale * w;
      expect(renderedTall / w, greaterThan(0.55), reason: 'tall share w=$w');
      if (w <= 340.0) {
        expect(
          renderedTall / 320,
          greaterThanOrEqualTo(0.72 - 1e-6),
          reason: 'tall w=$w',
        );
      }
    }
    // Phase 11-AuditFix-1 (P2-2): C0 continuity across 380dp breakpoint.
    for (final baseF in [0.60, 0.72]) {
      final f380 = MultiCoverKenBurns.effectiveTileFraction(
        const Size(380, 380),
        baseF,
      );
      final f379 = MultiCoverKenBurns.effectiveTileFraction(
        const Size(379.9, 380),
        baseF,
      );
      expect(
        (f379 - f380).abs(),
        lessThan(0.01),
        reason: '380dp continuity baseF=$baseF',
      );
      expect(
        ((f379 * 379.9) - (f380 * 380)) * MultiCoverKenBurns.wideScale,
        lessThan(0.5),
        reason: '380dp rendered px delta baseF=$baseF',
      );
    }
    // bandTileScreenX honors maxTileFraction when effectiveFraction > 0.85.
    final f220 = MultiCoverKenBurns.effectiveTileFraction(
      const Size(220, 220),
      0.60,
    );
    expect(
      MultiCoverKenBurns.bandTileScreenX(
        0.0,
        1,
        const Size(220, 220),
        f220,
        maxTileFraction: 1.0 / MultiCoverKenBurns.wideScale,
      ),
      closeTo(220.0, 0.01),
    );
    // At 220dp the main cover fills the viewport without squeezing neighbors.
    expect(
      f220 * MultiCoverKenBurns.wideScale * 220,
      closeTo(220.0, 0.01),
    );
  });

  late Directory dir;
  late List<FavoriteItem> favs;
  late History last;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('narrow_fallback_');
    // 1x1 transparent PNG.
    final png = File('${dir.path}/cover.png')
      ..writeAsBytesSync(
        Uint8List.fromList(const [
          137,
          80,
          78,
          71,
          13,
          10,
          26,
          10,
          0,
          0,
          0,
          13,
          73,
          72,
          68,
          82,
          0,
          0,
          0,
          1,
          0,
          0,
          0,
          1,
          8,
          6,
          0,
          0,
          0,
          31,
          21,
          196,
          137,
          0,
          0,
          0,
          10,
          73,
          68,
          65,
          84,
          120,
          156,
          99,
          0,
          1,
          0,
          0,
          5,
          0,
          1,
          13,
          10,
          45,
          180,
          0,
          0,
          0,
          0,
          73,
          69,
          78,
          68,
          174,
          66,
          96,
          130,
        ]),
      );
    FavoriteItem item(String id, String time) {
      final f = FavoriteItem(
        id: id,
        name: 'Fav $id',
        coverPath: png.path,
        author: '',
        type: const ComicType(123),
        tags: const [],
      );
      f.time = time;
      return f;
    }

    favs = [
      item('a', '2026-01-03'),
      item('b', '2026-01-02'),
      item('c', '2026-01-01'),
    ];
    last = History.fromMap({
      'type': ComicType.local.value,
      'time': 1700000000000,
      'title': 'Last Read Comic',
      'subtitle': '',
      'cover': '',
      'ep': 1,
      'page': 1,
      'id': 'last1',
      'readEpisode': <String>[],
      'max_page': 10,
    });
  });
  tearDown(() => dir.deleteSync(recursive: true));

  const config = LauncherHomeConfig(
    showTopicsShelf: false,
    heroSource: LauncherHeroSource.recentFavoriteGroups,
    heroCarouselAuto: true,
    heroCarouselIntervalSec: 6,
    heroCarouselTiming: LauncherHeroCarouselTiming.manual,
    heroKenBurns: true,
    heroMultiCover: true,
    heroMultiCoverCount: 3,
  );

  Widget app(double width, [LauncherHomeConfig cfg = config]) => MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: SizedBox(
          width: width,
          child: LauncherHomePage.coreReadingForTesting(
            config: cfg,
            lastHistory: last,
            allFavorites: favs,
          ),
        ),
      ),
    ),
  );

  Future<void> settleProbes(WidgetTester tester, {int iterations = 30}) async {
    // Cover precache completes on the real async loop;
    // interleave it with fake-frame pumps like the existing
    // multi-cover tests, so ready probes (and their grace
    // timers) actually finish.
    for (var i = 0; i < iterations; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> disposeAndFlush(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump(const Duration(seconds: 11));
  }

  testWidgets('hot switch keeps index both ways, config unchanged', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(app(480));
    await settleProbes(tester, iterations: 10);
    expect(find.byType(MultiCoverKenBurns), findsOneWidget);
    expect(find.text('1/3'), findsOneWidget);

    // Move to the second comic in multi-cover mode.
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pump();
    expect(find.text('Fav b'), findsWidgets);
    expect(find.text('2/3'), findsOneWidget);

    // Narrow below exit (220): single-cover PageView must open on page 1,
    // using full-cover contain fallback without CoreReadingKenBurns crop.
    await tester.pumpWidget(app(200));
    await tester.pump();
    expect(find.byType(MultiCoverKenBurns), findsNothing);
    expect(find.byType(CoreReadingKenBurns), findsNothing);
    expect(
      find.byKey(const ValueKey('hero_narrow_fallback_cover')),
      findsWidgets,
    );
    expect(find.byType(PageView), findsOneWidget);
    final pageView = tester.widget<PageView>(find.byType(PageView));
    expect(pageView.controller!.page, 1.0);
    expect(find.text('2/3'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Widen past exit+hysteresis (236): multi-cover returns on the 2nd comic.
    await tester.pumpWidget(app(240));
    await tester.pump();
    expect(find.byType(MultiCoverKenBurns), findsOneWidget);
    expect(find.text('2/3'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Stored configuration was never touched by fallback.
    expect(config.heroMultiCover, isTrue);
    expect(config.toJson()['heroMultiCover'], isTrue);
    await disposeAndFlush(tester);
  });

  testWidgets('fallback zone (200dp): full cover contain, smooth advance', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // W=200: below unified exit 220 -> full-cover fallback without zoom-crop.
    await tester.pumpWidget(app(200));
    await settleProbes(tester);
    expect(find.byType(MultiCoverKenBurns), findsNothing);
    expect(find.byType(CoreReadingKenBurns), findsNothing);
    expect(
      find.byKey(const ValueKey('hero_narrow_fallback_cover')),
      findsWidgets,
    );
    expect(find.text('1/3'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Manual 6s fixed clock triggers smooth 1150ms fallback transition.
    await tester.pump(const Duration(seconds: 6));
    await settleProbes(tester);
    await tester.pump(const Duration(milliseconds: 1200));
    expect(find.text('2/3'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Manual tap triggers smooth 460ms transition.
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('3/3'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(config.heroMultiCover, isTrue);
    await disposeAndFlush(tester);
  });

  testWidgets('fallback zone (200dp) + auto timing advances via fixed clock', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final autoCfg = config.copyWith(
      heroCarouselTiming: LauncherHeroCarouselTiming.auto,
    );
    await tester.pumpWidget(app(200, autoCfg));
    await settleProbes(tester);
    expect(find.byType(MultiCoverKenBurns), findsNothing);
    expect(find.byType(CoreReadingKenBurns), findsNothing);
    expect(
      find.byKey(const ValueKey('hero_narrow_fallback_cover')),
      findsWidgets,
    );
    expect(find.text('1/3'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Fallback fixed clock must advance even under auto (syncToKenBurns).
    await tester.pump(const Duration(seconds: 6));
    await settleProbes(tester);
    await tester.pump(const Duration(milliseconds: 1200));
    expect(find.text('2/3'), findsOneWidget);
    expect(find.byType(CoreReadingKenBurns), findsNothing);
    expect(tester.takeException(), isNull);
    await disposeAndFlush(tester);
  });

  testWidgets(
    'iPad split widths keep MultiCoverKenBurns with readable main tile',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final layout in [
        MultiCoverLayoutMode.leftAligned,
        MultiCoverLayoutMode.centeredPeek,
      ]) {
        final cfg = config.copyWith(heroMultiCoverLayout: layout);
        for (final w in [320.0, 340.0, 360.0]) {
          await tester.pumpWidget(app(w, cfg));
          await tester.pump();
          expect(
            find.byType(MultiCoverKenBurns),
            findsOneWidget,
            reason: '$layout w=$w',
          );
          final tile0 = tester.getSize(
            find.byKey(const ValueKey('multi_cover_tile_0')),
          );
          final renderedMain = tile0.width * MultiCoverKenBurns.wideScale;
          expect(
            renderedMain / w,
            greaterThan(0.55),
            reason: '$layout w=$w main=$renderedMain',
          );
          expect(tester.takeException(), isNull, reason: '$layout w=$w');
        }
      }
      await disposeAndFlush(tester);
    },
  );

  testWidgets('width x textScale matrix zero overflow and zero blur', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    for (final w in [200.0, 320.0, 360.0, 480.0, 900.0]) {
      for (final scale in [1.0, 1.3]) {
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: app(w),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'w=$w scale=$scale');
        expect(find.byType(ErrorWidget), findsNothing, reason: 'w=$w s=$scale');
        expect(
          find.byWidgetPredicate(
            (widget) => widget.runtimeType.toString().contains('Backdrop'),
          ),
          findsNothing,
          reason: 'w=$w scale=$scale',
        );
        if (w < 220) {
          expect(find.byType(MultiCoverKenBurns), findsNothing);
          expect(find.byType(CoreReadingKenBurns), findsNothing);
        } else {
          expect(find.byType(MultiCoverKenBurns), findsOneWidget);
        }
      }
    }
    await disposeAndFlush(tester);
  });
}
