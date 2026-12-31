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
import 'package:venera/pages/hero_random_group_history_page.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/utils/translations.dart';

HeroRandomGroupRecord record(
  String id,
  String source,
  List<HeroRandomGroupItem> items,
) => HeroRandomGroupRecord(
  id: id,
  createdAtMs: DateTime(2026, 12, 26, 10, 30).millisecondsSinceEpoch,
  seed: 42,
  sourceSummary: source,
  items: items,
);

List<HeroRandomGroupRecord> stored() => parseHeroRandomGroupRecords(
  appdata.settings[heroRandomGroupHistoryPrefsKey],
);

Widget page(Widget child) => MaterialApp(home: child);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  testWidgets('empty state, no clear button', (tester) async {
    await tester.pumpWidget(
      page(const HeroRandomGroupHistoryPage(initialRecords: [])),
    );
    expect(
      find.byKey(const ValueKey('hero_random_history_empty')),
      findsOneWidget,
    );
    expect(find.text('No random display groups yet'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('hero_random_history_clear')),
      findsNothing,
    );
  });

  testWidgets('multi-group shelf render, tap, delete, clear', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final records = [
      record('r1', 'randomFavorites', const [
        HeroRandomGroupItem(
          id: 'a',
          sourceKey: 'local',
          title: 'Alpha',
          groupName: 'GroupA',
        ),
        HeroRandomGroupItem(id: 'b', sourceKey: 'unknown-src', title: 'Beta'),
      ]),
      record('r2', 'randomMixed', const [
        HeroRandomGroupItem(id: 'c', sourceKey: 'local', title: 'Gamma'),
      ]),
    ];
    appdata.settings[heroRandomGroupHistoryPrefsKey] =
        heroRandomGroupRecordsToJson(records, 50);
    HeroRandomGroupItem? opened;
    var changes = 0;
    await tester.pumpWidget(
      page(
        HeroRandomGroupHistoryPage(
          initialRecords: records,
          onChanged: () => changes++,
          onOpenItem: (item) => opened = item,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Random favorites'), findsOneWidget);
    expect(find.text('Random mixed'), findsOneWidget);
    expect(find.textContaining('2026-12-26 10:30'), findsWidgets);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Gamma'), findsOneWidget);
    expect(find.text('GroupA'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(
      find.byKey(const ValueKey('hero_random_history_item_local@a')),
    );
    expect(opened?.id, 'a');

    await tester.tap(
      find.byKey(const ValueKey('hero_random_history_delete_r1')),
    );
    await tester.pump();
    expect(stored().map((r) => r.id), ['r2']);
    expect(changes, 1);
    expect(find.text('Alpha'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('hero_random_history_clear')));
    await tester.pumpAndSettle();
    expect(find.text('Clear all random display history?'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('hero_random_history_clear_confirm')),
    );
    await tester.pumpAndSettle();
    expect(stored(), isEmpty);
    expect(changes, 2);
    expect(
      find.byKey(const ValueKey('hero_random_history_empty')),
      findsOneWidget,
    );
  });

  testWidgets('home button shows in random, hides in lastRead, pushes page', (
    tester,
  ) async {
    appdata.settings[heroRandomGroupHistoryPrefsKey] = [];
    FavoriteItem fav(String id) {
      final f = FavoriteItem(
        id: id,
        name: 'Fav $id',
        coverPath: '',
        author: '',
        type: ComicType.local,
        tags: const [],
      );
      f.time = '2026-01-01';
      return f;
    }

    Widget wrap(Widget child) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: SizedBox(width: 600, child: child)),
      ),
    );
    await tester.pumpWidget(
      wrap(
        LauncherHomePage.coreReadingForTesting(
          config: const LauncherHomeConfig(
            heroSource: LauncherHeroSource.randomFavorites,
            heroCarouselCount: 2,
          ),
          allFavorites: [fav('a'), fav('b'), fav('c')],
          randomSeed: 42,
        ),
      ),
    );
    await tester.pump();
    final button = find.byKey(
      const ValueKey('core_reading_random_history_button'),
    );
    expect(button, findsOneWidget);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byType(HeroRandomGroupHistoryPage), findsOneWidget);
    expect(find.text('Random Display History'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(HeroRandomGroupHistoryPage), findsNothing);

    await tester.pumpWidget(
      wrap(
        LauncherHomePage.coreReadingForTesting(
          config: const LauncherHomeConfig(
            heroSource: LauncherHeroSource.lastRead,
          ),
          lastHistory: History.fromMap({
            'type': ComicType.local.value,
            'time': 1700000000000,
            'title': 'Hist h1',
            'subtitle': '',
            'cover': '',
            'ep': 0,
            'page': 0,
            'id': 'h1',
            'readEpisode': <String>[],
            'max_page': 10,
          }),
        ),
      ),
    );
    await tester.pump();
    expect(button, findsNothing);
  });

  testWidgets('open/return history does not ghost-redraw or duplicate record', (
    tester,
  ) async {
    appdata.settings[heroRandomGroupHistoryPrefsKey] = [];
    FavoriteItem fav(String id) {
      final f = FavoriteItem(
        id: id,
        name: 'Fav $id',
        coverPath: '',
        author: '',
        type: ComicType.local,
        tags: const [],
      );
      f.time = '2026-01-01';
      return f;
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 600,
              child: LauncherHomePage.coreReadingForTesting(
                config: const LauncherHomeConfig(
                  heroSource: LauncherHeroSource.randomFavorites,
                  heroCarouselCount: 2,
                  heroRandomAllowRepeat: false,
                ),
                allFavorites: [
                  for (final id in ['a', 'b', 'c', 'd', 'e', 'f']) fav(id),
                ],
                randomSeed: 42,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(stored().length, 1, reason: 'initial batch R1 recorded once');
    final r1 = stored().single;
    expect(r1.items.length, 2);
    final r1Keys = r1.items.map((e) => e.key).toList();

    // Open history and return without deleting: batch and
    // record count must be unchanged (no ghost redraw).
    final historyButton = find.byKey(
      const ValueKey('core_reading_random_history_button'),
    );
    await tester.ensureVisible(historyButton);
    await tester.tap(historyButton);
    await tester.pumpAndSettle();
    expect(find.byType(HeroRandomGroupHistoryPage), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pump();
    expect(stored().length, 1, reason: 'no duplicate record on return');
    expect(stored().single.id, r1.id);
    expect(stored().single.items.map((e) => e.key).toList(), r1Keys);

    // Clear history, return, then shuffle: a fresh batch is
    // drawn from cleared counts and recorded exactly once.
    await tester.ensureVisible(historyButton);
    await tester.tap(historyButton);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('hero_random_history_clear')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('hero_random_history_clear_confirm')),
    );
    await tester.pumpAndSettle();
    expect(stored(), isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(stored(), isEmpty, reason: 'return alone writes nothing');

    final shuffle = find.byKey(
      const ValueKey('core_reading_random_refresh'),
    );
    await tester.ensureVisible(shuffle.first);
    await tester.tap(shuffle.first);
    await tester.pump();
    await tester.pump();
    expect(stored().length, 1, reason: 'shuffle writes one new record');
    expect(stored().single.items.length, 2);
    expect(stored().single.seed, isNot(r1.seed));
  });

  test('translation keys in all sections, valid JSON, no dup keys', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Random Display History',
      'No random display groups yet',
      'Random groups are recorded automatically in random mode',
      'Clear all random display history?',
      'Comic not found',
      'groups',
      'comics',
    ];
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[section] as Map<String, dynamic>;
      for (final key in keys) {
        expect(map[key], isA<String>(), reason: '$section $key');
        expect((map[key] as String).isNotEmpty, isTrue);
      }
    }
    // Reverse (Chinese -> English) entries live in en_US.
    final en = decoded['en_US'] as Map<String, dynamic>;
    expect(en['随机展示记录'], 'Random Display History');
    expect(en['隨機展示記錄'], 'Random Display History');
    for (final key in keys) {
      expect('"$key":'.allMatches(raw).length, 3, reason: 'dup check $key');
    }
  });
}
