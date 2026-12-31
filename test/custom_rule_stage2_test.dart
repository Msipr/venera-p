import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/network_favorite_snapshot.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

int _ms(int y, int m, int d) => DateTime(y, m, d, 12).millisecondsSinceEpoch;

final _w1 = TopicWorkItem(
  workKey: 'eh@1',
  memberKeys: const ['eh@1'],
  title: 'One',
  canonicalTags: const {'campus'},
  favoriteGroups: const ['默认', 'network:eh:0'],
  lastReadAtMs: _ms(2026, 1, 10),
  userRating: 5,
);
final _w2 = TopicWorkItem(
  workKey: 'eh@2',
  memberKeys: const ['eh@2'],
  title: 'Two',
  canonicalTags: const {'music'},
  favoriteGroups: const ['补番', 'network:eh:1'],
  lastReadAtMs: _ms(2026, 2, 10),
  userRating: 3,
);
final _w3 = TopicWorkItem(
  workKey: 'jm@3',
  memberKeys: const ['jm@3'],
  title: 'Three',
  canonicalTags: const {'campus'},
  favoriteGroups: const ['默认'],
  userRating: 5,
);
final _works = [_w1, _w2, _w3];

CustomTopicDefinition _def({
  List<String> includeSources = const [],
  List<String> includeFavoriteGroups = const [],
  int? historyFromMs,
  int? historyToMs,
  List<String> includeTags = const [],
  double? minRating,
  String? timeWindow,
}) => CustomTopicDefinition(
  id: 'custom:test',
  title: 'Test',
  mode: CustomTopicMode.rule,
  includeTags: includeTags,
  minRating: minRating,
  timeWindow: timeWindow,
  includeSources: includeSources,
  includeFavoriteGroups: includeFavoriteGroups,
  historyFromMs: historyFromMs,
  historyToMs: historyToMs,
);

List<String> _keys(CustomTopicDefinition def, {List<TopicWorkItem>? works}) =>
    evaluateCustomTopic(
      def,
      works ?? _works,
    ).works.map((w) => w.workKey).toList();

TopicSnapshot _snapshot({List<TopicAlbum> customAlbums = const []}) => (
  works: _works,
  autoAlbums: const [],
  smartAlbums: const [],
  customAlbums: customAlbums,
  knownKeys: {'eh@1', 'eh@2', 'jm@3'},
  aliasLookup: const {},
  candidates: const [],
);

Future<TopicRepository> _pumpHub(
  WidgetTester tester, {
  Size size = const Size(1000, 1600),
  double scaler = 1,
  TopicRepository? repo,
  List<TopicAlbum> customAlbums = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repository = repo ?? TopicRepository(settings: {}, onSave: () {});
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scaler)),
        child: child!,
      ),
      home: TopicHubPage(
        repository: repository,
        initialSnapshot: _snapshot(customAlbums: customAlbums),
        localFavoriteFoldersLoader: () => const [
          (name: '默认', count: 2),
          (name: '补番', count: 1),
        ],
        networkFavoriteScopesLoader: () => const [
          NetworkFavoriteScopeSummary(
            sourceKey: 'eh',
            folderId: '0',
            title: '精选',
            itemCount: 5,
          ),
          NetworkFavoriteScopeSummary(
            sourceKey: 'eh',
            folderId: '1',
            title: '待看',
            itemCount: 3,
          ),
        ],
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repository;
}

Future<void> _openEditor(WidgetTester tester) async {
  final direct = find.byKey(const ValueKey('topic_new_button'));
  if (direct.evaluate().isNotEmpty) {
    await tester.tap(direct);
  } else {
    await tester.tap(find.byKey(const ValueKey('topic_import_export_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_new_button')));
  }
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('custom_topic_title')), findsOneWidget);
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

String _preview(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const ValueKey('custom_topic_preview_count')))
    .data!;

