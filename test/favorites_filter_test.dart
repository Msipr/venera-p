import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/favorites_filter.dart';
import 'package:venera/foundation/tag_matcher.dart';
import 'package:venera/foundation/tag_mapping.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FavoritesFilterQuery JSON tests', () {
    test('toJson and fromJson roundtrip preserves all fields', () {
      final query = FavoritesFilterQuery(
        sources: ['ehentai', 'jm'],
        includeTags: ['female:big breasts', 'loli'],
        excludeTags: ['male:guro'],
        includeMode: 'any',
        keyword: 'Test Search',
        readStatus: 'Completed',
        folder: 'Favorites A',
        showDateTags: true,
      );

      final json = query.toJson();
      final restored = FavoritesFilterQuery.fromJson(json);

      expect(restored.sources, equals(['ehentai', 'jm']));
      expect(restored.includeTags, equals(['female:big breasts', 'loli']));
      expect(restored.excludeTags, equals(['male:guro']));
      expect(restored.includeMode, equals('any'));
      expect(restored.keyword, equals('Test Search'));
      expect(restored.readStatus, equals('Completed'));
      expect(restored.folder, equals('Favorites A'));
      expect(restored.showDateTags, isTrue);
    });

    test('fromJson fallback defaults when fields missing', () {
      final query = FavoritesFilterQuery.fromJson({});
      expect(query.sources, isEmpty);
      expect(query.includeTags, isEmpty);
      expect(query.excludeTags, isEmpty);
      expect(query.includeMode, equals('all'));
      expect(query.keyword, isEmpty);
      expect(query.readStatus, equals('All'));
      expect(query.folder, isEmpty);
      expect(query.showDateTags, isFalse);
    });
  });

  group('Date Tag Classification', () {
    test('matches date-like tags correctly', () {
      expect(isDateLikeTag('2026-04-16'), isTrue);
      expect(isDateLikeTag('2026/04/16'), isTrue);
      expect(isDateLikeTag('2026.04.16'), isTrue);
      expect(isDateLikeTag('更新：2026-04-16'), isTrue);
      expect(isDateLikeTag('更新:2026/04/16'), isTrue);
      expect(isDateLikeTag('2026年04月16日'), isTrue);
      expect(isDateLikeTag('2026年04月'), isTrue);

      // Namespaced date tags
      expect(isDateLikeTag('date:2026-04-16'), isTrue);

      // Non-date tags
      expect(isDateLikeTag('2024'), isFalse); // Pure 4-digit year is retained
      expect(isDateLikeTag('female:loli'), isFalse);
      expect(isDateLikeTag('日常'), isFalse);
    });
  });

  group('Per-Comic Tag Deduplication & Count Computation', () {
    test('computes counts with per-comic deduplication and synonym lookup', () {
      final lookup = {
        '同人志': '同人誌',
        'doujinshi': '同人誌',
      };

      final c1 = FavoriteItem(
        id: '1',
        name: 'Comic 1',
        coverPath: '',
        author: 'Author A',
        type: ComicType('ehentai'.hashCode),
        tags: ['doujinshi', '同人志', 'female:loli', '2026-01-01'],
      );

      final c2 = FavoriteItem(
        id: '2',
        name: 'Comic 2',
        coverPath: '',
        author: 'Author B',
        type: ComicType('jm'.hashCode),
        tags: ['同人誌', 'male:solo'],
      );

      // Without date tags
      final counts = computeTagCounts(
        comics: [c1, c2],
        lookup: lookup,
        showDateTags: false,
      );

      // 'doujinshi' and '同人志' in c1 both map to '同人誌' => deduplicated to 1 for c1, and +1 from c2 => total 2.
      expect(counts['同人誌'], equals(2));
      expect(counts['female:loli'], equals(1));
      expect(counts['male:solo'], equals(1));
      expect(counts.containsKey('2026-01-01'), isFalse);

      // With date tags
      final countsWithDate = computeTagCounts(
        comics: [c1, c2],
        lookup: lookup,
        showDateTags: true,
      );
      expect(countsWithDate['2026-01-01'], equals(1));
    });
  });

  group('TagMappingManager Initialization & Fallback Tests', () {
    test('calling TagMappingManager().buildLookup() without init() returns empty map without LateInitializationError', () {
      final lookup = TagMappingManager().buildLookup();
      expect(lookup, equals({}));
    });

    test('Local Favorites fallback logic works gracefully when tag mapping lookup is empty', () {
      final c1 = FavoriteItem(
        id: '1',
        name: 'Comic 1',
        coverPath: '',
        author: 'Author 1',
        type: ComicType('ehentai'.hashCode),
        tags: ['romance'],
      );
      final res = applyFavoritesFilter(
        comics: [c1],
        query: FavoritesFilterQuery(includeTags: ['romance']),
        tagMatcher: TagMatcher(),
        lookup: {},
      );
      expect(res.map((e) => e.id), equals(['1']));
    });
  });

  group('Pure Favorites Filtering Logic', () {
    final c1 = FavoriteItem(
      id: '1',
      name: 'Alpha Comic',
      coverPath: '',
      author: 'Alice',
      type: ComicType('ehentai'.hashCode),
      tags: ['female:big breasts', 'female:loli', 'doujinshi'],
    );

    final c2 = FavoriteItem(
      id: '2',
      name: 'Beta Story',
      coverPath: '',
      author: 'Bob',
      type: ComicType('jm'.hashCode),
      tags: ['female:big breasts', 'male:guro'],
    );

    final c3 = FavoriteItem(
      id: '3',
      name: 'Gamma Tale',
      coverPath: '',
      author: 'Charlie',
      type: ComicType('ehentai'.hashCode),
      tags: ['同人志', 'female:schoolgirl'],
    );

    final allComics = [c1, c2, c3];

    final lookup = {
      'doujinshi': '同人誌',
      '同人志': '同人誌',
    };

    final tagMatcher = TagMatcher(
      aliasKeysFunction: (sourceKey, namespace, name) =>
          createTagAliasKeysFunction(lookup, sourceKey, namespace, name),
    );

    test('Source filtering', () {
      final query = FavoritesFilterQuery(
        sources: [c2.sourceKey],
      );
      final res = applyFavoritesFilter(
        comics: allComics,
        query: query,
        tagMatcher: tagMatcher,
        lookup: lookup,
      );
      expect(res.map((e) => e.id), equals(['2']));
    });

    test('Tag inclusion ALL (default)', () {
      final query = FavoritesFilterQuery(
        includeTags: ['female:big breasts', 'female:loli'],
        includeMode: 'all',
      );
      final res = applyFavoritesFilter(
        comics: allComics,
        query: query,
        tagMatcher: tagMatcher,
        lookup: lookup,
      );
      expect(res.map((e) => e.id), equals(['1']));
    });

    test('Tag inclusion ANY', () {
      final query = FavoritesFilterQuery(
        includeTags: ['male:guro', 'female:schoolgirl'],
        includeMode: 'any',
      );
      final res = applyFavoritesFilter(
        comics: allComics,
        query: query,
        tagMatcher: tagMatcher,
        lookup: lookup,
      );
      expect(res.map((e) => e.id), equals(['2', '3']));
    });

    test('Synonym tag matching via aliasKeys', () {
      // Searching for canonical name '同人誌' or synonym 'doujinshi'
      final query = FavoritesFilterQuery(
        includeTags: ['同人誌'],
      );
      final res = applyFavoritesFilter(
        comics: allComics,
        query: query,
        tagMatcher: tagMatcher,
        lookup: lookup,
      );
      // Both c1 (has 'doujinshi') and c3 (has '同人志') should match
      expect(res.map((e) => e.id), equals(['1', '3']));
    });

    test('Tag exclusion', () {
      final query = FavoritesFilterQuery(
        excludeTags: ['male:guro'],
      );
      final res = applyFavoritesFilter(
        comics: allComics,
        query: query,
        tagMatcher: tagMatcher,
        lookup: lookup,
      );
      expect(res.map((e) => e.id), equals(['1', '3']));
    });

    test('Keyword search combined with tags and source', () {
      final query = FavoritesFilterQuery(
        sources: [c1.sourceKey],
        includeTags: ['female:big breasts'],
        keyword: 'Alpha',
      );
      final res = applyFavoritesFilter(
        comics: allComics,
        query: query,
        tagMatcher: tagMatcher,
        lookup: lookup,
      );
      expect(res.map((e) => e.id), equals(['1']));
    });

    test('Empty result when no match', () {
      final query = FavoritesFilterQuery(
        keyword: 'Nonexistent Keyword',
      );
      final res = applyFavoritesFilter(
        comics: allComics,
        query: query,
        tagMatcher: tagMatcher,
        lookup: lookup,
      );
      expect(res, isEmpty);
    });
  });
}
