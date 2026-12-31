import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/reading_stats.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

sqlite.Database _tempLocalDb(Directory dir, String name) {
  final db = sqlite.sqlite3.open('${dir.path}/$name');
  db.execute('''
    CREATE TABLE reading_stats (
      source_key TEXT NOT NULL, comic_id TEXT NOT NULL,
      total_seconds INTEGER NOT NULL, last_read_at INTEGER,
      PRIMARY KEY (source_key, comic_id));
    CREATE TABLE reading_sessions (
      id INTEGER PRIMARY KEY AUTOINCREMENT, source_key TEXT NOT NULL,
      comic_id TEXT NOT NULL, seconds INTEGER NOT NULL,
      last_read_at INTEGER, tags_snapshot TEXT);
    CREATE TABLE custom_tags (
      source_key TEXT NOT NULL, comic_id TEXT NOT NULL, tag TEXT NOT NULL,
      category_key TEXT, PRIMARY KEY (source_key, comic_id, tag));
    CREATE TABLE source_category_dimensions (
      source_key TEXT NOT NULL, category_key TEXT NOT NULL,
      dimension TEXT NOT NULL, PRIMARY KEY (source_key, category_key));
  ''');
  return db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('meta_stats_settings_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async => tempDir.path,
        );
    await appdata.init();
    await AppTranslation.init();
    LocalManager().path = tempDir.path;
  });

  tearDownAll(() {
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('getTopTags metadata union', () {
    test('meta fills missing snapshot; author plainTag excluded', () async {
      final db = _tempLocalDb(tempDir, 'a.db');
      addTearDown(db.dispose);
      db.execute("INSERT INTO reading_stats VALUES ('src', '1', 600, 1);");
      final tags = await ReadingStatsManager().getTopTags(
        'src',
        dbOverride: db,
        metaByKeyOverride: {
          'src@1': const ComicMetaRecord(
            sourceKey: 'src',
            comicId: '1',
            tags: {
              'genre': ['action', 'drama'],
              'author': ['Bob'],
            },
            // Detail-level plainTags duplicate the structured tags in
            // flattened form and must be ignored (see regression below).
            plainTags: ['author:Bob', 'genre:action'],
          ),
        },
        dimensionsBySourceOverride: const {
          'src': {'genre': 'genre'},
        },
        tagLookupOverride: const {},
      );
      final byTag = {for (final t in tags) t['tag'] as String: t};
      expect(byTag.keys, containsAll(['action', 'drama']));
      expect(byTag.containsKey('author:Bob'), isFalse);
      expect(byTag.containsKey('Bob'), isFalse);
      expect(byTag.containsKey('genre:action'), isFalse);
      expect(byTag['action']!['comic_count'], 1);
      expect(byTag['action']!['total_seconds'], 600);
    });

    test('aliases of one comic count exactly once', () async {
      final db = _tempLocalDb(tempDir, 'b.db');
      addTearDown(db.dispose);
      db.execute("INSERT INTO reading_stats VALUES ('src', '1', 900, 1);");
      db.execute(
        "INSERT INTO reading_sessions(source_key, comic_id, seconds, last_read_at, tags_snapshot) VALUES ('src', '1', 900, 1, ?);",
        [
          jsonEncode({
            'genre': ['aliasA'],
          }),
        ],
      );
      db.execute(
        "INSERT INTO custom_tags VALUES ('src', '1', 'aliasB', NULL);",
      );
      final tags = await ReadingStatsManager().getTopTags(
        'src',
        dbOverride: db,
        metaByKeyOverride: {
          'src@1': const ComicMetaRecord(
            sourceKey: 'src',
            comicId: '1',
            tags: {
              'genre': ['aliasA', 'aliasB'],
            },
          ),
        },
        dimensionsBySourceOverride: const {
          'src': {'genre': 'genre'},
        },
        tagLookupOverride: const {'aliasA': 'Canonical', 'aliasB': 'Canonical'},
      );
      expect(tags.length, 1);
      expect(tags.single['tag'], 'Canonical');
      expect(tags.single['comic_count'], 1);
      expect(tags.single['total_seconds'], 900);
    });

    test('dimension filtering happens before canonical mapping', () async {
      final db = _tempLocalDb(tempDir, 'c.db');
      addTearDown(db.dispose);
      db.execute("INSERT INTO reading_stats VALUES ('src', '1', 300, 1);");
      final tags = await ReadingStatsManager().getTopTags(
        'src',
        dimension: 'genre',
        dbOverride: db,
        metaByKeyOverride: {
          'src@1': const ComicMetaRecord(
            sourceKey: 'src',
            comicId: '1',
            tags: {
              // '语言' is configured as region for this source, so its
              // values must not leak into genre stats even though the
              // alias maps to a genre-sounding canonical name.
              '语言': ['aliasA'],
              'genre': ['comedy'],
            },
          ),
        },
        dimensionsBySourceOverride: const {
          'src': {'语言': 'region', 'genre': 'genre'},
        },
        tagLookupOverride: const {'aliasA': 'Canonical'},
      );
      final names = tags.map((t) => t['tag']).toList();
      expect(names, contains('comedy'));
      expect(names, isNot(contains('Canonical')));
      expect(names, isNot(contains('aliasA')));
    });
    test(
      'detail tags+plainTags coexist: genre only, no leak or prefix dup',
      () async {
        final db = _tempLocalDb(tempDir, 'd.db');
        addTearDown(db.dispose);
        db.execute("INSERT INTO reading_stats VALUES ('src', '1', 600, 1);");
        final tags = await ReadingStatsManager().getTopTags(
          'src',
          dimension: 'genre',
          dbOverride: db,
          metaByKeyOverride: {
            'src@1': const ComicMetaRecord(
              sourceKey: 'src',
              comicId: '1',
              tags: {
                'genre': ['校园'],
                'language': ['chinese'],
                'author': ['田中'],
              },
              plainTags: ['genre:校园', 'language:chinese', 'author:田中'],
            ),
          },
          dimensionsBySourceOverride: const {
            'src': {'genre': 'genre', 'language': 'none', 'author': 'none'},
          },
          tagLookupOverride: const {},
        );
        final names = tags.map((t) => t['tag'] as String).toSet();
        expect(names, {'校园'});
        expect(tags.single['comic_count'], 1);
        expect(tags.single['total_seconds'], 600);
      },
    );

    test(
      'thin record plainTags namespace split with dimension filter',
      () async {
        final db = _tempLocalDb(tempDir, 'e.db');
        addTearDown(db.dispose);
        db.execute("INSERT INTO reading_stats VALUES ('src', '1', 600, 1);");
        final tags = await ReadingStatsManager().getTopTags(
          'src',
          dimension: 'genre',
          dbOverride: db,
          metaByKeyOverride: {
            'src@1': const ComicMetaRecord(
              sourceKey: 'src',
              comicId: '1',
              tags: {},
              plainTags: ['分类:校园', '语言:中文', '作者:田中', '纯标签'],
            ),
          },
          dimensionsBySourceOverride: const {
            'src': {'分类': 'genre', '语言': 'none'},
          },
          tagLookupOverride: const {},
        );
        final names = tags.map((t) => t['tag'] as String).toSet();
        expect(names, {'校园', '纯标签'});
      },
    );
  });

  group('metadata cache settings UI', () {
    testWidgets('switch and limit tiers persist (0 = unlimited)', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1200, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      appdata.settings['comicMetaCacheEnabled'] = true;
      appdata.settings['comicMetaCacheLimitMB'] = 100;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: AppSettings(section: 'data')),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final switchTile = find.ancestor(
        of: find.text('Comic metadata cache'),
        matching: find.byType(ListTile),
      );
      expect(switchTile, findsOneWidget);
      await tester.tap(
        find.descendant(of: switchTile, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();
      expect(appdata.settings['comicMetaCacheEnabled'], isFalse);

      await tester.tap(find.text('Comic metadata cache limit'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('comic_meta_cache_limit_0')));
      await tester.pumpAndSettle();
      expect(appdata.settings['comicMetaCacheLimitMB'], 0);

      await tester.tap(find.text('Comic metadata cache limit'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('comic_meta_cache_limit_200')),
      );
      await tester.pumpAndSettle();
      expect(appdata.settings['comicMetaCacheLimitMB'], 200);
    });
  });

  group('translation and storage accounting', () {
    test('new keys exist in all sections, valid JSON, no duplicates', () {
      final raw = File('assets/translation.json').readAsStringSync();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      const keys = [
        'Comic metadata cache',
        'Comic metadata cache limit',
        'Clear comic metadata cache',
        'Unlimited (0)',
        'Unlimited (0 = Unlimited)',
        '0 = Unlimited',
      ];
      for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
        final map = decoded[section] as Map<String, dynamic>;
        for (final k in keys) {
          expect(map[k], isA<String>(), reason: '$section missing $k');
          expect((map[k] as String).isNotEmpty, isTrue);
        }
      }
      // Reverse Chinese entries live inside en_US.
      final en = decoded['en_US'] as Map<String, dynamic>;
      expect(en['漫画元数据缓存'], 'Comic metadata cache');
      expect(en['漫畫元資料快取'], 'Comic metadata cache');
      for (final k in keys) {
        expect(
          '"$k":'.allMatches(raw).length,
          3,
          reason: 'duplicate or missing key $k',
        );
      }
    });

    test('meta cache counted as cache only, never as database', () {
      final overview = File(
        'lib/pages/settings/storage/storage_overview_page.dart',
      ).readAsStringSync();
      final category = File(
        'lib/pages/settings/storage/storage_category_page.dart',
      ).readAsStringSync();
      // Cache accounting includes it.
      expect(overview, contains("'comic_meta_cache.db'"));
      expect(category, contains("case 'comic_meta_cache':"));
      expect(category, contains('cleanMetaCache()'));
      // Database key lists must not include it (would double count).
      for (final source in [overview, category]) {
        for (final line in source.split('\n')) {
          if (line.contains("'local.db'") && line.contains('history.db')) {
            expect(
              line.contains('comic_meta_cache'),
              isFalse,
              reason: 'db list double-counts meta cache: $line',
            );
          }
        }
      }
      final dbKeysBlock = category.substring(
        category.indexOf('const dbKeys'),
        category.indexOf('];', category.indexOf('const dbKeys')),
      );
      expect(dbKeysBlock.contains('comic_meta_cache'), isFalse);
    });
  });
}
