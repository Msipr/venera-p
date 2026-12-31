import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/settings/settings_framework.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

History _hist() => History.fromMap({
  'type': ComicType.local.value,
  'time': 1700000000000,
  'title': 'Layout Comic With A Long Title',
  'subtitle': '',
  'cover': '',
  'ep': 1,
  'page': 1,
  'id': '1',
  'readEpisode': <String>[],
  'max_page': 10,
});

const _meta = {
  'local@1': ComicMetaRecord(
    sourceKey: 'local',
    comicId: '1',
    author: 'Layout Author',
    description: 'Layout description text that is fairly long',
    tags: {
      'genre': ['Campus', 'Drama', 'Slice', 'Extra'],
    },
    sourceTier: 3,
  ),
};

Future<void> _pump(
  WidgetTester tester, {
  required HeroSingleCoverLayout layout,
  HeroMetaPlacement placement = HeroMetaPlacement.overlayTopLeft,
  double width = 600,
  bool multiCover = false,
}) async {
  tester.view.physicalSize = const Size(1200, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: width,
            child: LauncherHomePage.coreReadingForTesting(
              config: LauncherHomeConfig(
                showTopicsShelf: false,
                heroMultiCover: multiCover,
                heroSingleCoverLayout: layout,
                heroMetaPlacement: placement,
                heroMetaShowAuthor: true,
                heroMetaShowTags: true,
                heroMetaShowDescription: true,
              ),
              lastHistory: _hist(),
              metaByKey: _meta,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('layout defaults, roundtrip, illegal fallback', () {
    const config = LauncherHomeConfig();
    expect(config.heroSingleCoverLayout, HeroSingleCoverLayout.classicBanner);
    for (final layout in HeroSingleCoverLayout.values) {
      final restored = LauncherHomeConfig.fromJson(
        jsonDecode(
          jsonEncode(config.copyWith(heroSingleCoverLayout: layout).toJson()),
        ),
      );
      expect(restored.heroSingleCoverLayout, layout);
    }
    expect(HeroSingleCoverLayout.values.length, 3);
    expect(
      LauncherHomeConfig.fromJson({
        'heroSingleCoverLayout': 'bogus',
      }).heroSingleCoverLayout,
      HeroSingleCoverLayout.classicBanner,
    );
  });

  test('effective layout gating and breakpoints', () {
    HeroSingleCoverLayout resolve(
      HeroSingleCoverLayout configured,
      double width, {
      bool multi = false,
    }) => resolveEffectiveSingleCoverLayout(
      configured: configured,
      isMultiCoverActive: multi,
      availableWidth: width,
    );
    expect(
      resolve(HeroSingleCoverLayout.portraitSplit, 800, multi: true),
      HeroSingleCoverLayout.classicBanner,
    );
    expect(
      resolve(HeroSingleCoverLayout.centeredPoster, 800, multi: true),
      HeroSingleCoverLayout.classicBanner,
    );
    expect(
      resolve(HeroSingleCoverLayout.portraitSplit, 339),
      HeroSingleCoverLayout.classicBanner,
    );
    expect(
      resolve(HeroSingleCoverLayout.portraitSplit, 340),
      HeroSingleCoverLayout.portraitSplit,
    );
    expect(
      resolve(HeroSingleCoverLayout.centeredPoster, 259),
      HeroSingleCoverLayout.classicBanner,
    );
    expect(
      resolve(HeroSingleCoverLayout.centeredPoster, 260),
      HeroSingleCoverLayout.centeredPoster,
    );
    expect(
      resolve(HeroSingleCoverLayout.classicBanner, 200),
      HeroSingleCoverLayout.classicBanner,
    );
  });

  testWidgets('portrait split routes overlay meta right, zero overflow', (
    tester,
  ) async {
    await _pump(
      tester,
      layout: HeroSingleCoverLayout.portraitSplit,
      width: 340,
    );
    expect(
      find.byKey(const ValueKey('hero_layout_portrait_split')),
      findsOneWidget,
    );
    final slot = find.byKey(const ValueKey('core_reading_hero_meta_slot'));
    expect(slot, findsOneWidget);
    expect(find.text('Layout Author'), findsOneWidget);
    expect(find.text('Campus'), findsOneWidget);
    // Routed into the right info column, not a cover capsule.
    expect(tester.getTopLeft(slot).dx, greaterThan(150));
    expect(
      find.byKey(const ValueKey('core_reading_read_button')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('portrait belowCard keeps single external slot', (tester) async {
    await _pump(
      tester,
      layout: HeroSingleCoverLayout.portraitSplit,
      placement: HeroMetaPlacement.belowCard,
      width: 600,
    );
    expect(
      find.byKey(const ValueKey('hero_layout_portrait_split')),
      findsOneWidget,
    );
    final slot = find.byKey(const ValueKey('core_reading_hero_meta_slot'));
    expect(slot, findsOneWidget);
    final card = find.byKey(const ValueKey('hero_card_local@1'));
    expect(tester.getTopLeft(slot).dy, greaterThan(tester.getTopLeft(card).dy));
    expect(find.text('Layout Author'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('portrait off shows no meta slot', (tester) async {
    await _pump(
      tester,
      layout: HeroSingleCoverLayout.portraitSplit,
      placement: HeroMetaPlacement.off,
      width: 600,
    );
    expect(
      find.byKey(const ValueKey('hero_layout_portrait_split')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('core_reading_hero_meta_slot')),
      findsNothing,
    );
    expect(find.text('Layout Author'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('centered poster renders and narrow falls back', (tester) async {
    await _pump(
      tester,
      layout: HeroSingleCoverLayout.centeredPoster,
      width: 360,
    );
    expect(
      find.byKey(const ValueKey('hero_layout_centered_poster')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await _pump(
      tester,
      layout: HeroSingleCoverLayout.centeredPoster,
      width: 240,
    );
    expect(
      find.byKey(const ValueKey('hero_layout_centered_poster')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('hero_layout_portrait_split')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('multi-cover on with single comic still portrait', (
    tester,
  ) async {
    await _pump(
      tester,
      layout: HeroSingleCoverLayout.portraitSplit,
      width: 600,
      multiCover: true,
    );
    expect(
      find.byKey(const ValueKey('hero_layout_portrait_split')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('appearance layout visible with multi-cover and persists', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 8000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    appdata.settings['launcherHomeEnabled'] = true;
    appdata.settings['launcherHomeConfig'] = const LauncherHomeConfig(
      heroMultiCover: true,
    ).toJson();
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AppearanceSettings())),
    );
    await tester.pump();
    expect(find.text('Single-cover layout'), findsOneWidget);
    await tester.ensureVisible(find.text('Single-cover layout'));
    await tester.pump();
    await tester.tap(find.text('Classic banner'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Portrait split').last);
    await tester.pump();
    final saved = LauncherHomeConfig.fromJson(
      appdata.settings['launcherHomeConfig'],
    );
    expect(saved.heroSingleCoverLayout, HeroSingleCoverLayout.portraitSplit);
    expect(saved.heroMultiCover, isTrue);
    expect(tester.takeException(), isNull);
  });

  test('search and translation keys', () {
    final hits = searchSettings('竖向分栏');
    expect(
      hits.any(
        (e) => e.titleKey == 'Single-cover layout' && e.categoryId == 'homeNav',
      ),
      isTrue,
    );
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Single-cover layout',
      'Classic banner',
      'Portrait split',
      'Centered poster',
      'Applied when showing a single cover (Multi-Cover off or single comic)',
    ];
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[section] as Map<String, dynamic>;
      for (final key in keys) {
        expect(map.containsKey(key), isTrue, reason: '$section $key');
      }
    }
    final en = decoded['en_US'] as Map<String, dynamic>;
    expect(en['单封面布局'], 'Single-cover layout');
    expect(en['竖向分栏'], 'Portrait split');
    expect(en['居中海报'], 'Centered poster');
    // Zero duplicate keys per section (raw scan).
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      final start = raw.indexOf('"$section"');
      final next = section == 'en_US'
          ? raw.length
          : raw.indexOf(section == 'zh_CN' ? '"zh_TW"' : '"en_US"', start + 1);
      final body = raw.substring(start, next);
      for (final key in keys) {
        expect(
          '"$key":'.allMatches(body).length,
          1,
          reason: '$section duplicate $key',
        );
      }
    }
  });
}
