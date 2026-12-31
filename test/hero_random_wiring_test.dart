import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/launcher/hero_random_engine.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

FavoriteItem fav(String id, {ComicType type = ComicType.local}) {
  final f = FavoriteItem(
    id: id,
    name: 'Fav $id',
    coverPath: type == ComicType.local ? '' : 'https://example.com/$id.jpg',
    author: '',
    type: type,
    tags: const [],
  );
  f.time = '2026-01-01';
  return f;
}

History hist(
  String id, {
  int type = 0,
  int ep = 0,
  int page = 0,
  int timeMs = 1700000000000,
}) => History.fromMap({
  'type': type == 0 ? ComicType.local.value : type,
  'time': timeMs,
  'title': 'Hist $id',
  'subtitle': '',
  'cover': '',
  'ep': ep,
  'page': page,
  'id': id,
  'readEpisode': <String>[],
  'max_page': 10,
});

LocalComic local(String id) => LocalComic(
  id: id,
  title: 'Local $id',
  subtitle: '',
  tags: const [],
  directory: id,
  chapters: null,
  cover: 'cover.jpg',
  comicType: ComicType.local,
  downloadedChapters: const [],
  createdAt: DateTime(2026),
);

Widget wrap(Widget child) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(child: SizedBox(width: 600, child: child)),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    AppTranslation.translations = {};
  });

  group('sync isolation', () {
    test('heroRandomGroupHistoryPrefs never syncs', () {
      expect(
        Appdata.isLocalOnlySetting(heroRandomGroupHistoryPrefsKey),
        isTrue,
      );
      expect(Appdata.syncIsolatedSettingsKeys.length, 37);
      appdata.settings[heroRandomGroupHistoryPrefsKey] = [
        {'id': 'r1'},
      ];
      final sync = appdata.buildSyncJson();
      final settings = sync['settings'] as Map<String, dynamic>;
      expect(settings.containsKey(heroRandomGroupHistoryPrefsKey), isFalse);
      expect(jsonEncode(sync).contains('r1'), isFalse);
    });

    test('new hero sources roundtrip', () {
      for (final source in [
        LauncherHeroSource.randomHistory,
        LauncherHeroSource.randomLocal,
        LauncherHeroSource.randomMixed,
      ]) {
        expect(source.isRandom, isTrue);
        expect(LauncherHeroSource.fromString(source.toValue()), source);
        final restored = LauncherHomeConfig.fromJson(
          LauncherHomeConfig(heroSource: source).toJson(),
        );
        expect(restored.heroSource, source);
      }
      expect(LauncherHeroSource.lastRead.isRandom, isFalse);
    });
  });

  group('weighted resolver wiring', () {
    test('randomHistory draws from full history pool', () {
      final histories = [hist('h1'), hist('h2'), hist('h3')];
      List<String> ids() => LauncherHomePage.resolveHeroListForTesting(
        heroSource: LauncherHeroSource.randomHistory,
        allHistories: histories,
        count: 2,
        randomSeed: 7,
      ).map((e) => e.id).toList();
      expect(ids().length, 2);
      expect(ids().toSet().difference({'h1', 'h2', 'h3'}), isEmpty);
      expect(ids(), ids());
    });

    test('randomLocal draws locals with localItem', () {
      final list = LauncherHomePage.resolveHeroListForTesting(
        heroSource: LauncherHeroSource.randomLocal,
        allLocals: [local('l1'), local('l2')],
        count: 0,
        randomSeed: 7,
      );
      expect(list.map((e) => e.id).toSet(), {'l1', 'l2'});
      expect(list.every((e) => e.localItem != null), isTrue);
    });

    test('randomMixed merges favorite+history signals', () {
      const type = ComicType(123);
      final favorite = fav('x', type: type);
      final history = hist('x', type: 123, ep: 5, page: 3);
      final list = LauncherHomePage.resolveHeroListForTesting(
        heroSource: LauncherHeroSource.randomMixed,
        config: const LauncherHomeConfig(
          heroSource: LauncherHeroSource.randomMixed,
          heroRandomIncludeLocal: true,
        ),
        allFavorites: [favorite],
        favoriteGroups: {
          'G': [favorite],
        },
        allHistories: [history, hist('y')],
        allLocals: [local('z')],
        count: 0,
        randomSeed: 7,
      );
      expect(list.map((e) => e.id).toSet(), {'x', 'y', 'z'});
      final x = list.singleWhere((e) => e.id == 'x');
      expect(x.hasProgress, isTrue);
      expect(x.groupName, 'G');
      expect(x.historyItem, isNotNull);
      expect(x.favoriteItem, isNotNull);
      expect(x.ep, 5);
    });

    test('group scope filters favorites only, not history', () {
      const type = ComicType(123);
      final inGroup = fav('g', type: type);
      final outGroup = fav('o', type: type);
      final list = LauncherHomePage.resolveHeroListForTesting(
        heroSource: LauncherHeroSource.randomMixed,
        config: const LauncherHomeConfig(
          heroSource: LauncherHeroSource.randomMixed,
          heroRandomFavoriteGroups: ['G'],
        ),
        allFavorites: [inGroup, outGroup],
        favoriteGroups: {
          'G': [inGroup],
          'H': [outGroup],
        },
        allHistories: [hist('y')],
        count: 0,
        randomSeed: 7,
      );
      expect(list.map((e) => e.id).toSet(), {'g', 'y'});
    });

    test('randomFavorites new groups override legacy single group', () {
      const type = ComicType(123);
      final inA = fav('a', type: type);
      final inB = fav('b', type: type);
      final list = LauncherHomePage.resolveHeroListForTesting(
        heroSource: LauncherHeroSource.randomFavorites,
        config: const LauncherHomeConfig(
          heroSource: LauncherHeroSource.randomFavorites,
          heroFavoriteGroup: 'GroupA',
          heroRandomFavoriteGroups: ['GroupB'],
        ),
        favoriteGroup: 'GroupA',
        allFavorites: [inA, inB],
        favoriteGroups: {
          'GroupA': [inA],
          'GroupB': [inB],
        },
        count: 0,
        randomSeed: 7,
      );
      expect(list.map((e) => e.id), ['b']);
      expect(list.single.groupName, 'GroupB');
    });

    test('randomMixed ignores legacy single group', () {
      const type = ComicType(123);
      final inA = fav('a', type: type);
      final inB = fav('b', type: type);
      final list = LauncherHomePage.resolveHeroListForTesting(
        heroSource: LauncherHeroSource.randomMixed,
        config: const LauncherHomeConfig(
          heroSource: LauncherHeroSource.randomMixed,
          heroFavoriteGroup: 'GroupA',
          heroRandomFavoriteGroups: [],
        ),
        favoriteGroup: 'GroupA',
        allFavorites: [inA, inB],
        favoriteGroups: {
          'GroupA': [inA],
          'GroupB': [inB],
        },
        count: 0,
        randomSeed: 7,
      );
      expect(list.map((e) => e.id).toSet(), {'a', 'b'});
    });

    test('source scope and shown counts apply', () {
      final list = LauncherHomePage.resolveHeroListForTesting(
        heroSource: LauncherHeroSource.randomFavorites,
        config: const LauncherHomeConfig(
          heroSource: LauncherHeroSource.randomFavorites,
          heroRandomSourceKeys: ['local'],
        ),
        allFavorites: [
          fav('a'),
          fav('b', type: const ComicType(123)),
        ],
        count: 0,
        randomSeed: 7,
      );
      expect(list.map((e) => e.id), ['a']);

      final unshown = LauncherHomePage.resolveHeroListForTesting(
        heroSource: LauncherHeroSource.randomFavorites,
        allFavorites: [fav('a'), fav('b')],
        count: 1,
        randomSeed: 7,
        recentShownCounts: const {'local@a': 5},
      );
      expect(unshown.single.id, 'b');
    });
  });

  group('display-group record writing', () {
    LauncherHomeConfig config({int limit = 50}) => LauncherHomeConfig(
      heroSource: LauncherHeroSource.randomFavorites,
      heroCarouselCount: 2,
      heroRandomHistoryLimit: limit,
    );

    List<HeroRandomGroupRecord> records() => parseHeroRandomGroupRecords(
      appdata.settings[heroRandomGroupHistoryPrefsKey],
    );

    testWidgets('writes once, rebuild no dup, shuffle new record', (
      tester,
    ) async {
      appdata.settings[heroRandomGroupHistoryPrefsKey] = [];
      Widget app() => wrap(
        LauncherHomePage.coreReadingForTesting(
          config: config(),
          allFavorites: [fav('a'), fav('b'), fav('c')],
          randomSeed: 42,
        ),
      );
      await tester.pumpWidget(app());
      await tester.pump();
      expect(records().length, 1);
      expect(records().single.seed, 42);
      expect(records().single.sourceSummary, 'randomFavorites');
      expect(records().single.items.length, 2);

      await tester.pumpWidget(app());
      await tester.pump();
      expect(records().length, 1, reason: 'rebuild must not duplicate');

      await tester.tap(
        find.byKey(const ValueKey('core_reading_random_refresh')),
      );
      await tester.pump();
      await tester.pump();
      expect(records().length, 2);
      expect(records().first.seed, isNot(42));
      expect(tester.takeException(), isNull);
    });

    testWidgets('records trimmed to heroRandomHistoryLimit', (tester) async {
      appdata.settings[heroRandomGroupHistoryPrefsKey] =
          heroRandomGroupRecordsToJson([
            for (var i = 0; i < 10; i++)
              HeroRandomGroupRecord(
                id: 'old$i',
                createdAtMs: i,
                seed: 1000 + i,
                sourceSummary: 'randomFavorites',
                items: const [
                  HeroRandomGroupItem(
                    id: 'old',
                    sourceKey: 'local',
                    title: 'Old',
                  ),
                ],
              ),
          ], 200);
      await tester.pumpWidget(
        wrap(
          LauncherHomePage.coreReadingForTesting(
            config: config(limit: 10),
            allFavorites: [fav('a'), fav('b')],
            randomSeed: 42,
          ),
        ),
      );
      await tester.pump();
      expect(records().length, 10);
      expect(records().first.seed, 42);
    });

    testWidgets('non-random writes no record', (tester) async {
      appdata.settings[heroRandomGroupHistoryPrefsKey] = [];
      await tester.pumpWidget(
        wrap(
          LauncherHomePage.coreReadingForTesting(
            config: const LauncherHomeConfig(
              heroSource: LauncherHeroSource.lastRead,
            ),
            lastHistory: hist('h1'),
          ),
        ),
      );
      await tester.pump();
      expect(records(), isEmpty);
    });
  });

  group('AppearanceSettings random group', () {
    Future<void> pumpSettings(
      WidgetTester tester,
      LauncherHomeConfig config,
    ) async {
      tester.view.physicalSize = const Size(1200, 8000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      appdata.settings['launcherHomeEnabled'] = true;
      appdata.settings['launcherHomeConfig'] = config.toJson();
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: AppearanceSettings())),
      );
      await tester.pump();
    }

    LauncherHomeConfig saved() =>
        LauncherHomeConfig.fromJson(appdata.settings['launcherHomeConfig']);

    testWidgets('random sources show group; lastRead hides it', (tester) async {
      for (final source in [
        LauncherHeroSource.randomFavorites,
        LauncherHeroSource.randomHistory,
        LauncherHeroSource.randomLocal,
        LauncherHeroSource.randomMixed,
      ]) {
        await pumpSettings(tester, LauncherHomeConfig(heroSource: source));
        expect(find.text('Random weight preset'), findsOneWidget);
        expect(find.text('Cross-source diversity'), findsOneWidget);
        // Legacy single-group dropdown must not show for
        // random sources (multi-select replaces it).
        expect(find.text('Core Reading favorite group'), findsNothing);
      }
      await pumpSettings(
        tester,
        const LauncherHomeConfig(heroSource: LauncherHeroSource.lastRead),
      );
      expect(find.text('Random weight preset'), findsNothing);
    });

    testWidgets('mixed switches, preset, custom, persistence', (tester) async {
      await pumpSettings(
        tester,
        const LauncherHomeConfig(heroSource: LauncherHeroSource.randomMixed),
      );
      expect(find.text('Include favorites'), findsOneWidget);
      expect(find.text('Include history'), findsOneWidget);
      expect(find.text('Include local'), findsOneWidget);
      expect(find.text('Dormant in-progress (Default)'), findsOneWidget);
      expect(find.text('Progress weight'), findsNothing);

      // Preset one-tap writes three factors, stays collapsed.
      final presetDropdown = find.byWidgetPredicate(
        (w) =>
            w is DropdownButton &&
            w.value.toString().contains('_HeroRandomWeightPreset'),
      );
      await tester.tap(presetDropdown.first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Balanced explore').last);
      await tester.pumpAndSettle();
      var c = saved();
      expect(c.heroRandomProgressWeight, HeroRandomProgressWeight.neutral);
      expect(c.heroRandomRecencyWeight, HeroRandomRecencyWeight.neutral);
      expect(c.heroRandomDurationWeight, HeroRandomDurationWeight.neutral);
      expect(find.text('Progress weight'), findsNothing);

      // Custom unlocks without bouncing.
      await tester.tap(presetDropdown.first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Custom').last);
      await tester.pumpAndSettle();
      expect(find.text('Progress weight'), findsOneWidget);
      expect(find.text('Recency weight'), findsOneWidget);
      expect(find.text('Reading duration weight'), findsOneWidget);
      c = saved();
      expect(c.heroRandomProgressWeight, HeroRandomProgressWeight.neutral);

      // Allow repeat switch persists.
      await tester.tap(
        find.ancestor(
          of: find.text('Allow repeat comics'),
          matching: find.byType(SwitchListTile),
        ),
      );
      await tester.pumpAndSettle();
      expect(saved().heroRandomAllowRepeat, isTrue);

      // Repeat factor persists.
      final factorDropdown = find.byType(DropdownButton<double>);
      await tester.tap(factorDropdown.first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('1.5×').last);
      await tester.pumpAndSettle();
      expect(saved().heroRandomRepeatWeightFactor, 1.5);

      // History limit persists.
      final limitTile = find.ancestor(
        of: find.text('Random history limit'),
        matching: find.byType(ListTile),
      );
      await tester.tap(
        find.descendant(
          of: limitTile,
          matching: find.byType(DropdownButton<int>),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('20').last);
      await tester.pumpAndSettle();
      expect(saved().heroRandomHistoryLimit, 20);
      expect(tester.takeException(), isNull);
    });
  });

  group('translation.json random keys', () {
    test('four sections, no duplicates, adjacent keys kept', () {
      final raw = File('assets/translation.json').readAsStringSync();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      const keys = [
        'Random history',
        'Random local',
        'Random mixed',
        'No comics yet',
        'Include favorites',
        'Include history',
        'Include local',
        'Random favorite groups',
        'Random comic sources',
        'Random weight preset',
        'Dormant in-progress (Default)',
        'Balanced explore',
        'Resume priority',
        'Long reads first',
        'Deep backlog',
        'Progress weight',
        'Recency weight',
        'Reading duration weight',
        'Neutral',
        'Boost in-progress',
        'Boost unread',
        'Prefer dormant',
        'Cooldown recent',
        'Prefer recent',
        'Boost long reads',
        'Boost short reads',
        'Cross-source diversity',
        'Allow repeat comics',
        'Repeat weight factor',
        'Also applies when the unshown pool runs out',
        'Random history limit',
        // Reused generic + adjacent Multi-Cover guards.
        'All',
        'Local',
        'Custom',
        'Multi-Cover Cinematic',
        'Multi-cover count',
        'Multi-cover display preset',
      ];
      for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
        final map = decoded[section] as Map<String, dynamic>;
        for (final key in keys) {
          expect(map.containsKey(key), isTrue, reason: '$section $key');
          expect((map[key] as String).isNotEmpty, isTrue);
        }
      }
      final en = decoded['en_US'] as Map<String, dynamic>;
      expect(en['随机历史'], 'Random history');
      expect(en['隨機歷史'], 'Random history');
      expect(en['随机权重预设'], 'Random weight preset');
      expect(en['隨機權重預設'], 'Random weight preset');
      expect(en['久未续看（默认）'], 'Dormant in-progress (Default)');
      expect(en['跨源打散'], 'Cross-source diversity');

      final keyLine = RegExp(r'^    "((?:[^"\\]|\\.)*)":', multiLine: true);
      var section = '';
      final seen = <String, Set<String>>{};
      for (final line in raw.split('\n')) {
        final trimmed = line.trim();
        if (trimmed == '"zh_CN": {') section = 'zh_CN';
        if (trimmed == '"zh_TW": {') section = 'zh_TW';
        if (trimmed == '"en_US": {') section = 'en_US';
        final m = keyLine.firstMatch(line);
        if (m != null && section.isNotEmpty) {
          expect(
            seen.putIfAbsent(section, () => <String>{}).add(m.group(1)!),
            isTrue,
            reason: 'duplicate key $section ${m.group(1)}',
          );
        }
      }
    });
  });
}
