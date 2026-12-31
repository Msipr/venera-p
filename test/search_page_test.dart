import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SearchFavoriteItem & Appdata Tests', () {
    setUp(() {
      appdata.searchFavorites.clear();
    });

    test('addSearchFavorite adds new item correctly', () {
      final res = appdata.addSearchFavorite(
        query: 'naruto',
        sourceKey: 'nhentai',
        options: ['tag1'],
        isAggregated: false,
      );

      expect(res, SearchFavoriteAddResult.added);
      expect(appdata.searchFavorites.length, 1);

      final item = appdata.searchFavorites.first;
      expect(item.query, 'naruto');
      expect(item.sourceKey, 'nhentai');
      expect(item.options, ['tag1']);
      expect(item.isAggregated, false);
      expect(item.alias, null);
    });

    test('addSearchFavorite duplicates move existing item to top and keep alias', () {
      appdata.addSearchFavorite(
        query: 'naruto',
        sourceKey: 'nhentai',
        options: ['tag1'],
        isAggregated: false,
      );
      final item1 = appdata.searchFavorites.first;
      appdata.updateSearchFavoriteAlias(item1.id, '火影忍者');

      appdata.addSearchFavorite(
        query: 'one piece',
        sourceKey: 'nhentai',
        options: [],
        isAggregated: false,
      );

      expect(appdata.searchFavorites.first.query, 'one piece');

      final res = appdata.addSearchFavorite(
        query: 'naruto',
        sourceKey: 'nhentai',
        options: ['tag1'],
        isAggregated: false,
      );

      expect(res, SearchFavoriteAddResult.updated);
      expect(appdata.searchFavorites.length, 2);
      expect(appdata.searchFavorites.first.query, 'naruto');
      expect(appdata.searchFavorites.first.alias, '火影忍者');
    });

    test('addSearchFavorite limits at 100 and refuses new items', () {
      for (int i = 0; i < 100; i++) {
        appdata.addSearchFavorite(
          query: 'query_$i',
          sourceKey: 'src',
          options: [],
          isAggregated: false,
        );
      }

      expect(appdata.searchFavorites.length, 100);

      final res = appdata.addSearchFavorite(
        query: 'overflow_query',
        sourceKey: 'src',
        options: [],
        isAggregated: false,
      );

      expect(res, SearchFavoriteAddResult.limitReached);
      expect(appdata.searchFavorites.length, 100);
      expect(appdata.searchFavorites.any((e) => e.query == 'overflow_query'), false);
    });

    test('updateSearchFavoriteAlias updates or clears alias', () {
      appdata.addSearchFavorite(
        query: 'bleach',
        sourceKey: 'src',
        options: [],
        isAggregated: false,
      );

      final id = appdata.searchFavorites.first.id;

      appdata.updateSearchFavoriteAlias(id, '死神');
      expect(appdata.searchFavorites.first.alias, '死神');

      appdata.updateSearchFavoriteAlias(id, '   ');
      expect(appdata.searchFavorites.first.alias, null);
    });

    test('removeSearchFavorite removes item by id', () {
      appdata.addSearchFavorite(
        query: 'bleach',
        sourceKey: 'src',
        options: [],
        isAggregated: false,
      );

      final id = appdata.searchFavorites.first.id;
      appdata.removeSearchFavorite(id);

      expect(appdata.searchFavorites.isEmpty, true);
    });

    test('syncData preserves searchFavorites when key is absent in remote data', () {
      appdata.addSearchFavorite(
        query: 'bleach',
        sourceKey: 'src',
        options: [],
        isAggregated: false,
      );

      // Remote data without searchFavorites
      final remoteData = <String, dynamic>{
        'settings': <String, dynamic>{},
        'searchHistory': ['query1'],
      };

      appdata.syncData(remoteData);

      expect(appdata.searchFavorites.length, 1);
      expect(appdata.searchFavorites.first.query, 'bleach');
    });

    test('syncData deserializes searchFavorites and skips malformed items', () {
      final remoteData = <String, dynamic>{
        'settings': <String, dynamic>{},
        'searchFavorites': [
          {
            'id': 'fav1',
            'query': 'remote_query',
            'sourceKey': 'src1',
            'options': ['opt1'],
            'isAggregated': true,
            'createdAt': 123456,
            'alias': '别名',
          },
          'invalid_string_item', // Malformed element, should be skipped
        ],
      };

      appdata.syncData(remoteData);

      expect(appdata.searchFavorites.length, 1);
      expect(appdata.searchFavorites.first.query, 'remote_query');
      expect(appdata.searchFavorites.first.alias, '别名');
      expect(appdata.searchFavorites.first.isAggregated, true);
    });
  });
}
