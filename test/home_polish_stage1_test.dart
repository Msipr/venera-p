import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/settings/settings_framework.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(String key, String title) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: title,
  cover: '',
  inFavorite: true,
  hasProgress: true,
  totalReadSeconds: 3600,
  maxSourceTier: 3,
);

TopicSnapshot _snapshot() {
  final albums = [
    for (var a = 0; a < 4; a++)
      TopicAlbum(
        id: 'auto:tag:t$a',
        title: 'Topic $a',
        kind: TopicKind.tag,
        works: [for (var i = 0; i < 5; i++) _work('src$a@$i', 'Work $a-$i')],
        favoriteCount: 2,
        totalReadSeconds: 3600,
        isPinned: a == 0,
      ),
  ];
  return (
    works: [for (final a in albums) ...a.works],
    autoAlbums: albums,
    smartAlbums: const <TopicAlbum>[],
    customAlbums: const <TopicAlbum>[],
    knownKeys: {
      for (final a in albums)
        for (final w in a.works) w.workKey,
    },
    aliasLookup: const {},
    candidates: const [],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('config defaults, roundtrip, unknown fallback, copyWith', () {
    const c = LauncherHomeConfig();
    expect(c.heroHeightTier, HeroHeightTier.standard);
    expect(c.auxiliaryInfoMode, AuxiliaryInfoMode.expanded);
    expect(c.topicsShelfStyle, TopicsShelfStyle.compactGrid);
    final changed = c.copyWith(
      heroHeightTier: HeroHeightTier.tall,
      auxiliaryInfoMode: AuxiliaryInfoMode.hidden,
      topicsShelfStyle: TopicsShelfStyle.immersive,
    );
    final restored = LauncherHomeConfig.fromJson(
      jsonDecode(jsonEncode(changed.toJson())),
    );
    expect(restored.heroHeightTier, HeroHeightTier.tall);
    expect(restored.auxiliaryInfoMode, AuxiliaryInfoMode.hidden);
    expect(restored.topicsShelfStyle, TopicsShelfStyle.immersive);
    final bad = LauncherHomeConfig.fromJson({
      'heroHeightTier': 'huge',
      'auxiliaryInfoMode': 42,
      'topicsShelfStyle': null,
    });
    expect(bad.heroHeightTier, HeroHeightTier.standard);
    expect(bad.auxiliaryInfoMode, AuxiliaryInfoMode.expanded);
    expect(bad.topicsShelfStyle, TopicsShelfStyle.compactGrid);
    // LauncherHomeConfig has no ==/hashCode override (pre-existing);
    // copyWith identity of untouched fields is the contract.
    expect(changed.copyWith().heroHeightTier, HeroHeightTier.tall);
  });

  test('hero height standard vectors unchanged, tall formula', () {
    final vectors = {
      360.0: 225.0,
      480.0: 300.0,
      520.0: 325.0,
      600.0: 375.0,
      720.0: 440.0,
      900.0: 440.0,
      1100.0: 440.0,
    };
    vectors.forEach((w, h) => expect(coreReadingHeroCoverHeight(w), h));
    expect(coreReadingHeroCoverHeight(0), 220);
    expect(coreReadingHeroCoverHeight(double.nan), 220);
    for (final w in [312.0, 370.0, 452.0, 528.0, 720.0, 900.0]) {
      final tall = coreReadingHeroCoverHeight(w, tier: HeroHeightTier.tall);
      expect(tall, (w / 1.15).clamp(320.0, 560.0), reason: '$w');
      expect(tall, greaterThan(coreReadingHeroCoverHeight(w)), reason: '$w');
    }
    expect(coreReadingHeroCoverHeight(0, tier: HeroHeightTier.tall), 320);
    expect(
      coreReadingHeroCoverHeight(double.infinity, tier: HeroHeightTier.tall),
      320,
    );
    // Narrow multi-cover fallback untouched by tier.
    expect(
      resolveEffectiveMultiCover(
        configuredMultiCover: true,
        itemCount: 3,
        availableWidth: 200,
        layoutMode: MultiCoverLayoutMode.leftAligned,
        multiCoverCount: 3,
      ),
      isFalse,
    );
  });

  test('classic shelf card width peek', () {
    // Inputs are shelf inner widths (viewport - page/region padding).
    for (final w in [312.0, 404.0, 480.0, 672.0, 1052.0]) {
      final card = topicsShelfClassicCardWidth(w);
      expect(card, inInclusiveRange(200, 260), reason: '$w');
      final full = (w + 8) ~/ (card + 8);
      final remainder = w - full * (card + 8);
      // Next card peek is either a clear 40-56 sliver (narrow)
      // or a substantial partial, never a >88% fake cut.
      expect(remainder, greaterThan(0), reason: '$w');
      expect(remainder / card, lessThan(0.88), reason: '$w r=$remainder');
      if (w == 312) expect(remainder, inInclusiveRange(40, 56));
    }
    expect(topicsShelfClassicCardWidth(200), 200);
    expect(topicsShelfClassicCardWidth(180), 180);
  });

  Future<void> pumpHome(
    WidgetTester tester,
    LauncherHomeConfig config,
    LauncherHomePageMode mode,
  ) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    appdata.settings['launcherHomeConfig'] = config.toJson();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LauncherHomePage(mode: mode)),
      ),
    );
    await tester.pump();
  }

  testWidgets('auxiliary expanded/folded/hidden + rightPane degrade', (
    tester,
  ) async {
    await pumpHome(
      tester,
      const LauncherHomeConfig(),
      LauncherHomePageMode.single,
    );
    expect(find.text('Auxiliary Information'), findsOneWidget);
    expect(find.text('Recent Activity'), findsOneWidget);

    await pumpHome(
      tester,
      const LauncherHomeConfig(auxiliaryInfoMode: AuxiliaryInfoMode.folded),
      LauncherHomePageMode.single,
    );
    expect(find.byKey(const ValueKey('auxiliary_info_folded')), findsOneWidget);
    expect(find.text('Recent Activity'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('auxiliary_info_folded')));
    await tester.pump();
    expect(find.text('Recent Activity'), findsOneWidget);
    // Session expand does not rewrite persisted config.
    final stored = LauncherHomeConfig.fromJson(
      appdata.settings['launcherHomeConfig'],
    );
    expect(stored.auxiliaryInfoMode, AuxiliaryInfoMode.folded);

    await pumpHome(
      tester,
      const LauncherHomeConfig(auxiliaryInfoMode: AuxiliaryInfoMode.hidden),
      LauncherHomePageMode.single,
    );
    expect(find.text('Auxiliary Information'), findsNothing);
    expect(find.text('Recent Activity'), findsNothing);

    await pumpHome(
      tester,
      const LauncherHomeConfig(auxiliaryInfoMode: AuxiliaryInfoMode.hidden),
      LauncherHomePageMode.rightPane,
    );
    expect(find.byKey(const ValueKey('auxiliary_info_folded')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shelf 4 styles x widths x scaler zero overflow', (tester) async {
    for (final style in TopicsShelfStyle.values) {
      for (final width in [200.0, 360.0, 452.0, 720.0, 1100.0]) {
        for (final scaler in [1.0, 1.3]) {
          tester.view.physicalSize = Size(width, 1200);
          tester.view.devicePixelRatio = 1;
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 1200),
                  textScaler: TextScaler.linear(scaler),
                ),
                child: Scaffold(
                  body: SingleChildScrollView(
                    child: LauncherHomePage.coreReadingForTesting(
                      config: LauncherHomeConfig(topicsShelfStyle: style),
                      topicSnapshot: _snapshot(),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(
            find.byKey(const ValueKey('topics_shelf_list')),
            findsOneWidget,
            reason: '$style $width $scaler',
          );
          if (width >= 360) {
            expect(
              find.byKey(const ValueKey('topics_shelf_shuffle')),
              findsOneWidget,
            );
          }
          expect(find.byType(BackdropFilter), findsNothing);
          expect(
            tester.takeException(),
            isNull,
            reason: '$style $width $scaler',
          );
          if (style == TopicsShelfStyle.classic && scaler == 1.0) {
            expect(
              tester
                  .getSize(find.byKey(const ValueKey('topics_shelf_list')))
                  .height,
              118,
            );
          }
        }
      }
    }
    addTearDown(tester.view.reset);
  });

  testWidgets('shelf horizontal drag scrolls', (tester) async {
    tester.view.physicalSize = const Size(360, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: LauncherHomePage.coreReadingForTesting(
              config: const LauncherHomeConfig(
                topicsShelfStyle: TopicsShelfStyle.classic,
              ),
              topicSnapshot: _snapshot(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final list = find.byKey(const ValueKey('topics_shelf_list'));
    final before = tester.getTopLeft(
      find.byKey(const ValueKey('topics_shelf_auto:tag:t0')),
    );
    await tester.drag(list, const Offset(-160, 0));
    await tester.pumpAndSettle();
    final after = tester.getTopLeft(
      find.byKey(const ValueKey('topics_shelf_auto:tag:t0')),
    );
    expect(after.dx, lessThan(before.dx));
    expect(tester.takeException(), isNull);
  });

  test('appearance entries + search registry, no forbidden literal', () {
    final appearance = File(
      'lib/pages/settings/appearance.dart',
    ).readAsStringSync();
    expect(appearance.contains('hero_height_tier_setting'), isTrue);
    expect(appearance.contains('auxiliary_info_mode_setting'), isTrue);
    expect(appearance.contains('topics_shelf_style_setting'), isTrue);
    expect(appearance.contains('Reading Stats'), isFalse);
    final titles = settingsSearchRegistry.map((e) => e.titleKey).toSet();
    expect(
      titles,
      containsAll(['Hero height', 'Auxiliary info', 'Topics shelf style']),
    );
    expect(math.max(1, 2), 2);
  });

  test('translation new keys exactly 3 zones', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final key in [
      'Hero height',
      'Auxiliary info',
      'Topics shelf style',
      'Tall',
      'Expanded',
      'Folded',
      'Classic',
      'Slanted',
      'Vertical slice',
      'Immersive',
    ]) {
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
      for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
        expect((decoded[zone] as Map).containsKey(key), isTrue);
      }
    }
  });
}
