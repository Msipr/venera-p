import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';

ComicDetails _details({
  String sourceKey = 'src',
  String comicId = '1',
  Map<String, List<String>> tags = const {
    '作者': ['Alice'],
    'genre': ['action'],
  },
}) {
  return ComicDetails.fromJson({
    'title': 'Detail Title',
    'subtitle': 'Sub',
    'cover': 'https://example.com/c.jpg',
    'description': 'desc',
    'tags': tags,
    'chapters': null,
    'sourceKey': sourceKey,
    'comicId': comicId,
    'uploader': 'up',
    'uploadTime': '2024-01-01',
    'updateTime': '2024-02-02',
    'stars': 4.5,
    'maxPage': 42,
  });
}

Comic _comic({String sourceKey = 'src', String id = '1'}) => Comic(
      'List Title',
      'https://example.com/list.jpg',
      id,
      'list sub',
      const ['author:Bob', 'plain'],
      'list desc',
      sourceKey,
      10,
      null,
    );

void main() {
  group('factories', () {
    test('fromComicDetails keeps author/stars/maxPage', () {
      final r = ComicMetaRecord.fromComicDetails(_details())!;
      expect(r.author, 'Alice');
      expect(r.stars, 4.5);
      expect(r.maxPage, 42);
      expect(r.sourceTier, kTierDetail);
      expect(r.key, 'src@1');
      expect(r.byteSize, greaterThan(0));
    });

    test('fromComic extracts author prefix; fromFavoriteItem fields', () {
      final r = ComicMetaRecord.fromComic(_comic())!;
      expect(r.author, 'Bob');
      expect(r.sourceTier, kTierList);
      final fav = FavoriteItem(
        id: '9',
        name: 'Fav',
        coverPath: 'https://example.com/f.jpg',
        author: 'Carol',
        type: ComicType.local,
        tags: const ['t1'],
      );
      final fr = ComicMetaRecord.fromFavoriteItem(fav)!;
      expect(fr.sourceKey, 'local');
      expect(fr.author, 'Carol');
      expect(fr.sourceTier, kTierFavorite);
    });

    test('empty and Unknown source keys filtered', () {
      expect(ComicMetaRecord.fromComic(_comic(sourceKey: '')), isNull);
      expect(ComicMetaRecord.fromComic(_comic(id: '')), isNull);
      expect(
          ComicMetaRecord.fromComic(_comic(sourceKey: 'Unknown:123')), isNull);
      expect(ComicMetaRecord.fromComicDetails(_details(sourceKey: 'Unknown:1')),
          isNull);
      final fav = FavoriteItem(
        id: '9',
        name: 'Fav',
        coverPath: '',
        author: '',
        type: ComicType(987654321),
        tags: const [],
      );
      // Unregistered type resolves to Unknown:<hash> and must be filtered.
      expect(ComicMetaRecord.fromFavoriteItem(fav), isNull);
    });
  });

  group('merge matrix', () {
    test('detail overwrites list; list never overwrites detail', () {
      final list = ComicMetaRecord.fromComic(_comic())!;
      final detail = ComicMetaRecord.fromComicDetails(_details())!;
      final merged = mergeComicMeta(list, detail);
      expect(merged.title, 'Detail Title');
      expect(merged.author, 'Alice');
      expect(merged.tags['genre'], ['action']);
      expect(merged.sourceTier, kTierDetail);
      expect(merged.plainTags, containsAll(['plain', 'genre:action']));

      final back = mergeComicMeta(merged, list);
      expect(back.title, 'Detail Title');
      expect(back.author, 'Alice');
      expect(back.description, 'desc');
      expect(back.tags['genre'], ['action']);
      expect(back.stars, 4.5);
      expect(back.sourceTier, kTierDetail);
    });

    test('lower tier fills blanks; empty never erases', () {
      final detail = ComicMetaRecord.fromComicDetails(
          _details(tags: const {'genre': ['action']}))!;
      expect(detail.author, isNull);
      final filled =
          mergeComicMeta(detail, ComicMetaRecord.fromComic(_comic())!);
      expect(filled.author, 'Bob');
      final empty = ComicMetaRecord(
          sourceKey: 'src', comicId: '1', sourceTier: kTierDetail);
      final kept = mergeComicMeta(filled, empty);
      expect(kept.title, 'Detail Title');
      expect(kept.tags['genre'], ['action']);
    });
  });

  group('LRU decision', () {
    final entries = [
      (key: 'a@1', byteSize: 600, lastAccessedAt: 1),
      (key: 'a@2', byteSize: 600, lastAccessedAt: 2),
      (key: 'a@3', byteSize: 600, lastAccessedAt: 3),
    ];
    test('unlimited and under limit evict nothing', () {
      expect(selectLruEvictionKeys(entries, limitBytes: 0), isEmpty);
      expect(selectLruEvictionKeys(entries, limitBytes: -1), isEmpty);
      expect(selectLruEvictionKeys(entries, limitBytes: 2000), isEmpty);
    });
    test('over limit evicts oldest to 90% waterline', () {
      // total 1800, limit 1000 -> target 900, evict 2 oldest (600 left).
      expect(selectLruEvictionKeys(entries, limitBytes: 1000),
          ['a@1', 'a@2']);
    });
  });

  group('sqlite roundtrip', () {
    late Directory dir;
    late String dbPath;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('meta_cache_test');
      dbPath = '${dir.path}/comic_meta_cache.db';
    });
    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('openInMemory available in sandbox', () {
      final db = sqlite.sqlite3.openInMemory();
      db.execute('CREATE TABLE t (a INTEGER);');
      db.dispose();
    });

    test('flush, getByKeys, meta_tags sync, clearAll', () async {
      final cache = ComicMetaCache.forTesting(dbPath: dbPath);
      cache.observeDetails(_details());
      cache.observeComics([_comic(id: '2')]);
      expect(cache.pendingCount, 2);
      await cache.flushNow();
      expect(cache.pendingCount, 0);
      expect(cache.getRecordCount(), 2);
      expect(cache.getLogicalBytes(), greaterThan(0));
      final got = cache.getByKeys(['src@1', 'src@2', 'src@missing']);
      expect(got.length, 2);
      expect(got['src@1']!.author, 'Alice');
      expect(got['src@1']!.tags['genre'], ['action']);

      // Lower-tier list observe must not overwrite detail fields in DB.
      cache.observeComics([_comic()]);
      await cache.flushNow();
      expect(cache.getByKeys(['src@1'])['src@1']!.title, 'Detail Title');

      final raw = sqlite.sqlite3.open(dbPath);
      final tagRows = raw.select(
          "SELECT namespace, value FROM meta_tags WHERE source_key='src' AND comic_id='1';");
      expect(
          tagRows.any((r) => r['namespace'] == 'genre' && r['value'] == 'action'),
          isTrue);
      raw.dispose();

      await cache.clearAll();
      expect(cache.getRecordCount(), 0);
      expect(cache.getByKeys(['src@1']), isEmpty);
      cache.dispose();
    });

    test('disabled switch does not enqueue', () async {
      final cache = ComicMetaCache.forTesting(
          dbPath: dbPath, enabledOverride: () => false);
      cache.observeDetails(_details());
      cache.observeComics([_comic()]);
      expect(cache.pendingCount, 0);
      await cache.flushNow();
      expect(cache.getRecordCount(), 0);
      cache.dispose();
    });

    test('LRU evicts oldest rows in real DB when over limit', () async {
      var tick = 0;
      final cache = ComicMetaCache.forTesting(
        dbPath: dbPath,
        // 1 MB limit is far above a few records; use many large records
        // via description padding through repeated observes instead:
        // limit override returns 0 = unlimited first to seed, then shrink.
        limitMBOverride: () => tick == 0 ? 0 : 1,
        now: () => DateTime.fromMillisecondsSinceEpoch(1000 + tick),
      );
      // Seed one huge record (>1MB logical) as oldest, then a small newer.
      final huge = ComicDetails.fromJson({
        'title': 'Huge',
        'subtitle': null,
        'cover': '',
        'description': 'x' * (1024 * 1024 + 100),
        'tags': <String, List<String>>{},
        'chapters': null,
        'sourceKey': 'src',
        'comicId': 'huge',
      });
      cache.observeDetails(huge);
      await cache.flushNow();
      expect(cache.getRecordCount(), 1);
      tick = 1; // limit becomes 1MB, newer clock
      cache.observeComics([_comic(id: 'small')]);
      await cache.flushNow();
      final got = cache.getByKeys(['src@huge', 'src@small']);
      expect(got.containsKey('src@huge'), isFalse);
      expect(got.containsKey('src@small'), isTrue);
      cache.dispose();
    });

    test('read-only queries and clearAll never create an empty db file',
        () async {
      final missing = '${dir.path}/never_created.db';
      expect(File(missing).existsSync(), isFalse);
      final cache = ComicMetaCache.forTesting(dbPath: missing);
      expect(cache.getByKeys(['s@1']), isEmpty);
      expect(cache.getByKeys(const []), isEmpty);
      expect(cache.getRecordCount(), 0);
      expect(cache.getLogicalBytes(), 0);
      await cache.clearAll();
      expect(cache.isInitialized, isFalse);
      expect(File(missing).existsSync(), isFalse,
          reason: 'read-only access must not create an empty .db file');
      cache.dispose();
      expect(File(missing).existsSync(), isFalse);
    });

    test('LRU fast path keeps records under limit; shrink evicts to 90%',
        () async {
      var limitMB = 100;
      var tick = 0;
      final cache = ComicMetaCache.forTesting(
        dbPath: dbPath,
        limitMBOverride: () => limitMB,
        now: () => DateTime.fromMillisecondsSinceEpoch(2000 + tick),
      );
      // Under the limit: several flushes (aggregate fast path) keep all.
      for (var i = 0; i < 5; i++) {
        tick = i;
        cache.observeComics([_comic(id: '$i')]);
        await cache.flushNow();
      }
      expect(cache.getRecordCount(), 5);
      final bytesBefore = cache.getLogicalBytes();
      expect(bytesBefore, greaterThan(0));
      expect(
          cache.getByKeys(['src@0', 'src@4']).keys,
          containsAll(['src@0', 'src@4']));
      // Seed one huge oldest record under unlimited, then shrink to 1MB:
      // eviction must still run and land at/below the 90% waterline.
      limitMB = 0;
      tick = -100; // huge record is the oldest by last_accessed_at
      cache.observeDetails(ComicDetails.fromJson({
        'title': 'Huge',
        'subtitle': null,
        'cover': '',
        'description': 'y' * (1024 * 1024 + 100),
        'tags': <String, List<String>>{},
        'chapters': null,
        'sourceKey': 'src',
        'comicId': 'huge',
      }));
      await cache.flushNow();
      expect(cache.getRecordCount(), 6);
      limitMB = 1;
      tick = 100;
      cache.observeComics([_comic(id: 'new')]);
      await cache.flushNow();
      expect(cache.getByKeys(['src@huge']), isEmpty);
      expect(cache.getByKeys(['src@new']), isNotEmpty);
      expect(cache.getLogicalBytes(),
          lessThanOrEqualTo((1024 * 1024 * 0.9).floor()));
      cache.dispose();
    });
  });
  group('chapterCount', () {
    ComicDetails detailsWith(dynamic chapters) => ComicDetails.fromJson({
          'title': 'T',
          'cover': '',
          'tags': <String, List<String>>{},
          'chapters': chapters,
          'sourceKey': 'src',
          'comicId': 'cc',
        });
    test('flat/grouped/null/empty/unknown factory', () {
      expect(
          ComicMetaRecord.fromComicDetails(
                  detailsWith({'1': 'a', '2': 'b', '3': 'c'}))!
              .chapterCount,
          3);
      expect(
          ComicMetaRecord.fromComicDetails(detailsWith({
            'g1': {'1': 'a', '2': 'b'},
            'g2': {'1': 'c'},
          }))!
              .chapterCount,
          3);
      expect(ComicMetaRecord.fromComicDetails(detailsWith(null))!.chapterCount,
          1);
      expect(
          ComicMetaRecord.fromComicDetails(detailsWith(<String, String>{}))!
              .chapterCount,
          isNull);
      expect(
          ComicMetaRecord.fromComicDetails(
                  detailsWith({'g': <String, String>{}}))!
              .chapterCount,
          isNull);
      expect(
          ComicMetaRecord.fromComicDetails(detailsWith(null),
                  chaptersKnown: false)!
              .chapterCount,
          isNull);
    });
    test('merge keeps known count against snapshot null', () {
      final known =
          ComicMetaRecord.fromComicDetails(detailsWith({'1': 'a', '2': 'b'}))!;
      final snapshot = ComicMetaRecord.fromComicDetails(detailsWith(null),
          chaptersKnown: false)!;
      expect(mergeComicMeta(known, snapshot).chapterCount, 2);
      expect(
          const ComicMetaRecord(sourceKey: 's', comicId: '1', chapterCount: 0)
              .normalized()
              .chapterCount,
          isNull);
    });
    test('old schema migration adds chapter_count idempotently', () async {
      final dir = Directory.systemTemp.createTempSync('meta_old_schema');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final path = '${dir.path}/comic_meta_cache.db';
      final db = sqlite.sqlite3.open(path);
      db.execute('CREATE TABLE comic_meta ('
          'source_key TEXT NOT NULL, comic_id TEXT NOT NULL,'
          'title TEXT, subtitle TEXT, cover TEXT, author TEXT,'
          "description TEXT, tags_json TEXT NOT NULL DEFAULT '{}',"
          "plain_tags_json TEXT NOT NULL DEFAULT '[]',"
          'uploader TEXT, upload_time TEXT, update_time TEXT,'
          'stars REAL, max_page INTEGER,'
          'source_tier INTEGER NOT NULL DEFAULT 1,'
          'byte_size INTEGER NOT NULL DEFAULT 0,'
          'updated_at INTEGER NOT NULL DEFAULT 0,'
          'last_accessed_at INTEGER NOT NULL DEFAULT 0,'
          'PRIMARY KEY (source_key, comic_id));');
      db.execute(
          "INSERT INTO comic_meta (source_key, comic_id, title) VALUES ('src','old','Old');");
      db.dispose();
      final cache = ComicMetaCache.forTesting(dbPath: path);
      expect(cache.getByKeys(['src@old'])['src@old']!.chapterCount, isNull);
      cache.observeDetails(detailsWith({'1': 'a', '2': 'b'}));
      await cache.flushNow();
      expect(cache.getByKeys(['src@cc'])['src@cc']!.chapterCount, 2);
      cache.dispose();
      final cache2 = ComicMetaCache.forTesting(dbPath: path);
      expect(cache2.getByKeys(['src@cc'])['src@cc']!.chapterCount, 2);
      cache2.dispose();
    });
  });
}
