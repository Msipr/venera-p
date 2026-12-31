import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'dart:io';
import 'dart:typed_data';
import 'package:venera/components/components.dart' show AnimatedImage;
import 'package:venera/foundation/image_provider/cached_image.dart';
import 'package:venera/foundation/image_provider/history_image_provider.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/network/images.dart';
import 'package:venera/pages/launcher_home_page.dart';

FavoriteItem fav(String id, String time) {
  final f = FavoriteItem(
    id: id,
    name: 'Fav $id',
    coverPath: '',
    author: '',
    type: ComicType.local,
    tags: const [],
  );
  f.time = time;
  return f;
}

History hist(String id, String title) => History.fromMap({
  'type': ComicType.local.value,
  'time': 1700000000000,
  'title': title,
  'subtitle': '',
  'cover': '',
  'ep': 1,
  'page': 1,
  'id': id,
  'readEpisode': <String>[],
  'max_page': 10,
});

Widget wrap(Widget child) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(child: SizedBox(width: 600, child: child)),
  ),
);

void main() {
  final last = hist('last1', 'Last Read Comic');
  final favs = [
    fav('a', '2026-01-01'),
    fav('b', '2026-01-03'),
    fav('c', '2026-01-02'),
  ];

  test('hero advance preloaded only when new main was aux', () {
    // Normal A->B advance: B was aux tile -> ready gate stays
    // open (no freeze). Manual jump to non-aux -> gated.
    final a = MemoryImage(Uint8List.fromList([1]));
    final b = MemoryImage(Uint8List.fromList([2]));
    final c = MemoryImage(Uint8List.fromList([3]));
    expect(
      LauncherHomePage.heroAdvanceWasPreloadedForTesting([b, c], b),
      isTrue,
    );
    expect(
      LauncherHomePage.heroAdvanceWasPreloadedForTesting([b, c], a),
      isFalse,
    );
    expect(
      LauncherHomePage.heroAdvanceWasPreloadedForTesting([null], null),
      isFalse,
    );
  });

  test('hero cover height model: monotonic, no 500 cliff, capped', () {
    final widths = [360.0, 480.0, 520.0, 600.0, 720.0, 900.0, 1100.0];
    final heights = [for (final w in widths) coreReadingHeroCoverHeight(w)];
    expect(heights, [225.0, 300.0, 325.0, 375.0, 440.0, 440.0, 440.0]);
    for (var i = 1; i < heights.length; i++) {
      expect(heights[i], greaterThanOrEqualTo(heights[i - 1]));
    }
    // No 500px cliff: height keeps rising across 500.
    expect(
      coreReadingHeroCoverHeight(520),
      greaterThan(coreReadingHeroCoverHeight(480)),
    );
    expect(coreReadingHeroCoverHeight(499), lessThanOrEqualTo(440));
    expect(coreReadingHeroCoverHeight(501), greaterThan(300));
    // iPad split range taller than old 21/9 model.
    expect(coreReadingHeroCoverHeight(576), closeTo(360, 0.01));
    expect(576 / (21 / 9), lessThan(250));
  });

  testWidgets('hero cover renders at model height without overflow', (t) async {
    for (final w in [360.0, 600.0, 900.0]) {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: w,
                child: LauncherHomePage.coreReadingForTesting(
                  config: const LauncherHomeConfig(
                    heroSource: LauncherHeroSource.recentFavoriteGroups,
                    heroMultiCover: true,
                  ),
                  lastHistory: last,
                  allFavorites: favs,
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      expect(t.takeException(), isNull, reason: 'width $w');
      final band = find.byKey(
        const ValueKey('multi_cover_ken_burns_transform'),
      );
      if (band.evaluate().isNotEmpty) {
        final cardHeight = t
            .getSize(
              find.ancestor(of: band, matching: find.byType(AspectRatio)).first,
            )
            .height;
        // availableWidth = w - 24 (RegionCard padding).
        expect(
          cardHeight,
          closeTo(coreReadingHeroCoverHeight(w - 24), 1),
          reason: 'width $w',
        );
      }
    }
  });

  test('resolver: modes distinct, no silent last-read fallback', () {
    List<String> ids(
      LauncherHeroSource src, {
      List<FavoriteItem> all = const [],
      String? group,
      Map<String, List<FavoriteItem>> groups = const {},
      int count = 10,
      int? seed,
    }) => LauncherHomePage.resolveHeroListForTesting(
      heroSource: src,
      lastHistory: last,
      allFavorites: all,
      favoriteGroups: groups,
      favoriteGroup: group,
      count: count,
      randomSeed: seed,
    ).map((e) => e.id).toList();
    expect(ids(LauncherHeroSource.lastRead, all: favs), ['last1']);
    expect(ids(LauncherHeroSource.recentFavoriteGroups, all: favs), [
      'b',
      'c',
      'a',
    ]);
    expect(ids(LauncherHeroSource.recentFavoriteGroups, all: favs, count: 2), [
      'b',
      'c',
    ]);
    expect(
      ids(LauncherHeroSource.recentFavoriteGroups, all: favs, count: 0).length,
      3,
    );
    expect(
      ids(
        LauncherHeroSource.recentFavoriteGroups,
        groups: {
          'G': [favs[0]],
        },
        group: 'G',
      ),
      ['a'],
    );
    expect(
      ids(LauncherHeroSource.recentFavoriteGroups, all: favs, group: 'Missing'),
      isEmpty,
    );
    expect(ids(LauncherHeroSource.randomFavorites), isEmpty);
    expect(ids(LauncherHeroSource.favoriteRecommend), isEmpty);
    final r1 = ids(LauncherHeroSource.randomFavorites, all: favs, seed: 3);
    expect(r1.toSet(), {'a', 'b', 'c'});
    expect(r1, ids(LauncherHeroSource.randomFavorites, all: favs, seed: 3));
  });

  test('config: group/style/speed/interval/count roundtrip', () {
    final c = const LauncherHomeConfig().copyWith(
      heroSource: LauncherHeroSource.randomFavorites,
      heroFavoriteGroup: 'G',
      heroCarouselCount: 0,
      heroCarouselIntervalSec: 180,
      heroKenBurns: true,
      heroKenBurnsStyle: LauncherKenBurnsStyle.panLeft,
      heroKenBurnsSpeed: LauncherKenBurnsSpeed.slow,
    );
    final back = LauncherHomeConfig.fromJson(c.toJson());
    expect(back.heroFavoriteGroup, 'G');
    expect(back.heroCarouselCount, 0);
    expect(back.heroCarouselIntervalSec, 180);
    expect(back.heroKenBurnsStyle, LauncherKenBurnsStyle.panLeft);
    expect(back.heroKenBurnsSpeed, LauncherKenBurnsSpeed.slow);
    expect(
      back.copyWith(clearHeroFavoriteGroup: true).heroFavoriteGroup,
      isNull,
    );
  });

  testWidgets(
    'widget: switching source changes displayed comic; empty favorites no fallback',
    (t) async {
      await t.pumpWidget(
        wrap(
          LauncherHomePage.coreReadingForTesting(
            config: const LauncherHomeConfig(),
            lastHistory: last,
            allFavorites: favs,
          ),
        ),
      );
      expect(find.text('Last Read Comic'), findsOneWidget);
      await t.pumpWidget(
        wrap(
          LauncherHomePage.coreReadingForTesting(
            config: const LauncherHomeConfig(
              heroSource: LauncherHeroSource.recentFavoriteGroups,
            ),
            lastHistory: last,
            allFavorites: favs,
          ),
        ),
      );
      await t.pump();
      expect(find.text('Fav b'), findsWidgets);
      // Hero no longer shows last-read, but it is preserved in the
      // Recent Reading shelf below instead of vanishing.
      expect(find.text('Last Read Comic'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('core_reading_position')),
        findsOneWidget,
      );
      await t.pumpWidget(
        wrap(
          LauncherHomePage.coreReadingForTesting(
            config: const LauncherHomeConfig(
              heroSource: LauncherHeroSource.randomFavorites,
            ),
            lastHistory: last,
            allFavorites: const [],
          ),
        ),
      );
      await t.pump();
      expect(find.byKey(const ValueKey('core_reading_empty')), findsOneWidget);
      // Empty favorites hero does not fall back, yet last-read is
      // still reachable in Recent Reading.
      expect(find.text('Last Read Comic'), findsOneWidget);
    },
  );

  testWidgets('narrow pane: carousel controls do not overflow', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 240,
              child: LauncherHomePage.coreReadingForTesting(
                config: const LauncherHomeConfig(
                  heroSource: LauncherHeroSource.randomFavorites,
                  heroCarouselCount: 0,
                ),
                lastHistory: last,
                allFavorites: [
                  for (var i = 0; i < 12; i++) fav('f$i', '2026-01-01'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('core_reading_position')), findsOneWidget);
  });

  testWidgets('settings change rebuilds kept-alive launcher home', (t) async {
    appdata.settings['launcherHomeConfig'] = const LauncherHomeConfig(
      heroSource: LauncherHeroSource.randomFavorites,
    ).toJson();
    await t.pumpWidget(wrap(const LauncherHomePage()));
    await t.pump();
    expect(find.byKey(const ValueKey('core_reading_empty')), findsOneWidget);
    appdata.settings['launcherHomeConfig'] = const LauncherHomeConfig(
      heroSource: LauncherHeroSource.lastRead,
    ).toJson();
    await t.pump();
    expect(find.byKey(const ValueKey('core_reading_empty')), findsOneWidget);
    expect(find.text('Random favorites'), findsNothing);
  });

  testWidgets('ken burns: transform moves when on, absent when off', (t) async {
    Widget kb(bool on) => wrap(
      SizedBox(
        width: 300,
        height: 200,
        child: CoreReadingKenBurns(
          enabled: on,
          style: LauncherKenBurnsStyle.zoomIn,
          speed: LauncherKenBurnsSpeed.standard,
          child: const ColoredBox(color: Colors.red),
        ),
      ),
    );
    await t.pumpWidget(kb(false));
    expect(
      find.byKey(const ValueKey('core_reading_ken_burns_transform')),
      findsNothing,
    );
    await t.pumpWidget(kb(true));
    await t.pump(const Duration(seconds: 1));
    final m1 = t
        .widget<Transform>(
          find.byKey(const ValueKey('core_reading_ken_burns_transform')),
        )
        .transform
        .clone();
    await t.pump(const Duration(seconds: 3));
    final m2 = t
        .widget<Transform>(
          find.byKey(const ValueKey('core_reading_ken_burns_transform')),
        )
        .transform;
    expect(m1.storage, isNot(equals(m2.storage)));
    await t.pumpWidget(kb(false));
    expect(
      find.byKey(const ValueKey('core_reading_ken_burns_transform')),
      findsNothing,
    );
    // Regression: re-enabling after disable used to create a second
    // ticker on a SingleTickerProviderStateMixin and throw.
    for (var i = 0; i < 5; i++) {
      await t.pumpWidget(kb(true));
      await t.pump(const Duration(milliseconds: 300));
      expect(
        find.byKey(const ValueKey('core_reading_ken_burns_transform')),
        findsOneWidget,
      );
      await t.pumpWidget(kb(false));
      await t.pump(const Duration(milliseconds: 100));
      expect(
        find.byKey(const ValueKey('core_reading_ken_burns_transform')),
        findsNothing,
      );
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('ken burns: switching pages repeatedly does not throw', (
    t,
  ) async {
    // Two PageView pages, only the visible one animates — exactly the
    // enable/disable flip that froze switching comics.
    final controller = PageController();
    addTearDown(controller.dispose);
    var page = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                SizedBox(
                  width: 300,
                  height: 200,
                  child: PageView.builder(
                    controller: controller,
                    itemCount: 3,
                    onPageChanged: (i) => setState(() => page = i),
                    itemBuilder: (_, i) => CoreReadingKenBurns(
                      key: ValueKey('kb_page_$i'),
                      enabled: i == page,
                      child: ColoredBox(
                        color: [Colors.red, Colors.green, Colors.blue][i],
                      ),
                    ),
                  ),
                ),
                TextButton(
                  key: const ValueKey('kb_next'),
                  onPressed: () => controller.nextPage(
                    duration: const Duration(milliseconds: 50),
                    curve: Curves.linear,
                  ),
                  child: const Text('next'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await t.tap(find.byKey(const ValueKey('kb_next')));
      await t.pump(const Duration(milliseconds: 120));
      await t.pump(const Duration(milliseconds: 400));
      expect(t.takeException(), isNull);
      if (i == 2) {
        controller.jumpToPage(0);
        await t.pump(const Duration(milliseconds: 400));
        expect(t.takeException(), isNull);
      }
    }
  });

  test('interval 6s preserved across timing mode switches', () {
    const c = LauncherHomeConfig(heroCarouselAuto: true);
    expect(c.heroCarouselIntervalSec, 6);
    final manual = c.copyWith(
      heroCarouselTiming: LauncherHeroCarouselTiming.manual,
    );
    expect(manual.heroCarouselIntervalSec, 6);
    final back = manual.copyWith(
      heroCarouselTiming: LauncherHeroCarouselTiming.auto,
    );
    expect(back.heroCarouselIntervalSec, 6);
    expect(
      LauncherHomeConfig.fromJson(back.toJson()).heroCarouselIntervalSec,
      6,
    );
    // Faster speeds exist and roundtrip; panOnly is constant scale.
    expect(LauncherKenBurnsSpeed.fast.seconds, 12);
    expect(LauncherKenBurnsSpeed.veryFast.seconds, 8);
    expect(LauncherKenBurnsSpeed.ultraFast.seconds, 5);
    expect(
      LauncherKenBurnsSpeed.fromString('ultraFast'),
      LauncherKenBurnsSpeed.ultraFast,
    );
    final scales = [
      for (var i = 0; i <= 10; i++)
        CoreReadingKenBurns.transformAt(
          i / 10,
          const Size(700, 300),
          LauncherKenBurnsStyle.panOnly,
          0,
        ),
    ];
    expect(scales.map((e) => e.scale).toSet().length, 1);
    // Serpentine travel across rows (endpoints are both top/
    // bottom corners, so measure max travel from start).
    var maxTravel = 0.0;
    for (final e in scales) {
      final d = (e.offset - scales.first.offset).distance;
      if (d > maxTravel) maxTravel = d;
    }
    expect(maxTravel, greaterThan(100));
  });

  testWidgets('blank cover skipped to next ready; none ready waits blank', (
    t,
  ) async {
    // 1x1 PNG on disk as the one ready cover.
    final dir = Directory.systemTemp.createTempSync('hero_ready');
    addTearDown(() => dir.deleteSync(recursive: true));
    final png = File('${dir.path}/cover.png')
      ..writeAsBytesSync(
        Uint8List.fromList([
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
    FavoriteItem item(String id, String time, String cover) {
      final f = FavoriteItem(
        id: id,
        name: 'Fav $id',
        coverPath: cover,
        author: '',
        type: const ComicType(123),
        tags: const [],
      );
      f.time = time;
      return f;
    }

    const config = LauncherHomeConfig(
      heroSource: LauncherHeroSource.recentFavoriteGroups,
      heroKenBurns: true,
    );
    // Newest is blank, middle has a ready cover, oldest blank.
    await t.pumpWidget(
      wrap(
        LauncherHomePage.coreReadingForTesting(
          config: config,
          lastHistory: last,
          allFavorites: [
            item('blank1', '2026-01-03', ''),
            item('ready', '2026-01-02', png.path),
            item('blank2', '2026-01-01', ''),
          ],
        ),
      ),
    );
    for (var i = 0; i < 20 && find.text('2/3').evaluate().isEmpty; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('2/3'), findsOneWidget);
    expect(t.takeException(), isNull);

    // None ready: stays blank at first, no Ken Burns transform.
    await t.pumpWidget(
      wrap(
        LauncherHomePage.coreReadingForTesting(
          config: config,
          lastHistory: last,
          allFavorites: [
            item('blank1', '2026-01-03', ''),
            item('blank2', '2026-01-02', ''),
            item('blank3', '2026-01-01', ''),
          ],
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('1/3'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('core_reading_ken_burns_transform')),
      findsNothing,
    );
    // Dispose to cancel the readiness retry timer.
    await t.pumpWidget(wrap(const SizedBox()));
    await t.pump();
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'auto timing: ken burns speed governs, 6s interval does not advance',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('hero_timing');
      addTearDown(() => dir.deleteSync(recursive: true));
      final png = File('${dir.path}/cover.png')
        ..writeAsBytesSync(
          Uint8List.fromList([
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

      // Screenshot configuration: auto-advance on, timing auto
      // (after sweep), interval 6s, first-image on, speed fast
      // (12s sweep vs 6s interval: distinguishable clocks).
      await t.pumpWidget(
        wrap(
          LauncherHomePage.coreReadingForTesting(
            config: const LauncherHomeConfig(
              heroSource: LauncherHeroSource.recentFavoriteGroups,
              heroCarouselAuto: true,
              heroCarouselIntervalSec: 6,
              heroCarouselTiming: LauncherHeroCarouselTiming.auto,
              heroKenBurns: true,
              heroKenBurnsSpeed: LauncherKenBurnsSpeed.fast,
              heroFirstChapterImage: true,
            ),
            lastHistory: last,
            allFavorites: [
              item('a', '2026-01-03'),
              item('b', '2026-01-02'),
              item('c', '2026-01-01'),
            ],
          ),
        ),
      );
      // Let cover precache/decode finish and the sweep actually
      // start moving (real async file IO).
      double offset() {
        final f = find.byKey(
          const ValueKey('core_reading_ken_burns_transform'),
        );
        if (f.evaluate().isEmpty) return 0;
        final m = t.widget<Transform>(f).transform.storage;
        return m[12].abs() + m[13].abs();
      }

      for (var i = 0; i < 60 && offset() < 2; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(offset(), greaterThan(2), reason: 'sweep started');
      expect(find.text('1/3'), findsOneWidget);
      // Past the 6s manual interval: must NOT have advanced.
      // The sweep (12s) is the only clock in auto timing.
      await t.pump(const Duration(seconds: 7));
      expect(find.text('1/3'), findsOneWidget);
      // After the full sweep (fast auto full-scan = 18s) it
      // advances exactly one comic.
      for (var i = 0; i < 14; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      for (var i = 0; i < 30 && find.text('2/3').evaluate().isEmpty; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('2/3'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(wrap(const SizedBox()));
      await t.pump();
    },
  );

  testWidgets('multi-cover timing: manual interval drives, auto speed drives', (
    t,
  ) async {
    final dir = Directory.systemTemp.createTempSync('hero_multi_timing');
    addTearDown(() => dir.deleteSync(recursive: true));
    final png = File('${dir.path}/cover.png')
      ..writeAsBytesSync(
        Uint8List.fromList([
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

    final items = [
      item('a', '2026-01-03'),
      item('b', '2026-01-02'),
      item('c', '2026-01-01'),
    ];
    LauncherHomeConfig cfg(LauncherHeroCarouselTiming timing) =>
        LauncherHomeConfig(
          heroSource: LauncherHeroSource.recentFavoriteGroups,
          heroCarouselAuto: true,
          heroCarouselIntervalSec: 6,
          heroCarouselTiming: timing,
          heroKenBurns: true,
          heroKenBurnsSpeed: LauncherKenBurnsSpeed.fast,
          heroMultiCover: true,
        );
    Future<void> ready() async {
      // Transform exists even before the cover is decoded
      // (static canvas); wait until the sweep actually moves
      // so timing assertions start from a running sweep.
      double dx() {
        final f = find.byKey(const ValueKey('multi_cover_ken_burns_transform'));
        if (f.evaluate().isEmpty) return 0;
        return t.widget<Transform>(f).transform.getTranslation().x;
      }

      final startDx = dx();
      // Coverage pins ox=0 until handoff start, so allow
      // up to two cycles for first horizontal motion.
      for (var i = 0; i < 140 && (dx() - startDx).abs() < 2; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(
        (dx() - startDx).abs(),
        greaterThan(2),
        reason: 'multi sweep started',
      );
    }

    Future<void> settleTo(String pos) async {
      for (var i = 0; i < 30 && find.text(pos).evaluate().isEmpty; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text(pos), findsOneWidget, reason: 'settle to $pos');
    }

    // Manual purified-7b: one 6s cycle per cover
    // (coverage 1.2 + handoff 4.8, classic7b preset). The
    // title switches at handoff start as the band begins
    // sliding left. Cycles keep A->B->C->A at the interval.
    await t.pumpWidget(
      wrap(
        LauncherHomePage.coreReadingForTesting(
          config: cfg(LauncherHeroCarouselTiming.manual),
          lastHistory: last,
          allFavorites: items,
        ),
      ),
    );
    await ready();
    // Slide movement implies handoff start already switched the
    // display to the incoming cover.
    expect(find.text('2/3'), findsOneWidget);
    final waits = <int>[];
    for (final pos in ['3/3', '1/3', '2/3']) {
      var waited = 0;
      while (find.text(pos).evaluate().isEmpty && waited < 14) {
        await t.pump(const Duration(seconds: 1));
        waited++;
      }
      await settleTo(pos);
      waits.add(waited);
      // Display switches at each cycle's handoff start;
      // switches are exactly one 6s interval apart.
      expect(
        waited,
        lessThanOrEqualTo(7),
        reason: 'tick reached $pos waits=$waits',
      );
    }
    expect(waits[0], inInclusiveRange(4, 7));
    expect(waits[1], inInclusiveRange(5, 7));
    expect(waits[2], inInclusiveRange(5, 7));
    // Manual button during/after handoff must not strand the
    // flag: carousel keeps cycling afterwards.
    await t.tap(find.byIcon(Icons.chevron_right));
    await t.pump();
    // Tap steps from the displayed cover (P3-1): from 2/3
    // it lands on 3/3, so returning to 2/3 takes up to two
    // 6s handoffs (~10s), not one.
    var waitedAfterManual = 0;
    while (find.text('2/3').evaluate().isEmpty && waitedAfterManual < 14) {
      await t.pump(const Duration(seconds: 1));
      waitedAfterManual++;
    }
    await settleTo('2/3');
    expect(waitedAfterManual, lessThanOrEqualTo(12));

    // Auto: interval must not advance; only the sweep does.
    await t.pumpWidget(wrap(const SizedBox()));
    await t.pump();
    await t.pumpWidget(
      wrap(
        LauncherHomePage.coreReadingForTesting(
          config: cfg(LauncherHeroCarouselTiming.auto),
          lastHistory: last,
          allFavorites: items,
        ),
      ),
    );
    await ready();
    // Auto: fast speed = one 12s cycle per cover
    // (coverage 6.5 + handoff capped 5.5); visible motion
    // implies handoff start switched the display, and the
    // 6s interval does not advance it.
    expect(find.text('2/3'), findsOneWidget);
    await t.pump(const Duration(seconds: 7));
    expect(find.text('2/3'), findsOneWidget);
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    await settleTo('3/3');
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    await settleTo('1/3');
    expect(t.takeException(), isNull);
    await t.pumpWidget(wrap(const SizedBox()));
    await t.pump();
  });

  testWidgets(
    'multi-cover parked seek: title never reverts at u=1 when next not ready',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('hero_parked_seek');
      addTearDown(() => dir.deleteSync(recursive: true));
      final png = File('${dir.path}/cover.png')
        ..writeAsBytesSync(
          Uint8List.fromList([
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
      FavoriteItem item(String id, String time, String cover) {
        final f = FavoriteItem(
          id: id,
          name: 'Fav $id',
          coverPath: cover,
          author: '',
          type: const ComicType(123),
          tags: const [],
        );
        f.time = time;
        return f;
      }

      // Order a -> b -> c; only a has a decodable cover, so
      // the advance at u=1 cannot proceed and must park.
      final items = [
        item('a', '2026-01-03', png.path),
        item('b', '2026-01-02', '${dir.path}/missing-b.png'),
        item('c', '2026-01-01', '${dir.path}/missing-c.png'),
      ];
      await t.pumpWidget(
        wrap(
          LauncherHomePage.coreReadingForTesting(
            config: const LauncherHomeConfig(
              heroSource: LauncherHeroSource.recentFavoriteGroups,
              heroCarouselAuto: true,
              heroCarouselIntervalSec: 6,
              heroCarouselTiming: LauncherHeroCarouselTiming.manual,
              heroKenBurns: true,
              heroKenBurnsSpeed: LauncherKenBurnsSpeed.fast,
              heroMultiCover: true,
            ),
            lastHistory: last,
            allFavorites: items,
          ),
        ),
      );
      double dx() {
        final f = find.byKey(const ValueKey('multi_cover_ken_burns_transform'));
        if (f.evaluate().isEmpty) return 0;
        return t.widget<Transform>(f).transform.getTranslation().x;
      }

      // Wait for the slide to actually move (handoff already
      // switched the display to the incoming cover).
      for (var i = 0; i < 140 && dx() > -130; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(dx(), lessThan(-130), reason: 'slide started');
      expect(find.text('2/3'), findsOneWidget);
      // Run past cycle end + watchdog window: parked at u=1,
      // title must stay on items[1] (2/3), never revert to
      // items[0] (1/3) while the screen shows [items[1], items[2]].
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(seconds: 1));
        expect(find.text('1/3'), findsNothing);
        expect(find.text('2/3'), findsOneWidget);
      }
      // Band parked at the settled end frame, not replaying:
      // offset is at the end position and stable over time.
      final parkedDx = dx();
      expect(parkedDx, lessThan(-340)); // ox end=-0.86*0.72*576=-357
      await t.pump(const Duration(seconds: 2));
      expect(dx(), closeTo(parkedDx, 0.01));
      expect(find.text('2/3'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(wrap(const SizedBox()));
      await t.pump();
    },
  );

  testWidgets('parked manual nav uses displayed index and kills stale retry; '
      'disabling autoAdvance kills retry seek', (t) async {
    final dir = Directory.systemTemp.createTempSync('hero_parked_nav');
    addTearDown(() => dir.deleteSync(recursive: true));
    final pngBytes = Uint8List.fromList([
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
    ]);
    final png = File('${dir.path}/cover.png')..writeAsBytesSync(pngBytes);
    FavoriteItem item(String id, String time, String cover) {
      final f = FavoriteItem(
        id: id,
        name: 'Fav $id',
        coverPath: cover,
        author: '',
        type: const ComicType(123),
        tags: const [],
      );
      f.time = time;
      return f;
    }

    final items = [
      item('a', '2026-01-03', png.path),
      item('b', '2026-01-02', '${dir.path}/missing-b.png'),
      item('c', '2026-01-01', '${dir.path}/missing-c.png'),
    ];
    Widget app({required bool auto}) => wrap(
      LauncherHomePage.coreReadingForTesting(
        config: LauncherHomeConfig(
          heroSource: LauncherHeroSource.recentFavoriteGroups,
          heroCarouselAuto: auto,
          heroCarouselIntervalSec: 6,
          heroCarouselTiming: LauncherHeroCarouselTiming.manual,
          heroKenBurns: true,
          heroKenBurnsSpeed: LauncherKenBurnsSpeed.fast,
          heroMultiCover: true,
        ),
        lastHistory: last,
        allFavorites: items,
      ),
    );
    double dx() {
      final f = find.byKey(const ValueKey('multi_cover_ken_burns_transform'));
      if (f.evaluate().isEmpty) return 0;
      return t.widget<Transform>(f).transform.getTranslation().x;
    }

    Future<void> toParked() async {
      await t.pumpWidget(app(auto: true));
      for (var i = 0; i < 140 && dx() > -130; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(dx(), lessThan(-130), reason: 'slide started');
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      expect(find.text('2/3'), findsOneWidget);
      expect(find.text('1/3'), findsNothing);
      expect(dx(), lessThan(-340), reason: 'parked at end frame');
    }

    await toParked();
    // P3-1/P2-1: '>' steps from displayed 2/3 to 3/3
    // (old base _index=0 would land back on 2/3).
    await t.tap(find.byIcon(Icons.chevron_right));
    await t.pump();
    expect(find.text('3/3'), findsOneWidget);
    // Stale 15s retry must not jump back / clear state:
    // normal cycling may move on, but never via a sudden
    // revert to 2/3 within the first coverage seconds.
    await t.pump(const Duration(seconds: 1));
    expect(find.text('3/3'), findsOneWidget);

    // Fresh parked state, then disable autoAdvance while
    // Ken Burns stays on; make b ready afterwards. The
    // cancelled retry must not advance to b over 20s.
    await t.pumpWidget(wrap(const SizedBox()));
    await t.pump();
    await toParked();
    await t.pumpWidget(app(auto: false));
    await t.pump();
    File('${dir.path}/missing-b.png').writeAsBytesSync(pngBytes);
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(seconds: 1));
      expect(find.text('2/3'), findsNothing);
    }
    expect(t.takeException(), isNull);
    await t.pumpWidget(wrap(const SizedBox()));
    await t.pump();
  });

  testWidgets(
    'period hot-switch resets cycle; parked period change keeps park',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('hero_hotswitch');
      addTearDown(() => dir.deleteSync(recursive: true));
      final pngBytes = Uint8List.fromList([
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
      ]);
      final png = File('${dir.path}/cover.png')..writeAsBytesSync(pngBytes);
      FavoriteItem item(String id, String time, String cover) {
        final f = FavoriteItem(
          id: id,
          name: 'Fav $id',
          coverPath: cover,
          author: '',
          type: const ComicType(123),
          tags: const [],
        );
        f.time = time;
        return f;
      }

      final readyItems = [
        item('a', '2026-01-03', png.path),
        item('b', '2026-01-02', png.path),
        item('c', '2026-01-01', png.path),
      ];
      final parkedItems = [
        item('a', '2026-01-03', png.path),
        item('b', '2026-01-02', '${dir.path}/missing-b.png'),
        item('c', '2026-01-01', '${dir.path}/missing-c.png'),
      ];
      Widget app(int intervalSec, List<FavoriteItem> items) => wrap(
        LauncherHomePage.coreReadingForTesting(
          config: LauncherHomeConfig(
            heroSource: LauncherHeroSource.recentFavoriteGroups,
            heroCarouselAuto: true,
            heroCarouselIntervalSec: intervalSec,
            heroCarouselTiming: LauncherHeroCarouselTiming.manual,
            heroKenBurns: true,
            heroKenBurnsSpeed: LauncherKenBurnsSpeed.fast,
            heroMultiCover: true,
          ),
          lastHistory: last,
          allFavorites: items,
        ),
      );
      double dx() {
        final f = find.byKey(const ValueKey('multi_cover_ken_burns_transform'));
        if (f.evaluate().isEmpty) return 0;
        return t.widget<Transform>(f).transform.getTranslation().x;
      }

      Future<void> untilDx(bool Function(double) pred, String reason) async {
        for (var i = 0; i < 200 && !pred(dx()); i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(pred(dx()), isTrue, reason: reason);
      }

      // Shrink 12s -> 6s mid-coverage (phase 0.30 of 12s,
      // past the new 6s hStart 0.20): reset returns
      // band+title to coverage start together; when the
      // band then slides, title must already be 2/3.
      await t.pumpWidget(app(12, readyItems));
      expect(
        find.byKey(const ValueKey('multi_cover_ken_burns_transform')),
        findsOneWidget,
        reason: 'band mounted before shrink precondition',
      );
      await untilDx((v) => v == 0, 'band present');
      for (var i = 0; i < 36; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('1/3'), findsOneWidget);
      expect(dx(), closeTo(0, 0.01));
      await t.pumpWidget(app(6, readyItems));
      await t.pump();
      expect(find.text('1/3'), findsOneWidget, reason: 'reset title');
      expect(dx(), closeTo(0, 0.01), reason: 'reset band');
      await untilDx((v) => v < -30, 'slide after shrink');
      expect(
        find.text('2/3'),
        findsOneWidget,
        reason: 'sliding band title must not stay on old cover',
      );

      // Grow 6s -> 12s mid-handoff (phase >0.20): reset
      // returns title+band to coverage; old 6s watchdog
      // (armed ~1.2s in, 6.8s duration) must not advance
      // early during the following 6.6s.
      await t.pumpWidget(wrap(const SizedBox()));
      await t.pump();
      await t.pumpWidget(app(6, readyItems));
      await untilDx((v) => v < -30, 'handoff before grow');
      expect(find.text('2/3'), findsOneWidget);
      await t.pumpWidget(app(12, readyItems));
      await t.pump();
      expect(find.text('1/3'), findsOneWidget, reason: 'grow reset title');
      expect(dx(), closeTo(0, 0.01), reason: 'grow reset band');
      for (var i = 0; i < 64; i++) {
        await t.pump(const Duration(milliseconds: 100));
        expect(find.text('3/3'), findsNothing);
      }
      expect(find.text('1/3'), findsOneWidget);
      await t.pump(const Duration(milliseconds: 200));
      // 6.6s after grow: new coverage (6.5s) just ended, so
      // lead fires for 2/3 and slide barely started; an old
      // watchdog advance would have moved the index already.
      expect(find.text('3/3'), findsNothing);
      expect(find.text('2/3'), findsOneWidget);
      expect(dx(), greaterThan(-150));

      // Parked: period change must not release the park.
      await t.pumpWidget(wrap(const SizedBox()));
      await t.pump();
      await t.pumpWidget(app(6, parkedItems));
      await untilDx((v) => v < -130, 'parked slide started');
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      expect(find.text('2/3'), findsOneWidget);
      final parkedDx = dx();
      expect(parkedDx, lessThan(-340));
      await t.pumpWidget(app(12, parkedItems));
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      expect(find.text('2/3'), findsOneWidget, reason: 'park title kept');
      expect(find.text('1/3'), findsNothing);
      expect(dx(), closeTo(parkedDx, 0.01), reason: 'park not released');
      expect(t.takeException(), isNull);
      await t.pumpWidget(wrap(const SizedBox()));
      await t.pump();
    },
  );

  testWidgets(
    'rhythm hot-switch resets cycle; parked rhythm change keeps park',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('hero_rhythm');
      addTearDown(() => dir.deleteSync(recursive: true));
      final pngBytes = Uint8List.fromList([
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
      ]);
      final png = File('${dir.path}/cover.png')..writeAsBytesSync(pngBytes);
      FavoriteItem item(String id, String time, String cover) {
        final f = FavoriteItem(
          id: id,
          name: 'Fav $id',
          coverPath: cover,
          author: '',
          type: const ComicType(123),
          tags: const [],
        );
        f.time = time;
        return f;
      }

      final readyItems = [
        item('a', '2026-01-03', png.path),
        item('b', '2026-01-02', png.path),
        item('c', '2026-01-01', png.path),
      ];
      final parkedItems = [
        item('a', '2026-01-03', png.path),
        item('b', '2026-01-02', '${dir.path}/missing-b.png'),
        item('c', '2026-01-01', '${dir.path}/missing-c.png'),
      ];
      Widget app(MultiCoverRhythmPreset rhythm, List<FavoriteItem> items) =>
          wrap(
            LauncherHomePage.coreReadingForTesting(
              config: LauncherHomeConfig(
                heroSource: LauncherHeroSource.recentFavoriteGroups,
                heroCarouselAuto: true,
                heroCarouselIntervalSec: 6,
                heroCarouselTiming: LauncherHeroCarouselTiming.manual,
                heroKenBurns: true,
                heroKenBurnsSpeed: LauncherKenBurnsSpeed.fast,
                heroMultiCover: true,
                heroMultiCoverRhythm: rhythm,
              ),
              lastHistory: last,
              allFavorites: items,
            ),
          );
      double dx() {
        final f = find.byKey(const ValueKey('multi_cover_ken_burns_transform'));
        if (f.evaluate().isEmpty) return 0;
        return t.widget<Transform>(f).transform.getTranslation().x;
      }

      Future<void> untilDx(bool Function(double) pred, String reason) async {
        for (var i = 0; i < 200 && !pred(dx()); i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(pred(dx()), isTrue, reason: reason);
      }

      // classic7b -> longDisplay mid-handoff: atomic reset.
      await t.pumpWidget(app(MultiCoverRhythmPreset.classic7b, readyItems));
      await untilDx((v) => v < -30, 'handoff before rhythm switch');
      expect(find.text('2/3'), findsOneWidget);
      await t.pumpWidget(app(MultiCoverRhythmPreset.longDisplay, readyItems));
      await t.pump();
      expect(find.text('1/3'), findsOneWidget, reason: 'reset title');
      expect(dx(), closeTo(0, 0.01), reason: 'reset band');
      // longDisplay coverage 2.2s: still 1/3 at ~1.5s, then
      // slide with title already 2/3.
      for (var i = 0; i < 15; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('1/3'), findsOneWidget);
      await untilDx((v) => v < -30, 'slide after longDisplay');
      expect(find.text('2/3'), findsOneWidget);

      // longDisplay -> classic7b mid-handoff: atomic reset.
      await t.pumpWidget(app(MultiCoverRhythmPreset.classic7b, readyItems));
      await t.pump();
      expect(find.text('1/3'), findsOneWidget, reason: 'reset back title');
      expect(dx(), closeTo(0, 0.01), reason: 'reset back band');
      await untilDx((v) => v < -30, 'slide after classic7b');
      expect(find.text('2/3'), findsOneWidget);

      // Parked: rhythm change must not release the park.
      await t.pumpWidget(wrap(const SizedBox()));
      await t.pump();
      await t.pumpWidget(app(MultiCoverRhythmPreset.classic7b, parkedItems));
      await untilDx((v) => v < -130, 'parked slide started');
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      expect(find.text('2/3'), findsOneWidget);
      final parkedDx = dx();
      expect(parkedDx, lessThan(-340));
      await t.pumpWidget(app(MultiCoverRhythmPreset.longDisplay, parkedItems));
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      expect(find.text('2/3'), findsOneWidget, reason: 'park title kept');
      expect(dx(), closeTo(parkedDx, 0.01), reason: 'park not released');
      expect(t.takeException(), isNull);
      await t.pumpWidget(wrap(const SizedBox()));
      await t.pump();
    },
  );

  testWidgets('hero dots bounded with many favorites, no overflow', (t) async {
    final many = [
      for (var i = 0; i < 30; i++)
        fav('f$i', '2026-01-${(i % 28) + 1}'.padLeft(10, '0')),
    ];
    await t.pumpWidget(
      wrap(
        LauncherHomePage.coreReadingForTesting(
          config: const LauncherHomeConfig(
            heroSource: LauncherHeroSource.randomFavorites,
            heroCarouselCount: 0,
          ),
          lastHistory: last,
          allFavorites: many,
        ),
      ),
    );
    await t.pump();
    final dots = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key as ValueKey<String>).value.startsWith('core_reading_dot_'),
    );
    expect(dots.evaluate().length, lessThanOrEqualTo(9));
    expect(find.text('1/30'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test('ken burns: combined scale+pan, full cover, no blank edges', () {
    const size = Size(700, 300);
    for (final style in LauncherKenBurnsStyle.values) {
      for (var variant = 0; variant < 6; variant++) {
        var prevScale = -1.0;
        var scaleChanged = false;
        var panChanged = false;
        Offset? prevOffset;
        for (var i = 0; i <= 20; i++) {
          final tr = CoreReadingKenBurns.transformAt(
            i / 20,
            size,
            style,
            variant,
          );
          expect(tr.scale, greaterThanOrEqualTo(CoreReadingKenBurns.minScale));
          expect(tr.scale, lessThanOrEqualTo(CoreReadingKenBurns.maxScale));
          // No blank: pan never exceeds the excess zoom creates.
          expect(
            tr.offset.dx.abs(),
            lessThanOrEqualTo(size.width * (tr.scale - 1) / 2 + 0.001),
          );
          expect(
            tr.offset.dy.abs(),
            lessThanOrEqualTo(size.height * (tr.scale - 1) / 2 + 0.001),
          );
          if (prevScale > 0 && (tr.scale - prevScale).abs() > 0.001) {
            scaleChanged = true;
          }
          if (prevOffset != null && (tr.offset - prevOffset).distance > 0.5) {
            panChanged = true;
          }
          prevScale = tr.scale;
          prevOffset = tr.offset;
        }
        // True iOS path: zoom AND pan both move; panOnly is the
        // constant-scale exception (pan only, no breathing).
        expect(
          scaleChanged,
          style != LauncherKenBurnsStyle.panOnly,
          reason: '$style/$variant scale',
        );
        expect(panChanged, isTrue, reason: '$style/$variant pan');
      }
    }
    // Pan/zoom travel over the full-scan path is large (auto
    // starts/ends at the same corner scale by design, so
    // measure travel across the path, not just endpoints).
    var maxTravel = 0.0, minScale = double.infinity, maxScale = 0.0;
    final start = CoreReadingKenBurns.transformAt(
      0,
      size,
      LauncherKenBurnsStyle.auto,
      0,
    );
    for (var i = 0; i <= 20; i++) {
      final tr = CoreReadingKenBurns.transformAt(
        i / 20,
        size,
        LauncherKenBurnsStyle.auto,
        0,
      );
      final d = (tr.offset - start.offset).distance;
      if (d > maxTravel) maxTravel = d;
      if (tr.scale < minScale) minScale = tr.scale;
      if (tr.scale > maxScale) maxScale = tr.scale;
    }
    expect(maxTravel, greaterThan(60));
    expect(maxScale - minScale, greaterThan(0.15));
  });

  test('ken burns decode width sized to viewport x dpr x max scale', () {
    // Bucketed to 256px steps, capped for memory.
    expect(CoreReadingKenBurns.decodeWidthFor(const Size(700, 300), 2), 1920);
    expect(CoreReadingKenBurns.decodeWidthFor(const Size(701, 300), 2), 1920);
    expect(CoreReadingKenBurns.decodeWidthFor(const Size(4000, 2000), 3), 1920);
  });

  test('high-res cover url upgrade strips thumbnail size markers', () {
    expect(
      highResCoverUrl('https://x.fun/cover/1.jpg.328x422.jpg'),
      'https://x.fun/cover/1.jpg',
    );
    expect(
      highResCoverUrl('https://x.fun/cover_300x400.webp'),
      'https://x.fun/cover.webp',
    );
    expect(
      highResCoverUrl('https://x.fun/cover.jpg?w=300&h=400&token=a'),
      'https://x.fun/cover.jpg?token=a',
    );
    expect(highResCoverUrl('https://x.fun/cover.jpg'), isNull);
    expect(highResCoverUrl('file:///tmp/cover.jpg'), isNull);
  });

  test('recent reading keeps last-read when hero is not last-read', () {
    final older = hist('old1', 'Older Comic');
    List<String> ids(LauncherHeroSource src, {bool show = true}) =>
        LauncherHomePage.recentReadingItemsForTesting(
          heroSource: src,
          showHeroCard: show,
          lastHistory: last,
          recentHistories: [older],
          count: 4,
        ).map((h) => h.id).toList();
    // Hero = last read: shelf does not duplicate it.
    expect(ids(LauncherHeroSource.lastRead), ['old1']);
    // Carousel/favorites hero: last-read reappears first below.
    expect(ids(LauncherHeroSource.randomFavorites), ['last1', 'old1']);
    expect(ids(LauncherHeroSource.recentFavoriteGroups), ['last1', 'old1']);
    expect(ids(LauncherHeroSource.favoriteRecommend), ['last1', 'old1']);
    // Hero hidden: last-read still in Recent Reading.
    expect(ids(LauncherHeroSource.lastRead, show: false), ['last1', 'old1']);
  });

  test('path safety: traversal, absolute, symlink escape rejected', () async {
    final tmp = await Directory.systemTemp.createTemp('cover_safe');
    addTearDown(() => tmp.delete(recursive: true));
    final root = Directory('${tmp.path}/comic')..createSync();
    File('${root.path}/cover.jpg').writeAsBytesSync([1, 2, 3]);
    File('${tmp.path}/secret.jpg').writeAsBytesSync([9]);
    Link('${root.path}/link.jpg').createSync('${tmp.path}/secret.jpg');
    expect(await safeLocalImageFile(root.path, 'cover.jpg'), isNotNull);
    expect(await safeLocalImageFile(root.path, '../secret.jpg'), isNull);
    expect(await safeLocalImageFile(root.path, '%2e%2e/secret.jpg'), isNull);
    expect(await safeLocalImageFile(root.path, '/etc/passwd'), isNull);
    expect(await safeLocalImageFile(root.path, 'link.jpg'), isNull);
    expect(isRelativeLocalImagePath('../secret.jpg'), isFalse);
    expect(isRelativeLocalImagePath('cover.jpg'), isTrue);
    expect(isRelativeLocalImagePath('HTTPS://x/cover.jpg'), isFalse);
  });

  test('precache and card share ResizeImage cache key spec', () {
    const provider = NetworkImage('https://x/cover.jpg');
    final w = CoreReadingKenBurns.decodeWidthFor(const Size(700, 300), 2);
    final a = ResizeImage.resizeIfNeeded(w, null, provider);
    final b = ResizeImage.resizeIfNeeded(w, null, provider);
    expect(a, b);
    expect(a.hashCode, b.hashCode);
  });

  testWidgets('cover error does not stick after provider recovery', (
    tester,
  ) async {
    final bad = MemoryImage(Uint8List.fromList([0, 1, 2]));
    await tester.pumpWidget(
      MaterialApp(home: AnimatedImage(image: bad, width: 50, height: 50)),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byIcon(Icons.error), findsOneWidget);
    // 1x1 transparent PNG
    final good = MemoryImage(
      Uint8List.fromList([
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
    await tester.pumpWidget(
      MaterialApp(home: AnimatedImage(image: good, width: 50, height: 50)),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byIcon(Icons.error), findsNothing);
  });

  testWidgets('zero/tiny width shelves: no cacheWidth assert, no overflow', (
    t,
  ) async {
    // History with a cover so the Recent shelf builds AnimatedImage.
    final withCover = History.fromMap({
      'type': 1,
      'time': 1700000000000,
      'title': 'Covered',
      'subtitle': '',
      'cover': 'cover.jpg',
      'ep': 1,
      'page': 1,
      'id': 'cov1',
      'readEpisode': <String>[],
      'max_page': 10,
    });
    for (final width in [0.0, 60.0, 120.0, 160.0, 200.0, 240.0, 320.0]) {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: width,
                child: LauncherHomePage.coreReadingForTesting(
                  config: const LauncherHomeConfig(
                    heroSource: LauncherHeroSource.randomFavorites,
                    heroCarouselCount: 0,
                  ),
                  lastHistory: withCover,
                  allFavorites: [
                    for (var i = 0; i < 12; i++) fav('f$i', '2026-01-01'),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      expect(t.takeException(), isNull, reason: 'width=$width');
    }
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 25)); // flush image retry timers
    t.takeException();
    // Direct: cacheWidth <= 0 must not assert.
    await t.pumpWidget(
      MaterialApp(
        home: AnimatedImage(
          image: MemoryImage(Uint8List.fromList([0])),
          cacheWidth: 0,
          cacheHeight: -1,
          width: 10,
          height: 10,
        ),
      ),
    );
    await t.pump(const Duration(seconds: 25));
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'centered peek: 4 slots, layout hot-switch, parked, manual prev',
    (t) async {
      final dir = Directory.systemTemp.createTempSync('hero_centered');
      addTearDown(() => dir.deleteSync(recursive: true));
      final pngBytes = Uint8List.fromList([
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
      ]);
      final png = File('${dir.path}/cover.png')..writeAsBytesSync(pngBytes);
      FavoriteItem item(String id, String time, String cover) {
        final f = FavoriteItem(
          id: id,
          name: 'Fav $id',
          coverPath: cover,
          author: '',
          type: const ComicType(123),
          tags: const [],
        );
        f.time = time;
        return f;
      }

      final readyItems = [
        item('a', '2026-01-03', png.path),
        item('b', '2026-01-02', png.path),
        item('c', '2026-01-01', png.path),
      ];
      final parkedItems = [
        item('a', '2026-01-03', png.path),
        item('b', '2026-01-02', '${dir.path}/missing-b.png'),
        item('c', '2026-01-01', '${dir.path}/missing-c.png'),
      ];
      Widget app(
        MultiCoverLayoutMode layout,
        List<FavoriteItem> items, {
        int count = 2,
      }) => wrap(
        LauncherHomePage.coreReadingForTesting(
          config: LauncherHomeConfig(
            heroSource: LauncherHeroSource.recentFavoriteGroups,
            heroCarouselAuto: true,
            heroCarouselIntervalSec: 6,
            heroCarouselTiming: LauncherHeroCarouselTiming.manual,
            heroKenBurns: true,
            heroKenBurnsSpeed: LauncherKenBurnsSpeed.fast,
            heroMultiCover: true,
            heroMultiCoverCount: count,
            heroMultiCoverLayout: layout,
            heroMultiCoverSideDim: MultiCoverSideDim.soft,
          ),
          lastHistory: last,
          allFavorites: items,
        ),
      );
      double dx() {
        final f = find.byKey(const ValueKey('multi_cover_ken_burns_transform'));
        if (f.evaluate().isEmpty) return 0;
        return t.widget<Transform>(f).transform.getTranslation().x;
      }

      Future<void> untilDx(bool Function(double) pred, String reason) async {
        for (var i = 0; i < 200 && !pred(dx()); i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(pred(dx()), isTrue, reason: reason);
      }

      MultiCoverKenBurns band() =>
          t.widget<MultiCoverKenBurns>(find.byType(MultiCoverKenBurns));

      // Centered supplies exactly 4 slots for count 2 and 3;
      // dim overlays render for the side wings.
      for (final count in [2, 3]) {
        await t.pumpWidget(
          app(MultiCoverLayoutMode.centeredPeek, readyItems, count: count),
        );
        await untilDx((v) => v < -100, 'centered band mounted count=$count');
        expect(band().providers.length, 4, reason: 'count=$count');
        expect(band().layoutMode, MultiCoverLayoutMode.centeredPeek);
        expect(find.byKey(const ValueKey('multi_cover_dim_0')), findsWidgets);
        await t.pumpWidget(wrap(const SizedBox()));
        await t.pump();
      }

      // Layout hot-switch mid-handoff: atomic reset, title
      // and band agree from coverage start.
      await t.pumpWidget(app(MultiCoverLayoutMode.leftAligned, readyItems));
      await untilDx((v) => v < -30, 'left handoff before switch');
      expect(find.text('2/3'), findsOneWidget);
      await t.pumpWidget(app(MultiCoverLayoutMode.centeredPeek, readyItems));
      await t.pump();
      expect(find.text('1/3'), findsOneWidget, reason: 'reset title');
      // Centered coverage start ox = W/2 - 0.86*1.5*tileW < 0.
      expect(dx(), lessThan(-100), reason: 'centered reset band');
      final resetDx = dx();
      await t.pump(const Duration(milliseconds: 500));
      expect(dx(), isNot(closeTo(resetDx, 0.001)), reason: 'band moving');

      // Manual previous from centered: wraps to last, no stall.
      await t.tap(find.byIcon(Icons.chevron_left));
      await t.pump();
      expect(find.text('3/3'), findsOneWidget, reason: 'manual prev title');
      final prevDx = dx();
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(dx(), isNot(closeTo(prevDx, 0.001)), reason: 'prev band runs');
      expect(t.takeException(), isNull);

      // Parked centered: layout change keeps park + title.
      await t.pumpWidget(wrap(const SizedBox()));
      await t.pump();
      await t.pumpWidget(app(MultiCoverLayoutMode.centeredPeek, parkedItems));
      await untilDx((v) => v < -200, 'centered parked slide started');
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      expect(find.text('2/3'), findsOneWidget);
      final parkedDx = dx();
      expect(parkedDx, lessThan(-340));
      await t.pumpWidget(app(MultiCoverLayoutMode.leftAligned, parkedItems));
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      expect(find.text('2/3'), findsOneWidget, reason: 'park title kept');
      // Layout switch changes the ox formula, so dx jumps to
      // the left-aligned parked end frame; the park itself
      // must not release: dx stays put and title holds.
      final switchedDx = dx();
      expect(switchedDx, lessThan(-340));
      expect(switchedDx, isNot(closeTo(parkedDx, 1)));
      await t.pump(const Duration(seconds: 2));
      expect(dx(), closeTo(switchedDx, 0.01), reason: 'park not released');
      expect(find.text('2/3'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(wrap(const SizedBox()));
      await t.pump(const Duration(seconds: 25)); // flush timers
      t.takeException();
    },
  );

  test('stage4: favorite filter, provider fallback, failure cache', () async {
    LocalManager().path = '';
    FavoriteItem favOf(String id, String cover, ComicType type) {
      final f = FavoriteItem(
        id: id,
        name: 'Fav $id',
        coverPath: cover,
        author: '',
        type: type,
        tags: const [],
      );
      f.time = '2026-01-01';
      return f;
    }

    // Usability gate: empty id / empty cover / deleted local out;
    // unregistered source type kept while no source is loaded.
    expect(
      LauncherHomePage.isUsableFavoriteForTesting(
        favOf('', 'https://example.com/a.jpg', const ComicType(123)),
      ),
      isFalse,
    );
    expect(
      LauncherHomePage.isUsableFavoriteForTesting(
        favOf('a', '', const ComicType(123)),
      ),
      isFalse,
    );
    expect(
      LauncherHomePage.isUsableFavoriteForTesting(
        favOf('gone', 'cover.jpg', ComicType.local),
      ),
      isFalse,
      reason: 'deleted local favorite',
    );
    expect(
      LauncherHomePage.isUsableFavoriteForTesting(
        favOf('a', 'https://example.com/a.jpg', const ComicType(123)),
      ),
      isTrue,
    );

    History histOf(String cover) => History.fromMap({
      'type': 123,
      'time': 1700000000000,
      'title': 'T',
      'subtitle': '',
      'cover': cover,
      'ep': 1,
      'page': 1,
      'id': 'a',
      'readEpisode': <String>[],
      'max_page': 10,
    });
    HeroDisplayData heroOf(String cover, History? h) => HeroDisplayData(
      id: 'a',
      sourceKey: 'Unknown:123',
      title: 'T',
      cover: cover,
      hasProgress: false,
      historyItem: h,
    );
    // History cover empty + favorite cover present: Cached fallback.
    expect(
      heroOf('https://example.com/a.jpg', histOf('')).imageProviderFor(),
      isA<CachedImageProvider>(),
    );
    // History cover present wins, even when hero cover is empty.
    expect(
      heroOf('', histOf('https://example.com/h.jpg')).imageProviderFor(),
      isA<HistoryImageProvider>(),
    );
    // Both empty: null, no provider constructed.
    expect(heroOf('', histOf('')).imageProviderFor(), isNull);
    expect(heroOf('', null).imageProviderFor(), isNull);

    // First-chapter failure is not cached permanently.
    final hero = HeroDisplayData(
      id: 'stage4-retry',
      sourceKey: 'stage4_no_such_source',
      title: 'T',
      cover: 'https://example.com/a.jpg',
      hasProgress: false,
    );
    final first = hero.firstChapterImage();
    expect(await first, isNull);
    final second = hero.firstChapterImage();
    expect(identical(first, second), isFalse, reason: 'failure evicted');
    expect(await second, isNull);
  });

  testWidgets('stage4: handoff overlay meta from next comic only', (t) async {
    final dir = Directory.systemTemp.createTempSync('stage4_meta');
    addTearDown(() => dir.deleteSync(recursive: true));
    final png = File('${dir.path}/cover.png')
      ..writeAsBytesSync(
        Uint8List.fromList([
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

    final a = item('a', '2026-01-03');
    final b = item('b', '2026-01-02');
    final c = item('c', '2026-01-01');
    // Only b has meta: group (favoriteGroups) + chapter/progress
    // (matching lastHistory). a, the outgoing comic, has none.
    final matchingB = History.fromMap({
      'type': 123,
      'time': 1700000000000,
      'title': 'Fav b',
      'subtitle': 'MetaChapter',
      'cover': '',
      'ep': 2,
      'page': 5,
      'id': 'b',
      'readEpisode': <String>[],
      'max_page': 10,
    });
    await t.pumpWidget(
      wrap(
        LauncherHomePage.coreReadingForTesting(
          config: const LauncherHomeConfig(
            heroSource: LauncherHeroSource.recentFavoriteGroups,
            heroCarouselAuto: true,
            heroCarouselIntervalSec: 6,
            heroCarouselTiming: LauncherHeroCarouselTiming.manual,
            heroKenBurns: true,
            heroMultiCover: true,
            heroMultiCoverCount: 2,
          ),
          lastHistory: matchingB,
          allFavorites: [a, b, c],
          favoriteGroups: {
            'MetaGroup': [b],
          },
        ),
      ),
    );
    // Drive into handoff (title switches to 2/3 at lead).
    for (var i = 0; i < 200 && find.text('2/3').evaluate().isEmpty; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('2/3'), findsOneWidget, reason: 'handoff reached');
    expect(t.takeException(), isNull);
    expect(find.textContaining('MetaGroup'), findsWidgets);
    expect(find.textContaining('MetaChapter'), findsWidgets);
    await t.pumpWidget(wrap(const SizedBox()));
    await t.pump(const Duration(seconds: 25));
    t.takeException();
  });
}