Comic _comic(String id) => Comic.fromJson({
  'title': 'Title $id',
  'cover': '',
  'id': id,
  'subTitle': null,
  'tags': null,
  'description': '',
  'maxPage': null,
  'language': null,
  'favoriteId': null,
  'stars': null,
}, 'eh');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  group('listScopes', () {
    late Directory dir;
    late NetworkFavoriteSnapshotStore store;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('nf_scopes_');
      store = NetworkFavoriteSnapshotStore.forTesting(
        dbPath: '${dir.path}/snap.db',
      );
    });
    tearDown(() {
      store.dispose();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('missing db returns empty and creates no file', () {
      expect(store.listScopes(), isEmpty);
      expect(File('${dir.path}/snap.db').existsSync(), isFalse);
    });

    test('multi-source/folder scopes exact fields and group keys', () {
      void seed(String source, String folder, String? title, int n) {
        final gen = store.beginRefreshGeneration(source, folder, title: title);
        store.recordPage(
          sourceKey: source,
          folderId: folder,
          generation: gen,
          pageNo: 1,
          comics: [for (var i = 1; i <= n; i++) _comic('$source$folder-$i')],
          isComplete: true,
          title: title,
        );
      }

      seed('jm', '', null, 1);
      seed('eh', '1', '待看', 1);
      seed('eh', '0', '精选', 2);
      final scopes = store.listScopes();
      expect(scopes.length, 3);
      expect(scopes[0].sourceKey, 'eh');
      expect(scopes[0].folderId, '0');
      expect(scopes[0].title, '精选');
      expect(scopes[0].itemCount, 2);
      expect(scopes[0].favoriteGroupKey, 'network:eh:0');
      expect(scopes[1].folderId, '1');
      expect(scopes[1].title, '待看');
      expect(scopes[1].itemCount, 1);
      expect(scopes[1].favoriteGroupKey, 'network:eh:1');
      expect(scopes[2].sourceKey, 'jm');
      expect(scopes[2].folderId, '');
      expect(scopes[2].title, isNull);
      expect(scopes[2].itemCount, 1);
      expect(scopes[2].favoriteGroupKey, 'network:jm:');
    });
  });

  group('engine', () {
    test('only sources: OR within, member keys, empty-member fallback', () {
      expect(
        _keys(_def(includeSources: ['eh'])),
        unorderedEquals(['eh@1', 'eh@2']),
      );
      expect(
        _keys(_def(includeSources: ['eh', 'jm'])),
        unorderedEquals(['eh@1', 'eh@2', 'jm@3']),
      );
      expect(_keys(_def(includeSources: ['gone'])), isEmpty);
      final multi = TopicWorkItem(
        workKey: 'jm@9',
        memberKeys: const ['jm@9', 'eh@9'],
        title: 'Multi',
      );
      expect(_keys(_def(includeSources: ['eh']), works: [multi]), ['jm@9']);
      final bare = TopicWorkItem(
        workKey: 'eh@8',
        memberKeys: const [],
        title: 'Bare',
      );
      expect(_keys(_def(includeSources: ['eh']), works: [bare]), ['eh@8']);
      expect(_keys(_def(includeSources: ['jm']), works: [bare]), isEmpty);
    });

    test('only favorite groups: local vs network folders', () {
      expect(
        _keys(_def(includeFavoriteGroups: ['默认'])),
        unorderedEquals(['eh@1', 'jm@3']),
      );
      expect(_keys(_def(includeFavoriteGroups: ['补番'])), ['eh@2']);
      expect(_keys(_def(includeFavoriteGroups: ['network:eh:0'])), ['eh@1']);
      expect(_keys(_def(includeFavoriteGroups: ['network:eh:1'])), ['eh@2']);
      expect(
        _keys(_def(includeFavoriteGroups: ['补番', 'network:eh:0'])),
        unorderedEquals(['eh@1', 'eh@2']),
      );
    });

    test('only history: bounds, inverted, null last-read', () {
      expect(_keys(_def(historyFromMs: _ms(2026, 2, 1))), ['eh@2']);
      expect(_keys(_def(historyToMs: _ms(2026, 1, 31))), ['eh@1']);
      expect(
        _keys(
          _def(historyFromMs: _ms(2026, 1, 1), historyToMs: _ms(2026, 2, 28)),
        ),
        unorderedEquals(['eh@1', 'eh@2']),
      );
      // Inverted bounds normalize instead of matching nothing.
      expect(
        _keys(
          _def(historyFromMs: _ms(2026, 2, 28), historyToMs: _ms(2026, 1, 1)),
        ),
        unorderedEquals(['eh@1', 'eh@2']),
      );
      // jm@3 has no lastReadAtMs: never matches any history range.
      expect(
        _keys(
          _def(historyFromMs: _ms(2020, 1, 1), historyToMs: _ms(2030, 1, 1)),
        ),
        unorderedEquals(['eh@1', 'eh@2']),
      );
      expect(_keys(_def()), isEmpty);
    });

    test('multi-dimension AND with tags/rating and time window', () {
      expect(
        _keys(
          _def(
            includeTags: ['campus'],
            minRating: 5,
            includeSources: ['eh'],
            includeFavoriteGroups: ['默认'],
            historyFromMs: _ms(2026, 1, 1),
            historyToMs: _ms(2026, 1, 31),
          ),
        ),
        ['eh@1'],
      );
      final album = evaluateCustomTopic(
        _def(
          includeSources: ['eh'],
          historyFromMs: _ms(2026, 1, 1),
          timeWindow: 'recent-7d',
        ),
        _works,
        timeStatsByWorkKey: {
          'eh@1': TopicWorkTimeStats(last7dLastReadAtMs: _ms(2026, 1, 10)),
        },
      );
      expect(album.works.map((w) => w.workKey), ['eh@1']);
    });

    test('definition + envelope roundtrip, old JSON fallback', () {
      final def = _def(
        includeSources: ['eh', 'jm'],
        includeFavoriteGroups: ['默认', 'network:eh:0'],
        historyFromMs: _ms(2026, 1, 1),
        historyToMs: _ms(2026, 2, 1),
      );
      final restored = CustomTopicDefinition.fromJson(
        jsonDecode(jsonEncode(def.toJson())),
      )!;
      expect(restored.includeSources, ['eh', 'jm']);
      expect(restored.includeFavoriteGroups, ['默认', 'network:eh:0']);
      expect(restored.historyFromMs, def.historyFromMs);
      expect(restored.historyToMs, def.historyToMs);

      final envelope = exportTopicsEnvelopeJson(topics: [def], exportedAtMs: 1);
      expect(jsonDecode(envelope)['version'], 1);
      final imported = importTopicsEnvelopeJson(envelope).topics.single;
      expect(imported.includeSources, ['eh', 'jm']);
      expect(imported.includeFavoriteGroups, ['默认', 'network:eh:0']);
      expect(imported.historyFromMs, def.historyFromMs);
      expect(imported.historyToMs, def.historyToMs);

      // Empty lists / unset dates stay out of JSON.
      final bareJson = _def().toJson();
      expect(bareJson.containsKey('includeSources'), isFalse);
      expect(bareJson.containsKey('includeFavoriteGroups'), isFalse);
      expect(bareJson.containsKey('historyFromMs'), isFalse);
      expect(bareJson.containsKey('historyToMs'), isFalse);

      // Old JSON without the new fields defaults cleanly.
      final old = importTopicsEnvelopeJson(
        jsonEncode({
          'version': 1,
          'topics': [
            {
              'id': 'custom:old',
              'title': 'Old',
              'mode': 'rule',
              'includeTags': ['campus'],
            },
          ],
        }),
      ).topics.single;
      expect(old.includeSources, isEmpty);
      expect(old.includeFavoriteGroups, isEmpty);
      expect(old.historyFromMs, isNull);
      expect(old.historyToMs, isNull);

      // Trim/dedupe, invalid dates, inverted swap in fromJson.
      final messy = CustomTopicDefinition.fromJson({
        'id': 'custom:messy',
        'title': 'Messy',
        'mode': 'rule',
        'includeSources': [' eh ', 'eh', '', 'jm'],
        'includeFavoriteGroups': [' 默认 ', '默认'],
        'historyFromMs': _ms(2026, 2, 1),
        'historyToMs': _ms(2026, 1, 1),
      })!;
      expect(messy.includeSources, ['eh', 'jm']);
      expect(messy.includeFavoriteGroups, ['默认']);
      expect(messy.historyFromMs, _ms(2026, 1, 1));
      expect(messy.historyToMs, _ms(2026, 2, 1));
      final invalid = CustomTopicDefinition.fromJson({
        'id': 'custom:bad',
        'title': 'Bad',
        'mode': 'rule',
        'historyFromMs': 0,
        'historyToMs': -5,
      })!;
      expect(invalid.historyFromMs, isNull);
      expect(invalid.historyToMs, isNull);

      // copyWith sentinel: omitted keeps, explicit null clears.
      expect(def.copyWith().historyFromMs, def.historyFromMs);
      expect(def.copyWith(historyFromMs: null).historyFromMs, isNull);
      expect(def.copyWith(historyToMs: null).historyToMs, isNull);
      expect(def.copyWith(includeSources: ['jm']).includeSources, ['jm']);
    });
  });

  testWidgets('editor source/folder chips drive preview and save', (
    tester,
  ) async {
    final repo = await _pumpHub(tester);
    await _openEditor(tester);
    expect(_preview(tester), 'Matching works: 0');
    expect(find.text('默认 (2)'), findsOneWidget);
    expect(find.text('补番 (1)'), findsOneWidget);
    expect(find.text('eh · 精选 (5)'), findsOneWidget);
    expect(find.text('eh · 待看 (3)'), findsOneWidget);
    expect(
      find.text('Network folders only list pages you have opened'),
      findsOneWidget,
    );

    await _tapKey(tester, 'custom_topic_source_eh');
    expect(_preview(tester), 'Matching works: 2');
    await _tapKey(tester, 'custom_topic_fav_local_默认');
    expect(_preview(tester), 'Matching works: 1');
    await _tapKey(tester, 'custom_topic_fav_local_默认');
    expect(_preview(tester), 'Matching works: 2');
    await _tapKey(tester, 'custom_topic_fav_net_eh_1');
    expect(_preview(tester), 'Matching works: 1');

    await _tapKey(tester, 'custom_topic_save');
    final saved = repo.loadCustomTopics().single;
    expect(saved.includeSources, ['eh']);
    expect(saved.includeFavoriteGroups, ['network:eh:1']);
    expect(saved.historyFromMs, isNull);
    expect(saved.historyToMs, isNull);
    expect(evaluateCustomTopic(saved, _works).works.map((w) => w.workKey), [
      'eh@2',
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stale saved folders stay visible and removable', (tester) async {
    final stale = _def(
      includeSources: ['gone'],
      includeFavoriteGroups: ['已删文件夹', 'network:eh:9'],
    ).copyWith(title: 'Stale');
    final settings = <String, dynamic>{
      customTopicsPrefsKey: [
        CustomTopicDefinition(
          id: 'custom:stale',
          title: 'Stale',
          mode: CustomTopicMode.rule,
          includeSources: stale.includeSources,
          includeFavoriteGroups: stale.includeFavoriteGroups,
        ).toJson(),
      ],
    };
    final repo = TopicRepository(settings: settings, onSave: () {});
    await _pumpHub(
      tester,
      repo: repo,
      customAlbums: [
        evaluateCustomTopic(repo.loadCustomTopics().single, _works),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('topic_edit_custom:stale')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('custom_topic_source_gone')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('custom_topic_fav_stale_已删文件夹')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('custom_topic_fav_stale_network:eh:9')),
      findsOneWidget,
    );
    expect(find.textContaining('Unavailable folder'), findsNWidgets(2));
    expect(_preview(tester), 'Matching works: 0');

    await _tapKey(tester, 'custom_topic_fav_stale_已删文件夹');
    expect(
      find.byKey(const ValueKey('custom_topic_fav_stale_已删文件夹')),
      findsNothing,
    );
    await _tapKey(tester, 'custom_topic_fav_stale_network:eh:9');
    await _tapKey(tester, 'custom_topic_source_gone');
    await _tapKey(tester, 'custom_topic_save');
    final saved = repo.loadCustomTopics().single;
    expect(saved.includeSources, isEmpty);
    expect(saved.includeFavoriteGroups, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('history start/end/clear drive preview and save', (tester) async {
    final repo = await _pumpHub(tester);
    await _openEditor(tester);
    await _tapKey(tester, 'custom_topic_source_eh');
    expect(_preview(tester), 'Matching works: 2');
    expect(
      find.byKey(const ValueKey('custom_topic_history_clear')),
      findsNothing,
    );

    Future<void> pickToday(String key) async {
      await _tapKey(tester, key);
      expect(find.text('OK'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }

    // Start = today 00:00 excludes the 2026-01/02 fixture reads.
    await pickToday('custom_topic_history_start');
    expect(_preview(tester), 'Matching works: 0');
    expect(
      find.byKey(const ValueKey('custom_topic_history_clear')),
      findsOneWidget,
    );
    await pickToday('custom_topic_history_end');
    expect(_preview(tester), 'Matching works: 0');

    await _tapKey(tester, 'custom_topic_history_clear');
    expect(_preview(tester), 'Matching works: 2');
    expect(
      find.byKey(const ValueKey('custom_topic_history_clear')),
      findsNothing,
    );

    await pickToday('custom_topic_history_start');
    await pickToday('custom_topic_history_end');
    await _tapKey(tester, 'custom_topic_save');
    final saved = repo.loadCustomTopics().single;
    final now = DateTime.now();
    expect(
      saved.historyFromMs,
      DateTime(now.year, now.month, now.day).millisecondsSinceEpoch,
    );
    expect(
      saved.historyToMs,
      DateTime(
        now.year,
        now.month,
        now.day,
        23,
        59,
        59,
        999,
      ).millisecondsSinceEpoch,
    );
    expect(evaluateCustomTopic(saved, _works).works, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow 360x640 at 1.3x scaler has no overflow', (tester) async {
    await _pumpHub(tester, size: const Size(360, 640), scaler: 1.3);
    await _openEditor(tester);
    await _tapKey(tester, 'custom_topic_source_eh');
    await _tapKey(tester, 'custom_topic_fav_net_eh_0');
    final end = find.byKey(const ValueKey('custom_topic_history_end'));
    await tester.ensureVisible(end);
    await tester.pumpAndSettle();
    expect(_preview(tester), 'Matching works: 1');
    expect(tester.takeException(), isNull);
  });

  test('translation keys in three zones, exactly three occurrences', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final key in [
      'Favorite folders',
      'Local folders',
      'Network folders',
      'History date range',
      'Start date',
      'End date',
      'Clear range',
      'Unavailable folder',
      'Network folders only list pages you have opened',
    ]) {
      for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
        expect(
          (decoded[zone] as Map).containsKey(key),
          isTrue,
          reason: '$key missing in $zone',
        );
      }
      expect(
        RegExp('"${RegExp.escape(key)}"\\s*:').allMatches(raw).length,
        3,
        reason: key,
      );
    }
    // Pre-existing key reused, not duplicated.
    for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
      expect((decoded[zone] as Map).containsKey('Sources'), isTrue);
    }
  });
}
