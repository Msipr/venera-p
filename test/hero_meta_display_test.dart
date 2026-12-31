import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/settings/settings_framework.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

History _hist() => History.fromMap({
  'type': ComicType.local.value,
  'time': 1700000000000,
  'title': 'Meta Comic',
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
    author: 'Meta Author',
    description: 'Meta description text',
    tags: {
      'genre': ['Campus', 'Drama', 'Slice', 'Extra'],
      'language': ['Chinese'],
    },
    sourceTier: 3,
  ),
};

Future<void> _pump(
  WidgetTester tester, {
  required HeroMetaPlacement placement,
  double width = 600,
  bool showAuthor = true,
  bool showTags = true,
  bool showDescription = true,
}) async {
  tester.view.physicalSize = const Size(1000, 1600);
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
                heroMetaPlacement: placement,
                heroMetaShowAuthor: showAuthor,
                heroMetaShowTags: showTags,
                heroMetaShowDescription: showDescription,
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

  test('placement/config defaults, roundtrip, illegal fallback', () {
    const config = LauncherHomeConfig();
    expect(config.heroMetaPlacement, HeroMetaPlacement.off);
    expect(config.heroMetaShowAuthor, isTrue);
    expect(config.heroMetaShowTags, isTrue);
    expect(config.heroMetaShowDescription, isFalse);
    for (final placement in HeroMetaPlacement.values) {
      final changed = config.copyWith(
        heroMetaPlacement: placement,
        heroMetaShowAuthor: false,
        heroMetaShowTags: false,
        heroMetaShowDescription: true,
      );
      final restored = LauncherHomeConfig.fromJson(
        jsonDecode(jsonEncode(changed.toJson())),
      );
      expect(restored.heroMetaPlacement, placement);
      expect(restored.heroMetaShowAuthor, isFalse);
      expect(restored.heroMetaShowTags, isFalse);
      expect(restored.heroMetaShowDescription, isTrue);
    }
    expect(HeroMetaPlacement.values.length, 9);
    expect(
      LauncherHomeConfig.fromJson({
        'heroMetaPlacement': 'bogus',
      }).heroMetaPlacement,
      HeroMetaPlacement.off,
    );
    expect(HeroMetaPlacement.overlayCenter.isOverlay, isTrue);
    expect(HeroMetaPlacement.belowCard.isExternal, isTrue);
  });

  test('resolve injects meta and falls back to favorite fields', () {
    final fav = FavoriteItem(
      id: '1',
      name: 'Fav Comic',
      coverPath: 'cover.jpg',
      author: 'Fav Author',
      type: ComicType.local,
      tags: const ['FavTag'],
    );
    final fallback = LauncherHomePage.resolveHeroListForTesting(
      heroSource: LauncherHeroSource.favoriteRecommend,
      allFavorites: [fav],
    );
    expect(fallback.single.author, 'Fav Author');
    expect(fallback.single.tags, ['FavTag']);

    final withMeta = LauncherHomePage.resolveHeroListForTesting(
      heroSource: LauncherHeroSource.favoriteRecommend,
      allFavorites: [fav],
      metaByKey: _meta,
    );
    expect(withMeta.single.author, 'Meta Author');
    expect(withMeta.single.tags, ['Campus', 'Drama', 'Slice', 'Extra']);
    expect(withMeta.single.description, 'Meta description text');
  });

  testWidgets('off hides slot', (tester) async {
    await _pump(tester, placement: HeroMetaPlacement.off);
    expect(
      find.byKey(const ValueKey('core_reading_hero_meta_slot')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('six overlay anchors render IgnorePointer aligned', (
    tester,
  ) async {
    final expected = {
      HeroMetaPlacement.overlayTopLeft: Alignment.topLeft,
      HeroMetaPlacement.overlayTopCenter: Alignment.topCenter,
      HeroMetaPlacement.overlayTopRight: Alignment.topRight,
      HeroMetaPlacement.overlayCenterLeft: Alignment.centerLeft,
      HeroMetaPlacement.overlayCenter: Alignment.center,
      HeroMetaPlacement.overlayCenterRight: Alignment.centerRight,
    };
    for (final entry in expected.entries) {
      await _pump(tester, placement: entry.key);
      final slot = find.byKey(const ValueKey('core_reading_hero_meta_slot'));
      expect(slot, findsOneWidget, reason: '${entry.key}');
      expect(find.text('Meta Author'), findsOneWidget);
      expect(
        find.ancestor(of: slot, matching: find.byType(IgnorePointer)),
        findsWidgets,
      );
      final align = tester.widget<Align>(
        find.ancestor(of: slot, matching: find.byType(Align)).first,
      );
      expect(align.alignment, entry.value, reason: '${entry.key}');
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('narrow width hides overlay and external without overflow', (
    tester,
  ) async {
    for (final placement in [
      HeroMetaPlacement.overlayTopLeft,
      HeroMetaPlacement.aboveCard,
      HeroMetaPlacement.belowCard,
    ]) {
      await _pump(tester, placement: placement, width: 180);
      expect(
        find.byKey(const ValueKey('core_reading_hero_meta_slot')),
        findsNothing,
        reason: '$placement',
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('above/below positions and field toggles', (tester) async {
    await _pump(tester, placement: HeroMetaPlacement.aboveCard);
    var slot = find.byKey(const ValueKey('core_reading_hero_meta_slot'));
    var card = find.byKey(const ValueKey('hero_card_local@1'));
    expect(slot, findsOneWidget);
    expect(tester.getTopLeft(slot).dy, lessThan(tester.getTopLeft(card).dy));

    await _pump(
      tester,
      placement: HeroMetaPlacement.belowCard,
      showAuthor: false,
      showDescription: false,
    );
    slot = find.byKey(const ValueKey('core_reading_hero_meta_slot'));
    card = find.byKey(const ValueKey('hero_card_local@1'));
    expect(slot, findsOneWidget);
    expect(tester.getTopLeft(slot).dy, greaterThan(tester.getTopLeft(card).dy));
    expect(find.text('Meta Author'), findsNothing);
    expect(find.text('Meta description text'), findsNothing);
    expect(find.text('Campus'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('appearance switches show when enabled and persist', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    appdata.settings['launcherHomeEnabled'] = true;
    appdata.settings['launcherHomeConfig'] = const LauncherHomeConfig(
      heroMetaPlacement: HeroMetaPlacement.overlayTopLeft,
    ).toJson();
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AppearanceSettings())),
    );
    await tester.pump();
    expect(find.text('Core Reading metadata display'), findsOneWidget);
    expect(find.text('Show author'), findsOneWidget);
    expect(find.text('Show tags'), findsOneWidget);
    expect(find.text('Show description'), findsOneWidget);
    await tester.tap(find.text('Show author'));
    await tester.pump();
    final saved = LauncherHomeConfig.fromJson(
      appdata.settings['launcherHomeConfig'],
    );
    expect(saved.heroMetaPlacement, HeroMetaPlacement.overlayTopLeft);
    expect(saved.heroMetaShowAuthor, isFalse);
    expect(tester.takeException(), isNull);
  });

  test('search and translation keys', () {
    final hits = searchSettings('元信息');
    expect(
      hits.any(
        (e) =>
            e.titleKey == 'Core Reading metadata display' &&
            e.categoryId == 'homeNav',
      ),
      isTrue,
    );
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Core Reading metadata display',
      'Top left',
      'Top center',
      'Top right',
      'Center left',
      'Center',
      'Center right',
      'Above cover card',
      'Below cover card',
      'Show author',
      'Show tags',
      'Show description',
    ];
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[section] as Map<String, dynamic>;
      for (final key in keys) {
        expect(map[key], isA<String>(), reason: '$section $key');
      }
    }
    final en = decoded['en_US'] as Map<String, dynamic>;
    expect(en['核心阅读元信息展示'], 'Core Reading metadata display');
    expect(en['显示作者'], 'Show author');
    final keyLine = RegExp(r'^    "((?:[^"\\]|\\.)*)":', multiLine: true);
    var section = '';
    final seen = <String, Set<String>>{};
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed == '"zh_CN": {') section = 'zh_CN';
      if (trimmed == '"zh_TW": {') section = 'zh_TW';
      if (trimmed == '"en_US": {') section = 'en_US';
      final match = keyLine.firstMatch(line);
      if (match != null && section.isNotEmpty) {
        expect(
          seen.putIfAbsent(section, () => <String>{}).add(match.group(1)!),
          isTrue,
          reason: 'duplicate $section ${match.group(1)}',
        );
      }
    }
  });
}
