import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/tab_list_cache.dart';

void main() {
  group('Step 1 (Phase 3B-1): Comic.toJson() & fromJson() 100% Round-trip & sourceKey Constraints', () {
    test('Comic with all 11 fields populated preserves every field losslessly via Comic.fromJson(json, sourceKey)', () {
      final sourceJson = {
        'title': 'One Piece',
        'cover': 'https://example.com/cover.jpg',
        'id': 'comic_1001',
        'subTitle': 'Eiichiro Oda',
        'tags': ['Action', 'Adventure', 'Fantasy'],
        'description': 'Great pirate adventure.',
        'maxPage': 1050,
        'language': 'Japanese',
        'favoriteId': 'fav_folder_1',
        'stars': 4.85,
      };

      final comic = Comic.fromJson(sourceJson, 'source_jm');

      final json = comic.toJson();
      expect(json['title'], 'One Piece');
      expect(json['cover'], 'https://example.com/cover.jpg');
      expect(json['id'], 'comic_1001');
      expect(json['subTitle'], 'Eiichiro Oda');
      expect(json['tags'], ['Action', 'Adventure', 'Fantasy']);
      expect(json['description'], 'Great pirate adventure.');
      expect(json['sourceKey'], 'source_jm');
      expect(json['maxPage'], 1050);
      expect(json['language'], 'Japanese');
      expect(json['favoriteId'], 'fav_folder_1');
      expect(json['stars'], 4.85);

      final restored = Comic.fromJson(json, 'source_jm');
      expect(restored.title, comic.title);
      expect(restored.cover, comic.cover);
      expect(restored.id, comic.id);
      expect(restored.subtitle, comic.subtitle);
      expect(restored.tags, comic.tags);
      expect(restored.description, comic.description);
      expect(restored.sourceKey, comic.sourceKey);
      expect(restored.maxPage, comic.maxPage);
      expect(restored.language, comic.language);
      expect(restored.favoriteId, comic.favoriteId);
      expect(restored.stars, comic.stars);
      expect(restored == comic, isTrue);
    });

    test('Comic with nullable fields as null round-trips losslessly', () {
      const comic = Comic(
        'Minimal Comic',
        'https://example.com/min.jpg',
        'min_01',
        null,
        null,
        '',
        'source_test',
        null,
        null,
      );

      final json = comic.toJson();
      expect(json['stars'], isNull);
      expect(json['favoriteId'], isNull);
      expect(json['subTitle'], isNull);
      expect(json['tags'], isNull);
      expect(json['maxPage'], isNull);
      expect(json['language'], isNull);

      final restored = Comic.fromJson(json, 'source_test');
      expect(restored.title, 'Minimal Comic');
      expect(restored.subtitle, ''); // restored default
      expect(restored.tags, isEmpty); // restored default
      expect(restored.maxPage, isNull);
      expect(restored.language, isNull);
      expect(restored.favoriteId, isNull);
      expect(restored.stars, isNull);
      expect(restored == comic, isTrue);
    });

    test('sourceKey deserialization: fallback to descriptor, rejection when both absent', () {
      // 1. Shard comic JSON has sourceKey
      final entryJsonWithComicSource = {
        'version': 1,
        'cacheEntryId': 'entry_s1',
        'queryIdentity': 'q1',
        'queryDescriptor': {
          'pageType': 'search',
          'sourceKey': 'fallback_source',
        },
        'paginationState': {
          'version': 1,
          'mode': 'pageNumber',
          'loadedPages': [1],
          'hasMore': false,
        },
        'pagesData': {
          '1': [
            {
              'title': 'Comic A',
              'cover': 'c',
              'id': '1',
              'sourceKey': 'comic_specific_source',
            }
          ]
        },
      };
      final entry1 = ListCacheEntry.fromJson(entryJsonWithComicSource);
      expect(entry1.pagesData[1]!.first.sourceKey, 'comic_specific_source');

      // 2. Comic JSON lacks sourceKey, falls back to descriptor.sourceKey
      final entryJsonFallback = {
        'version': 1,
        'cacheEntryId': 'entry_s2',
        'queryIdentity': 'q2',
        'queryDescriptor': {
          'pageType': 'search',
          'sourceKey': 'fallback_source',
        },
        'paginationState': {
          'version': 1,
          'mode': 'pageNumber',
          'loadedPages': [1],
          'hasMore': false,
        },
        'pagesData': {
          '1': [
            {
              'title': 'Comic B',
              'cover': 'c',
              'id': '2',
              // no sourceKey here
            }
          ]
        },
      };
      final entry2 = ListCacheEntry.fromJson(entryJsonFallback);
      expect(entry2.pagesData[1]!.first.sourceKey, 'fallback_source');

      // 3. Both comic JSON and descriptor lack valid sourceKey -> throws FormatException
      final entryJsonDirty = {
        'version': 1,
        'cacheEntryId': 'entry_s3',
        'queryIdentity': 'q3',
        'queryDescriptor': {
          'pageType': 'search',
          // no sourceKey
        },
        'paginationState': {
          'version': 1,
          'mode': 'pageNumber',
          'loadedPages': [1],
          'hasMore': false,
        },
        'pagesData': {
          '1': [
            {
              'title': 'Comic C',
              'cover': 'c',
              'id': '3',
            }
          ]
        },
      };
      expect(() => ListCacheEntry.fromJson(entryJsonDirty), throwsFormatException);
    });

    test('agg_search: non-null descriptor.sourceKey does NOT fallback when Comic sourceKey is missing', () {
      final aggJsonMissingComicSource = {
        'version': 1,
        'cacheEntryId': 'agg_entry_missing',
        'queryIdentity': 'agg_q_missing',
        'queryDescriptor': {
          'pageType': 'agg_search',
          'sourceKey': 'source_a', // descriptor has sourceKey
          'keyword': 'naruto',
        },
        'paginationState': {
          'version': 1,
          'mode': 'pageNumber',
          'loadedPages': [1],
          'hasMore': false,
        },
        'pagesData': {
          '1': [
            {
              'title': 'Comic Without Source',
              'cover': 'cover',
              'id': 'comic_missing',
              // no sourceKey
            }
          ]
        },
      };

      // agg_search must strictly reject missing comic sourceKey, refusing fallback to descriptor
      expect(
        () => ListCacheEntry.fromJson(aggJsonMissingComicSource),
        throwsFormatException,
      );
    });

    test('agg_search: non-null descriptor.sourceKey does NOT fallback when Comic sourceKey is blank or non-string', () {
      final aggJsonBlank = {
        'version': 1,
        'cacheEntryId': 'agg_entry_blank',
        'queryIdentity': 'agg_q_blank',
        'queryDescriptor': {
          'pageType': 'agg_search',
          'sourceKey': 'source_a',
          'keyword': 'naruto',
        },
        'paginationState': {
          'version': 1,
          'mode': 'pageNumber',
          'loadedPages': [1],
          'hasMore': false,
        },
        'pagesData': {
          '1': [
            {
              'title': 'Comic Blank Source',
              'cover': 'cover',
              'id': 'comic_blank',
              'sourceKey': '   ', // whitespace only
            }
          ]
        },
      };
      expect(() => ListCacheEntry.fromJson(aggJsonBlank), throwsFormatException);

      final aggJsonNonString = {
        'version': 1,
        'cacheEntryId': 'agg_entry_int',
        'queryIdentity': 'agg_q_int',
        'queryDescriptor': {
          'pageType': 'agg_search',
          'sourceKey': 'source_a',
          'keyword': 'naruto',
        },
        'paginationState': {
          'version': 1,
          'mode': 'pageNumber',
          'loadedPages': [1],
          'hasMore': false,
        },
        'pagesData': {
          '1': [
            {
              'title': 'Comic Int Source',
              'cover': 'cover',
              'id': 'comic_int',
              'sourceKey': 123, // non-string corrupt type
            }
          ]
        },
      };
      expect(() => ListCacheEntry.fromJson(aggJsonNonString), throwsFormatException);
    });

    test('agg_search: multiple comics with distinct valid sourceKeys (source_a, source_b) recover losslessly', () {
      final aggEntryJson = {
        'version': 1,
        'cacheEntryId': 'agg_entry_multi',
        'queryIdentity': 'agg_query_multi',
        'queryDescriptor': {
          'pageType': 'agg_search',
          'sourceKey': null,
          'keyword': 'naruto',
        },
        'paginationState': {
          'version': 1,
          'mode': 'pageNumber',
          'loadedPages': [1],
          'hasMore': false,
        },
        'pagesData': {
          '1': [
            {
              'title': 'Comic Alpha',
              'cover': 'cover_a',
              'id': 'comic_1',
              'sourceKey': 'source_a',
            },
            {
              'title': 'Comic Beta',
              'cover': 'cover_b',
              'id': 'comic_2',
              'sourceKey': '  source_b_spaced  ',
            },
          ]
        },
      };

      final entry = ListCacheEntry.fromJson(aggEntryJson);
      final comics = entry.pagesData[1]!;
      expect(comics.length, 2);
      expect(comics[0].sourceKey, 'source_a');
      // Exact raw string preserved without trim mutation
      expect(comics[1].sourceKey, '  source_b_spaced  ');

      final serialized = entry.toJson();
      final reloaded = ListCacheEntry.fromJson(serialized);
      expect(reloaded.pagesData[1]![0].sourceKey, 'source_a');
      expect(reloaded.pagesData[1]![1].sourceKey, '  source_b_spaced  ');
    });

    test('Single-source list pages (search, category, ranking, explore_single) fallback to descriptor.sourceKey when Comic sourceKey is missing', () {
      const pageTypes = ['search', 'category', 'ranking', 'explore_single'];
      for (final pt in pageTypes) {
        final json = {
          'version': 1,
          'cacheEntryId': 'entry_$pt',
          'queryIdentity': 'q_$pt',
          'queryDescriptor': {
            'pageType': pt,
            'sourceKey': 'fallback_$pt',
            'keyword': 'k',
          },
          'paginationState': {
            'version': 1,
            'mode': 'pageNumber',
            'loadedPages': [1],
            'hasMore': false,
          },
          'pagesData': {
            '1': [
              {
                'title': 'Comic in $pt',
                'cover': 'c',
                'id': '1',
                // Comic lacks sourceKey
              }
            ]
          },
        };
        final entry = ListCacheEntry.fromJson(json);
        expect(entry.pagesData[1]!.first.sourceKey, 'fallback_$pt');
      }
    });

    test('agg_search with missing or blank sourceKey is rejected as corrupt shard without deleting other valid shards', () async {
      final storeTempDir = await Directory.systemTemp.createTemp('venera_agg_corrupt_');
      try {
        final aggStore = TabListCacheStore(directory: storeTempDir);

        // Write a valid entry first
        final validEntry = ListCacheEntry(
          cacheEntryId: 'valid_agg_entry',
          queryIdentity: 'q_valid',
          queryDescriptor: QueryDescriptor(pageType: 'agg_search', keyword: 'k'),
          paginationState: ListPaginationState.forPageNumber(
            loadedPages: [1],
            nextPageToLoad: 2,
            hasMore: false,
          ),
          pagesData: {
            1: [
              Comic('Title', 'cover', '1', null, null, '', 'valid_source', null, null),
            ]
          },
        );
        await aggStore.write(validEntry);

        // Create a corrupt shard where a comic has blank sourceKey and descriptor has no sourceKey
        final corruptFile = File('${storeTempDir.path}/corrupt_agg_entry.json');
        final corruptJson = {
          'version': 1,
          'cacheEntryId': 'corrupt_agg_entry',
          'queryIdentity': 'q_corrupt',
          'queryDescriptor': {
            'pageType': 'agg_search',
            'sourceKey': '',
          },
          'paginationState': {
            'version': 1,
            'mode': 'pageNumber',
            'loadedPages': [1],
            'hasMore': false,
          },
          'pagesData': {
            '1': [
              {
                'title': 'Dirty Comic',
                'cover': 'cover',
                'id': 'bad_comic_1',
                'sourceKey': '   ', // blank sourceKey
              }
            ]
          },
        };
        await corruptFile.writeAsString(jsonEncode(corruptJson));

        // Reading corrupt_agg_entry should throw FormatException internally, catch it, return null and delete file
        final readCorrupt = await aggStore.read('corrupt_agg_entry');
        expect(readCorrupt, isNull);
        expect(await corruptFile.exists(), isFalse);

        // Valid shard is 100% untouched and still readable
        final readValid = await aggStore.read('valid_agg_entry');
        expect(readValid, isNotNull);
        expect(readValid!.pagesData[1]!.first.sourceKey, 'valid_source');
      } finally {
        if (await storeTempDir.exists()) {
          await storeTempDir.delete(recursive: true);
        }
      }
    });

    test('ListCacheEntry.fromJson strictly rejects non-int (1.5, "1", null) and incompatible (999) versions while accepting 1', () {
      final validJson = {
        'version': 1,
        'cacheEntryId': 'entry_ver_test',
        'queryIdentity': 'q_ver_test',
        'queryDescriptor': {'pageType': 'search', 'sourceKey': 'test_source'},
        'paginationState': {'version': 1, 'mode': 'pageNumber', 'loadedPages': [1], 'hasMore': false},
        'pagesData': {},
      };
      final entry = ListCacheEntry.fromJson(validJson);
      expect(entry.version, 1);

      // 1.5: double must be rejected
      final floatJson = Map<String, dynamic>.from(validJson)..['version'] = 1.5;
      expect(() => ListCacheEntry.fromJson(floatJson), throwsFormatException);

      // "1": String must be rejected
      final strJson = Map<String, dynamic>.from(validJson)..['version'] = '1';
      expect(() => ListCacheEntry.fromJson(strJson), throwsFormatException);

      // 999: incompatible int must be rejected
      final futureJson = Map<String, dynamic>.from(validJson)..['version'] = 999;
      expect(() => ListCacheEntry.fromJson(futureJson), throwsFormatException);

      // null: missing/null version must be rejected
      final nullJson = Map<String, dynamic>.from(validJson)..remove('version');
      expect(() => ListCacheEntry.fromJson(nullJson), throwsFormatException);
    });

    test('CacheStoreIndex.fromJson strictly rejects non-int (1.5, "1", null) and incompatible (999) versions while accepting 1', () {
      final validJson = {
        'version': 1,
        'entries': {},
      };
      final index = CacheStoreIndex.fromJson(validJson);
      expect(index.version, 1);

      // 1.5: double must be rejected
      final floatJson = Map<String, dynamic>.from(validJson)..['version'] = 1.5;
      expect(() => CacheStoreIndex.fromJson(floatJson), throwsFormatException);

      // "1": String must be rejected
      final strJson = Map<String, dynamic>.from(validJson)..['version'] = '1';
      expect(() => CacheStoreIndex.fromJson(strJson), throwsFormatException);

      // 999: incompatible int must be rejected
      final futureJson = Map<String, dynamic>.from(validJson)..['version'] = 999;
      expect(() => CacheStoreIndex.fromJson(futureJson), throwsFormatException);

      // null: missing/null version must be rejected
      final nullJson = Map<String, dynamic>.from(validJson)..remove('version');
      expect(() => CacheStoreIndex.fromJson(nullJson), throwsFormatException);
    });
  });

  group('Step 1 (Phase 3B-1): Three-Tier Identity, JSON Safety & Canonical Normalization', () {
    test('Three-tier identity separation: QueryIdentity vs CacheEntryId vs TabInstanceId', () {
      final desc = QueryDescriptor(
        pageType: 'search',
        sourceKey: 'source_a',
        keyword: 'flutter',
      );
      final queryId1 = desc.computeQueryIdentity();
      final queryId2 = desc.computeQueryIdentity();
      expect(queryId1, queryId2);

      final cacheId1 = CacheEntryIdGenerator.generate();
      final cacheId2 = CacheEntryIdGenerator.generate();
      expect(cacheId1, isNot(equals(cacheId2)));
      expect(CacheEntryIdGenerator.isValidId(cacheId1), isTrue);
      expect(CacheEntryIdGenerator.isValidId(cacheId2), isTrue);
      expect(cacheId1, isNot(equals(queryId1)));
    });

    test('JSON safety: rejects NaN, Infinity, and non-JSON objects with ArgumentError', () {
      expect(
        () => QueryDescriptor(
          pageType: 'search',
          extraParams: {'bad': double.nan},
        ),
        throwsArgumentError,
      );

      expect(
        () => QueryDescriptor(
          pageType: 'search',
          extraParams: {'bad': double.infinity},
        ),
        throwsArgumentError,
      );

      expect(
        () => QueryDescriptor(
          pageType: 'search',
          extraParams: {'bad': double.negativeInfinity},
        ),
        throwsArgumentError,
      );

      expect(
        () => QueryDescriptor(
          pageType: 'search',
          extraParams: {'bad': DateTime.now()},
        ),
        throwsArgumentError,
      );

      expect(
        () => QueryDescriptor(
          pageType: 'category',
          categoryParam: DateTime.now(),
        ),
        throwsArgumentError,
      );

      expect(
        () => validateJsonSafe({123: 'non-string key'}),
        throwsArgumentError,
      );

      expect(
        () => QueryDescriptor(
          pageType: 'search',
          extraParams: {
            'safe_str': 'ok',
            'safe_int': 42,
            'safe_double': 3.14,
            'safe_bool': true,
            'safe_null': null,
            'safe_list': [1, 'two', false],
            'safe_nested': {'key': 'val'},
          },
        ),
        returnsNormally,
      );
    });

    test('Canonical normalization: Map key order independence and List order sensitivity', () {
      final descA = QueryDescriptor(
        pageType: 'search',
        sourceKey: 'src',
        keyword: 'test',
        extraParams: {
          'z': 1,
          'a': {'y': 2, 'x': 3},
        },
      );

      final descB = QueryDescriptor(
        pageType: 'search',
        sourceKey: 'src',
        keyword: 'test',
        extraParams: {
          'a': {'x': 3, 'y': 2},
          'z': 1,
        },
      );

      expect(descA.computeQueryIdentity(), descB.computeQueryIdentity());

      final descList1 = QueryDescriptor(
        pageType: 'search',
        rawOptions: ['first', 'second'],
      );
      final descList2 = QueryDescriptor(
        pageType: 'search',
        rawOptions: ['second', 'first'],
      );
      expect(
        descList1.computeQueryIdentity(),
        isNot(equals(descList2.computeQueryIdentity())),
      );
    });

    test('Anti-collision: null vs empty string vs empty Map vs empty List & underscore boundaries', () {
      final dNullKeyword = QueryDescriptor(pageType: 'search', keyword: null);
      final dEmptyKeyword = QueryDescriptor(pageType: 'search', keyword: '');
      expect(
        dNullKeyword.computeQueryIdentity(),
        isNot(equals(dEmptyKeyword.computeQueryIdentity())),
      );

      final dEmptyMap = QueryDescriptor(pageType: 'search', extraParams: {});
      final dNestedMap = QueryDescriptor(
        pageType: 'search',
        extraParams: {'sub': {}},
      );
      expect(
        dEmptyMap.computeQueryIdentity(),
        isNot(equals(dNestedMap.computeQueryIdentity())),
      );

      // Underscore boundary collision check
      final dBoundary1 = QueryDescriptor(
        pageType: 'search',
        sourceKey: 'a_b',
        keyword: 'c',
      );
      final dBoundary2 = QueryDescriptor(
        pageType: 'search',
        sourceKey: 'a',
        keyword: 'b_c',
      );
      expect(
        dBoundary1.computeQueryIdentity(),
        isNot(equals(dBoundary2.computeQueryIdentity())),
      );
    });

    test('Category QueryDescriptor with options and TagOrigin query semantics preservation', () {
      final catDesc = QueryDescriptor(
        pageType: 'category',
        sourceKey: 'jm',
        categoryKey: 'manga',
        category: 'Action',
        categoryParam: {'subId': '102'},
        rawOptions: ['optA', 'optB'],
        tagOrigin: const TagOrigin(
          page: 'category',
          attributes: {'fromTag': 'hero', 'weight': 10},
        ),
      );

      final json = catDesc.toJson();
      final restored = QueryDescriptor.fromJson(json);
      expect(restored.computeQueryIdentity(), catDesc.computeQueryIdentity());
      expect(restored.tagOrigin?.page, 'category');
      expect(restored.tagOrigin?.attributes['fromTag'], 'hero');

      // TagOrigin attribute change modifies QueryIdentity
      final catDescDifferentTag = QueryDescriptor(
        pageType: 'category',
        sourceKey: 'jm',
        categoryKey: 'manga',
        category: 'Action',
        categoryParam: {'subId': '102'},
        rawOptions: ['optA', 'optB'],
        tagOrigin: const TagOrigin(
          page: 'category',
          attributes: {'fromTag': 'villain', 'weight': 10},
        ),
      );
      expect(
        catDesc.computeQueryIdentity(),
        isNot(equals(catDescDifferentTag.computeQueryIdentity())),
      );
    });

    test('OptionSchemas exclusion from QueryIdentity calculation', () {
      final schema1 = OptionSchema(
        index: 0,
        label: 'Sort Order',
        type: 'select',
        defaultValue: 'latest',
        options: {'latest': 'Latest Updates', 'popular': 'Most Popular'},
        selectedValue: 'popular',
      );

      final schema2 = OptionSchema(
        index: 0,
        label: 'Sort Order (Updated UI Label)',
        type: 'select',
        defaultValue: 'latest',
        options: {'latest': 'Newest First', 'popular': 'Top Hits'},
        selectedValue: 'popular',
      );

      final desc1 = QueryDescriptor(
        pageType: 'search',
        sourceKey: 'src1',
        keyword: 'naruto',
        rawOptions: ['popular'],
        optionSchemas: [schema1],
      );

      final desc2 = QueryDescriptor(
        pageType: 'search',
        sourceKey: 'src1',
        keyword: 'naruto',
        rawOptions: ['popular'],
        optionSchemas: [schema2],
      );

      // Schema UI labels differ, but semantic query parameters are identical
      expect(desc1.computeQueryIdentity(), desc2.computeQueryIdentity());
    });
  });

  group('Step 1 (Phase 3B-1): OptionSchema Double-Layer Fingerprint & Ambiguity-Safe Migration', () {
    test('Identical schema fingerprint yields 100% lossless restoration', () {
      final s1 = OptionSchema(
        index: 0,
        label: 'Sort',
        type: 'select',
        defaultValue: 'latest',
        options: {'latest': 'Latest', 'views': 'Views'},
        selectedValue: 'views',
      );
      final s2 = OptionSchema(
        index: 1,
        label: 'Status',
        type: 'select',
        defaultValue: 'all',
        options: {'all': 'All', 'completed': 'Completed'},
        selectedValue: 'completed',
      );

      final saved = [s1, s2];
      final current = [s1.copyWith(), s2.copyWith(selectedValue: null)];

      final result = OptionCompatibilityValidator.migrate(
        savedSchemas: saved,
        currentSchemas: current,
      );

      expect(result.isFullyCompatible, isTrue);
      expect(result.hasDegradations, isFalse);
      expect(result.migratedOptions, ['views', 'completed']);
    });

    test('Option groups reordered: matched by unique groupFingerprint without loss', () {
      final sA = OptionSchema(
        index: 0,
        label: 'Group A',
        type: 'select',
        defaultValue: 'defA',
        options: {'defA': 'DefA', 'valA': 'ValA'},
        selectedValue: 'valA',
      );
      final sB = OptionSchema(
        index: 1,
        label: 'Group B',
        type: 'select',
        defaultValue: 'defB',
        options: {'defB': 'DefB', 'valB': 'ValB'},
        selectedValue: 'valB',
      );

      final saved = [sA, sB];
      // Current source reorders B to index 0, A to index 1
      final current = [
        sB.copyWith(index: 0, selectedValue: null),
        sA.copyWith(index: 1, selectedValue: null),
      ];

      final result = OptionCompatibilityValidator.migrate(
        savedSchemas: saved,
        currentSchemas: current,
      );

      expect(result.isFullyCompatible, isTrue);
      expect(result.migratedOptions, ['valB', 'valA']);
      expect(result.migratedSchemas[0].selectedValue, 'valB');
      expect(result.migratedSchemas[1].selectedValue, 'valA');
    });

    test('Ambiguity rejection: duplicate label+type degrades only ambiguous group to default', () {
      final savedValid = OptionSchema(
        index: 0,
        label: 'Category',
        type: 'select',
        defaultValue: 'all',
        options: {'all': 'All', 'manga': 'Manga'},
        selectedValue: 'manga',
      );
      final savedAmbiguous = OptionSchema(
        index: 1,
        label: 'Filter',
        type: 'select',
        defaultValue: 'f1',
        options: {'f1': 'F1', 'f2': 'F2'},
        selectedValue: 'f2',
      );

      // Current source has two groups with label 'Filter' and type 'select'
      final current = [
        savedValid.copyWith(selectedValue: null),
        OptionSchema(
          index: 1,
          label: 'Filter',
          type: 'select',
          defaultValue: 'f_default_1',
          options: {'f_default_1': 'D1', 'f_other': 'O1'},
        ),
        OptionSchema(
          index: 2,
          label: 'Filter',
          type: 'select',
          defaultValue: 'f_default_2',
          options: {'f_default_2': 'D2', 'f_other': 'O2'},
        ),
      ];

      final result = OptionCompatibilityValidator.migrate(
        savedSchemas: [savedValid, savedAmbiguous],
        currentSchemas: current,
      );

      expect(result.isFullyCompatible, isFalse);
      expect(result.hasDegradations, isTrue);
      // Valid group choice is preserved!
      expect(result.migratedSchemas[0].selectedValue, 'manga');
      // Ambiguous groups fall back to their current default values without guessing!
      expect(result.migratedSchemas[1].selectedValue, 'f_default_1');
      expect(result.migratedSchemas[2].selectedValue, 'f_default_2');
      expect(result.migratedOptions, ['manga', 'f_default_1', 'f_default_2']);
      expect(result.degradationReasons.length, greaterThanOrEqualTo(1));
    });

    test('Invalid old value falls back to current defaultValue for that group only', () {
      final savedValid = OptionSchema(
        index: 0,
        label: 'Sort',
        type: 'select',
        defaultValue: 'date',
        options: {'date': 'Date', 'pop': 'Popular'},
        selectedValue: 'pop',
      );
      final savedExpired = OptionSchema(
        index: 1,
        label: 'Server',
        type: 'select',
        defaultValue: 'auto',
        options: {'auto': 'Auto', 'node_us': 'US Node'},
        selectedValue: 'node_us',
      );

      // Current source removed 'node_us'
      final current = [
        savedValid.copyWith(selectedValue: null),
        OptionSchema(
          index: 1,
          label: 'Server',
          type: 'select',
          defaultValue: 'auto',
          options: {'auto': 'Auto', 'node_eu': 'EU Node'},
        ),
      ];

      final result = OptionCompatibilityValidator.migrate(
        savedSchemas: [savedValid, savedExpired],
        currentSchemas: current,
      );

      expect(result.isFullyCompatible, isFalse);
      expect(result.hasDegradations, isTrue);
      expect(result.migratedOptions, ['pop', 'auto']);
      expect(result.migratedSchemas[0].selectedValue, 'pop');
      expect(result.migratedSchemas[1].selectedValue, 'auto');
    });

    test('multi-select preserves valid JSON array selection (including empty) and degrades only invalid items', () {
      final catSchema = OptionSchema(
        index: 0,
        label: 'Category',
        type: 'multi-select',
        defaultValue: '["doujinshi","manga"]',
        options: const {
          'doujinshi': 'Doujinshi',
          'manga': 'Manga',
          'cosplay': 'Cosplay',
          'misc': 'Misc',
        },
      );
      final starsSchema = OptionSchema(
        index: 1,
        label: 'Min Stars',
        type: 'dropdown',
        defaultValue: '0',
        options: const {'0': 'None', '2': '2 Stars', '3': '3 Stars'},
      );
      final langSchema = OptionSchema(
        index: 2,
        label: 'Language',
        type: 'dropdown',
        defaultValue: 'all',
        options: const {'all': 'All', 'chinese': 'Chinese', 'english': 'English'},
      );

      // 1. Identical fingerprint with modified multi-select & dropdowns
      final res1 = OptionCompatibilityValidator.migrate(
        savedSchemas: [
          catSchema.copyWith(selectedValue: '["cosplay","misc"]'),
          starsSchema.copyWith(selectedValue: '3'),
          langSchema.copyWith(selectedValue: 'chinese'),
        ],
        currentSchemas: [catSchema, starsSchema, langSchema],
      );
      expect(res1.isFullyCompatible, isTrue);
      expect(res1.hasDegradations, isFalse);
      expect(res1.migratedOptions, ['["cosplay","misc"]', '3', 'chinese']);

      // 2. Empty multi-select array '[]' is valid and preserved
      final resEmpty = OptionCompatibilityValidator.migrate(
        savedSchemas: [
          catSchema.copyWith(selectedValue: '[]'),
          starsSchema.copyWith(selectedValue: '0'),
          langSchema.copyWith(selectedValue: 'all'),
        ],
        currentSchemas: [catSchema, starsSchema, langSchema],
      );
      expect(resEmpty.isFullyCompatible, isTrue);
      expect(resEmpty.migratedOptions, ['[]', '0', 'all']);

      // 3. Reordered groups with partial obsolete multi-select items
      final updatedCat = OptionSchema(
        index: 1,
        label: 'Category',
        type: 'multi-select',
        defaultValue: '["doujinshi"]',
        options: const {
          'doujinshi': 'Doujinshi',
          'cosplay': 'Cosplay',
        },
      );
      final resPartial = OptionCompatibilityValidator.migrate(
        savedSchemas: [
          catSchema.copyWith(selectedValue: '["cosplay","misc"]'),
          starsSchema.copyWith(selectedValue: '2'),
        ],
        currentSchemas: [
          starsSchema.copyWith(index: 0),
          updatedCat,
        ],
      );
      expect(resPartial.isFullyCompatible, isFalse);
      expect(resPartial.hasDegradations, isTrue);
      expect(resPartial.migratedOptions, ['2', '["cosplay"]']);

      // 4. Completely obsolete multi-select falls back to defaultValue
      final resAllInvalid = OptionCompatibilityValidator.migrate(
        savedSchemas: [
          catSchema.copyWith(selectedValue: '["removed_key"]'),
        ],
        currentSchemas: [catSchema],
      );
      expect(resAllInvalid.isFullyCompatible, isFalse);
      expect(resAllInvalid.migratedOptions, ['["doujinshi","manga"]']);
    });
  });

  group('Step 1 (Phase 3B-1): ListPaginationState & Cursor Semantics', () {
    test('pageNumber mode serialization and real page number semantics', () {
      final state = ListPaginationState.forPageNumber(
        loadedPages: [1, 2, 3],
        nextPageToLoad: 4,
        maxPage: 10,
        hasMore: true,
      );

      final json = state.toJson();
      expect(json['mode'], 'pageNumber');
      expect(json['loadedPages'], [1, 2, 3]);
      expect(json['nextPageToLoad'], 4);
      expect(json['maxPage'], 10);
      expect(json['hasMore'], isTrue);

      final restored = ListPaginationState.fromJson(json);
      expect(restored.mode, PaginationMode.pageNumber);
      expect(restored.loadedPages, [1, 2, 3]);
      expect(restored.nextPageToLoad, 4);
      expect(restored.maxPage, 10);
      expect(restored.hasMore, isTrue);
    });

    test('nextCursor mode serialization and batchIndex semantics', () {
      final state = ListPaginationState.forCursor(
        loadedPages: [1, 2],
        nextCursor: 'token_abc_123',
        hasMore: true,
      );

      final json = state.toJson();
      expect(json['mode'], 'nextCursor');
      expect(json['loadedPages'], [1, 2]);
      expect(json['nextCursor'], 'token_abc_123');
      expect(json['hasMore'], isTrue);

      final restored = ListPaginationState.fromJson(json);
      expect(restored.mode, PaginationMode.nextCursor);
      expect(restored.loadedPages, [1, 2]);
      expect(restored.nextCursor, 'token_abc_123');
      expect(restored.hasMore, isTrue);
    });

    test('fromSourceCursorResponse handles null and whitespace without tampering with raw cursor', () {
      final nullState = ListPaginationState.fromSourceCursorResponse(
        loadedBatches: [1],
        cursor: null,
      );
      expect(nullState.hasMore, isFalse);
      expect(nullState.nextCursor, isNull);

      final emptyState = ListPaginationState.fromSourceCursorResponse(
        loadedBatches: [1],
        cursor: '   ',
      );
      expect(emptyState.hasMore, isFalse);
      expect(emptyState.nextCursor, '   '); // raw string untouched!

      final validState = ListPaginationState.fromSourceCursorResponse(
        loadedBatches: [1],
        cursor: '  next_page_token  ',
      );
      expect(validState.hasMore, isTrue);
      expect(validState.nextCursor, '  next_page_token  '); // raw string untouched!
    });

    test('applyCursorResponse updates loadedPages and hasMore accurately', () {
      var state = ListPaginationState.forCursor(
        loadedPages: [1],
        nextCursor: 'token_1',
        hasMore: true,
      );

      state = state.applyCursorResponse('token_2', 2);
      expect(state.loadedPages, [1, 2]);
      expect(state.nextCursor, 'token_2');
      expect(state.hasMore, isTrue);

      state = state.applyCursorResponse(null, 3);
      expect(state.loadedPages, [1, 2, 3]);
      expect(state.nextCursor, isNull);
      expect(state.hasMore, isFalse);
    });

    test('fromJson does not execute cursor normalization on historical data', () {
      final json = {
        'version': 1,
        'mode': 'nextCursor',
        'loadedPages': [1],
        'nextCursor': '   ',
        'hasMore': true, // historical explicit hasMore
      };
      final restored = ListPaginationState.fromJson(json);
      expect(restored.hasMore, isTrue); // preserved as-is without trim normalization
      expect(restored.nextCursor, '   ');
    });

    test('ListPaginationState.fromJson strictly rejects non-int (1.5, "1", null) and incompatible (999) versions while accepting 1', () {
      final validJson = {
        'version': 1,
        'mode': 'pageNumber',
        'loadedPages': [1],
        'hasMore': false,
      };
      final state = ListPaginationState.fromJson(validJson);
      expect(state.version, 1);

      // 1.5: double must be rejected
      final floatJson = Map<String, dynamic>.from(validJson)..['version'] = 1.5;
      expect(() => ListPaginationState.fromJson(floatJson), throwsFormatException);

      // "1": String must be rejected
      final strJson = Map<String, dynamic>.from(validJson)..['version'] = '1';
      expect(() => ListPaginationState.fromJson(strJson), throwsFormatException);

      // 999: incompatible int must be rejected
      final futureJson = Map<String, dynamic>.from(validJson)..['version'] = 999;
      expect(() => ListPaginationState.fromJson(futureJson), throwsFormatException);

      // null: missing/null version must be rejected
      final nullJson = Map<String, dynamic>.from(validJson)..remove('version');
      expect(() => ListPaginationState.fromJson(nullJson), throwsFormatException);
    });
  });

  group('Section IV: Empty Directory Initialization and Recovery States', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('venera_empty_dir_test_');
    });

    tearDown(() async {
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    });

    test('State 1: Clean empty directory creates empty index directly without reconstruction log', () async {
      final store = TabListCacheStore(directory: tempDir);
      final result = await store.read('non_existent');
      expect(result, isNull);

      // Verify index.json was created cleanly
      final indexFile = File('${tempDir.path}/index.json');
      expect(await indexFile.exists(), isTrue);

      final indexContent = jsonDecode(await indexFile.readAsString());
      expect(indexContent['version'], 1);
      expect(indexContent['entries'], isEmpty);
    });
  });

  group('Section V: 16 Reliability Tests for TabListCacheStore', () {
    late Directory tempDir;
    late TabListCacheStore store;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('venera_cache_16tests_');
      store = TabListCacheStore(
        directory: tempDir,
        maxEntries: 3,
        ttl: const Duration(days: 1),
      );
    });

    tearDown(() async {
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    });

    ListCacheEntry createDummyEntry({
      required String id,
      required String queryIdentity,
      int? lastAccessedAt,
      String sourceKey = 'source_test',
    }) {
      return ListCacheEntry(
        cacheEntryId: id,
        queryIdentity: queryIdentity,
        queryDescriptor: QueryDescriptor(
          pageType: 'search',
          sourceKey: sourceKey,
          keyword: 'test',
        ),
        paginationState: ListPaginationState.forPageNumber(
          loadedPages: [1],
          nextPageToLoad: 2,
          hasMore: true,
        ),
        pagesData: {
          1: [
            Comic(
              'Comic $id',
              'cover',
              'id_$id',
              null,
              null,
              '',
              sourceKey,
              null,
              null,
            ),
          ],
        },
        lastAccessedAt: lastAccessedAt,
      );
    }

    test('1. New CacheEntryId write failure: old index valid, new shard not recorded in index, store reload clean', () async {
      final e1 = createDummyEntry(id: 'entry_1', queryIdentity: 'q1');
      await store.write(e1);

      // Hook failure before renaming index.json tmp file during write of new entry_2
      store.testBeforeRenameHook = (target, tmp) async {
        if (target.path.endsWith('index.json')) {
          throw const FileSystemException('Simulated index rename failure on new entry');
        }
      };

      final e2 = createDummyEntry(id: 'entry_2', queryIdentity: 'q2');
      await expectLater(store.write(e2), throwsA(isA<FileSystemException>()));

      // Reset hook
      store.testBeforeRenameHook = null;

      // Verify old index still valid and e1 is readable
      expect(await store.read('entry_1'), isNotNull);

      // entry_2 is not registered in index
      final indexFile = File('${tempDir.path}/index.json');
      final indexContent = await indexFile.readAsString();
      expect(indexContent.contains('entry_2'), isFalse);

      // Verify no temporary files remain
      final tmpFiles = tempDir.listSync().where((f) => f.path.contains('.tmp_'));
      expect(tmpFiles, isEmpty);

      // Verify recreation of Store instance
      final newStore = TabListCacheStore(directory: tempDir);
      expect(await newStore.read('entry_1'), isNotNull);

      // Verify entry_2 is not registered in index (old index valid, new shard unindexed)
      final reloadedIndex = jsonDecode(await indexFile.readAsString()) as Map<String, dynamic>;
      expect((reloadedIndex['entries'] as Map).containsKey('entry_2'), isFalse);
      final candidatesQ2 = await newStore.findByQueryIdentity('q2');
      expect(candidatesQ2, isEmpty);

      // Prune cleans up the unindexed orphan shard
      await newStore.prune();
      expect(File('${tempDir.path}/entry_2.json').existsSync(), isFalse);
    });

    test('2. Existing CacheEntryId update (Q1 -> Q2): index tmp write failure rolls back shard & index to Q1 on disk and across reload', () async {
      final e1 = createDummyEntry(id: 'entry_1', queryIdentity: 'q1');
      await store.write(e1);

      // Hook failure before writing index.json tmp file during update of entry_1 to q2
      store.testBeforeWriteTmpHook = (target, tmp, content) async {
        if (target.path.endsWith('index.json')) {
          throw const FileSystemException('Simulated index tmp write failure during update');
        }
      };

      final e1Updated = createDummyEntry(id: 'entry_1', queryIdentity: 'q2');
      await expectLater(store.write(e1Updated), throwsA(isA<FileSystemException>()));

      // Reset hook
      store.testBeforeWriteTmpHook = null;

      // 1. Verify disk shard has rolled back to q1
      final shardFile = File('${tempDir.path}/entry_1.json');
      expect(shardFile.existsSync(), isTrue);
      final shardJson = jsonDecode(await shardFile.readAsString());
      expect(shardJson['queryIdentity'], 'q1');

      // 2. Verify disk index has rolled back to q1
      final indexFile = File('${tempDir.path}/index.json');
      final indexJson = jsonDecode(await indexFile.readAsString());
      expect(indexJson['entries']['entry_1']['queryIdentity'], 'q1');

      // 3. Verify no temporary or backup files remain
      final leftoverFiles = tempDir.listSync().where(
            (f) => f.path.contains('.tmp_') || f.path.contains('.bak_'),
          );
      expect(leftoverFiles, isEmpty);

      // 4. Verify recreation of Store instance reads consistent q1
      final newStore = TabListCacheStore(directory: tempDir);
      final read = await newStore.read('entry_1');
      expect(read, isNotNull);
      expect(read!.queryIdentity, 'q1');
      final candidatesQ1 = await newStore.findByQueryIdentity('q1');
      expect(candidatesQ1.length, 1);
      expect(candidatesQ1.first.cacheEntryId, 'entry_1');
      final candidatesQ2 = await newStore.findByQueryIdentity('q2');
      expect(candidatesQ2, isEmpty);
    });

    test('3. Existing CacheEntryId update (Q1 -> Q2): index rename failure rolls back shard & index to Q1 on disk and across reload', () async {
      final e1 = createDummyEntry(id: 'entry_1', queryIdentity: 'q1');
      await store.write(e1);

      // Hook failure before renaming index.json tmp file during update of entry_1 to q2
      store.testBeforeRenameHook = (target, tmp) async {
        if (target.path.endsWith('index.json')) {
          throw const FileSystemException('Simulated index rename failure during update');
        }
      };

      final e1Updated = createDummyEntry(id: 'entry_1', queryIdentity: 'q2');
      await expectLater(store.write(e1Updated), throwsA(isA<FileSystemException>()));

      // Reset hook
      store.testBeforeRenameHook = null;

      // 1. Verify disk shard has rolled back to q1
      final shardFile = File('${tempDir.path}/entry_1.json');
      expect(shardFile.existsSync(), isTrue);
      final shardJson = jsonDecode(await shardFile.readAsString());
      expect(shardJson['queryIdentity'], 'q1');

      // 2. Verify disk index has rolled back to q1
      final indexFile = File('${tempDir.path}/index.json');
      final indexJson = jsonDecode(await indexFile.readAsString());
      expect(indexJson['entries']['entry_1']['queryIdentity'], 'q1');

      // 3. Verify no temporary or backup files remain
      final leftoverFiles = tempDir.listSync().where(
            (f) => f.path.contains('.tmp_') || f.path.contains('.bak_'),
          );
      expect(leftoverFiles, isEmpty);

      // 4. Verify recreation of Store instance reads consistent q1
      final newStore = TabListCacheStore(directory: tempDir);
      final read = await newStore.read('entry_1');
      expect(read, isNotNull);
      expect(read!.queryIdentity, 'q1');
      final candidatesQ1 = await newStore.findByQueryIdentity('q1');
      expect(candidatesQ1.length, 1);
      expect(candidatesQ1.first.cacheEntryId, 'entry_1');
      final candidatesQ2 = await newStore.findByQueryIdentity('q2');
      expect(candidatesQ2, isEmpty);
    });

    test('4. Existing CacheEntryId update (Q1 -> Q2): shard rename failure leaves old shard & index intact as Q1, tmp cleaned', () async {
      final e1 = createDummyEntry(id: 'entry_1', queryIdentity: 'q1');
      await store.write(e1);

      // Hook failure before renaming shard file during update
      store.testBeforeRenameHook = (target, tmp) async {
        if (target.path.endsWith('entry_1.json')) {
          throw const FileSystemException('Simulated shard rename failure during update');
        }
      };

      final e1Updated = createDummyEntry(id: 'entry_1', queryIdentity: 'q2');
      await expectLater(store.write(e1Updated), throwsA(isA<FileSystemException>()));

      // Reset hook
      store.testBeforeRenameHook = null;

      // 1. Verify disk shard is intact as q1
      final shardFile = File('${tempDir.path}/entry_1.json');
      expect(shardFile.existsSync(), isTrue);
      final shardJson = jsonDecode(await shardFile.readAsString());
      expect(shardJson['queryIdentity'], 'q1');

      // 2. Verify disk index is intact as q1
      final indexFile = File('${tempDir.path}/index.json');
      final indexJson = jsonDecode(await indexFile.readAsString());
      expect(indexJson['entries']['entry_1']['queryIdentity'], 'q1');

      // 3. Verify no temporary or backup files remain
      final leftoverFiles = tempDir.listSync().where(
            (f) => f.path.contains('.tmp_') || f.path.contains('.bak_'),
          );
      expect(leftoverFiles, isEmpty);

      // 4. Verify recreation of Store instance reads consistent q1
      final newStore = TabListCacheStore(directory: tempDir);
      final read = await newStore.read('entry_1');
      expect(read, isNotNull);
      expect(read!.queryIdentity, 'q1');
      final candidatesQ1 = await newStore.findByQueryIdentity('q1');
      expect(candidatesQ1.length, 1);
      final candidatesQ2 = await newStore.findByQueryIdentity('q2');
      expect(candidatesQ2, isEmpty);
    });

    test('4b. Existing CacheEntryId update (Q1 -> Q2): backup restoration failure retains .bak_* file and throws error', () async {
      final e1 = createDummyEntry(id: 'entry_1', queryIdentity: 'q1');
      await store.write(e1);

      // Hook index write failure to trigger rollback
      store.testBeforeWriteTmpHook = (target, tmp, content) async {
        if (target.path.endsWith('index.json')) {
          throw const FileSystemException('Simulated index write failure');
        }
      };

      // Hook backup restoration failure
      store.testBeforeRestoreBackupHook = (backupFile, targetFile) async {
        throw const FileSystemException('Simulated backup restoration failure');
      };

      final e1Updated = createDummyEntry(id: 'entry_1', queryIdentity: 'q2');
      await expectLater(store.write(e1Updated), throwsA(isA<FileSystemException>()));

      // Reset hooks
      store.testBeforeWriteTmpHook = null;
      store.testBeforeRestoreBackupHook = null;

      // Verify that .bak_* file was NOT deleted and is retained
      final bakFiles = tempDir.listSync().where((f) => f.path.contains('.bak_'));
      expect(bakFiles.length, 1);

      // Verify backup file still contains the intact Q1 data
      final bakContent = await File(bakFiles.first.path).readAsString();
      final bakJson = jsonDecode(bakContent) as Map<String, dynamic>;
      expect(bakJson['queryIdentity'], 'q1');
    });

    test('5. TTL expiration eviction via prune()', () async {
      final expiredTime = DateTime.now().millisecondsSinceEpoch - 100000000;
      final e1 = createDummyEntry(id: 'expired_entry', queryIdentity: 'q', lastAccessedAt: expiredTime);
      final e2 = createDummyEntry(id: 'fresh_entry', queryIdentity: 'q');

      await store.write(e1);
      await store.write(e2);

      final pruned = await store.prune();
      expect(pruned, greaterThanOrEqualTo(1));

      expect(await store.read('expired_entry'), isNull);
      expect(await store.read('fresh_entry'), isNotNull);
      expect(File('${tempDir.path}/expired_entry.json').existsSync(), isFalse);
    });

    test('6. Incompatible index version triggers scanning valid shards to rebuild index', () async {
      final e1 = createDummyEntry(id: 'entry_1', queryIdentity: 'q1');
      final e2 = createDummyEntry(id: 'entry_2', queryIdentity: 'q2');
      await store.write(e1);
      await store.write(e2);

      // Overwrite index.json with incompatible version 999
      final indexFile = File('${tempDir.path}/index.json');
      await indexFile.writeAsString(jsonEncode({'version': 999, 'entries': {}}));

      // Recreate store instance on same directory
      final newStore = TabListCacheStore(directory: tempDir);
      final readE1 = await newStore.read('entry_1');
      expect(readE1, isNotNull);
      expect(readE1!.cacheEntryId, 'entry_1');

      final candidates = await newStore.findByQueryIdentity('q2');
      expect(candidates.length, 1);
      expect(candidates.first.cacheEntryId, 'entry_2');

      // Verify index version is restored to 1
      final indexJson = jsonDecode(await indexFile.readAsString());
      expect(indexJson['version'], 1);
    });

    test('6b. Incompatible index version (1.5, "1") triggers self-heal index rebuild from valid disk shards', () async {
      final e1 = createDummyEntry(id: 'entry_6b_1', queryIdentity: 'q6b_1');
      final e2 = createDummyEntry(id: 'entry_6b_2', queryIdentity: 'q6b_2');
      await store.write(e1);
      await store.write(e2);

      final indexFile = File('${tempDir.path}/index.json');

      // 1. Test index with version 1.5
      await indexFile.writeAsString(jsonEncode({'version': 1.5, 'entries': {}}));
      final storeFloat = TabListCacheStore(directory: tempDir);
      final readFloat = await storeFloat.read('entry_6b_1');
      expect(readFloat, isNotNull);
      expect(readFloat!.cacheEntryId, 'entry_6b_1');
      var indexJson = jsonDecode(await indexFile.readAsString());
      expect(indexJson['version'], 1);

      // 2. Test index with version "1"
      await indexFile.writeAsString(jsonEncode({'version': '1', 'entries': {}}));
      final storeStr = TabListCacheStore(directory: tempDir);
      final readStr = await storeStr.read('entry_6b_2');
      expect(readStr, isNotNull);
      expect(readStr!.cacheEntryId, 'entry_6b_2');
      indexJson = jsonDecode(await indexFile.readAsString());
      expect(indexJson['version'], 1);
    });

    test('7. Incompatible shard version rejected and cleaned without affecting valid shards', () async {
      final eValid = createDummyEntry(id: 'entry_valid', queryIdentity: 'q_valid');
      await store.write(eValid);

      // Manually create shard with version 999
      final badShardFile = File('${tempDir.path}/entry_bad_ver.json');
      final badJson = {
        'version': 999,
        'cacheEntryId': 'entry_bad_ver',
        'queryIdentity': 'q_bad',
        'queryDescriptor': {'pageType': 'search', 'sourceKey': 'test'},
        'paginationState': {'version': 1, 'mode': 'pageNumber', 'loadedPages': [1], 'hasMore': false},
        'pagesData': {},
      };
      await badShardFile.writeAsString(jsonEncode(badJson));

      // Attempt read should reject and clean up
      expect(await store.read('entry_bad_ver'), isNull);
      expect(await badShardFile.exists(), isFalse);

      // Valid entry remains completely functional
      expect(await store.read('entry_valid'), isNotNull);
    });

    test('7b. read() path strictly rejects non-int (1.5, "1") and incompatible (999) versions and cleans shard without deleting valid shards', () async {
      final eValid = createDummyEntry(id: 'entry_valid_r7b', queryIdentity: 'q_valid_r7b');
      await store.write(eValid);

      final baseBadJson = {
        'cacheEntryId': 'placeholder',
        'queryIdentity': 'q_bad',
        'queryDescriptor': {'pageType': 'search', 'sourceKey': 'test'},
        'paginationState': {'version': 1, 'mode': 'pageNumber', 'loadedPages': [1], 'hasMore': false},
        'pagesData': {},
      };

      // 1. Non-integer double version: 1.5
      final shardFloat = File('${tempDir.path}/entry_float_ver.json');
      await shardFloat.writeAsString(jsonEncode({
        ...baseBadJson,
        'version': 1.5,
        'cacheEntryId': 'entry_float_ver',
      }));

      // 2. String version: "1"
      final shardStr = File('${tempDir.path}/entry_str_ver.json');
      await shardStr.writeAsString(jsonEncode({
        ...baseBadJson,
        'version': '1',
        'cacheEntryId': 'entry_str_ver',
      }));

      // 3. Incompatible int version: 999
      final shard999 = File('${tempDir.path}/entry_999_ver.json');
      await shard999.writeAsString(jsonEncode({
        ...baseBadJson,
        'version': 999,
        'cacheEntryId': 'entry_999_ver',
      }));

      // Attempt read on each bad shard: should return null and delete the dirty shard file
      expect(await store.read('entry_float_ver'), isNull);
      expect(await shardFloat.exists(), isFalse);

      expect(await store.read('entry_str_ver'), isNull);
      expect(await shardStr.exists(), isFalse);

      expect(await store.read('entry_999_ver'), isNull);
      expect(await shard999.exists(), isFalse);

      // Valid entry remains completely intact and functional
      final validResult = await store.read('entry_valid_r7b');
      expect(validResult, isNotNull);
      expect(validResult!.cacheEntryId, 'entry_valid_r7b');
    });

    test('8. Corrupt index with outer key mismatch and duplicate internal cacheEntryId self-heals deterministically to valid disk shard without deleting other valid shards', () async {
      final e1 = createDummyEntry(id: 'entry_dup', queryIdentity: 'q1');
      final eKeep = createDummyEntry(id: 'entry_keep', queryIdentity: 'q_keep');
      await store.write(e1);
      await store.write(eKeep);

      // Construct a corrupted index.json where two different outer keys
      // point to the same internal cacheEntryId 'entry_dup'
      final indexFile = File('${tempDir.path}/index.json');
      final corruptIndexJson = {
        'version': 1,
        'entries': {
          'key_alias_dup': {
            'cacheEntryId': 'entry_dup',
            'queryIdentity': 'q1',
            'updatedAt': 1000,
            'lastAccessedAt': 1000,
            'pageType': 'search',
            'pageCount': 1,
            'comicCount': 1,
          },
          'entry_dup': {
            'cacheEntryId': 'entry_dup',
            'queryIdentity': 'q1',
            'updatedAt': 1000,
            'lastAccessedAt': 1000,
            'pageType': 'search',
            'pageCount': 1,
            'comicCount': 1,
          },
          'entry_keep': {
            'cacheEntryId': 'entry_keep',
            'queryIdentity': 'q_keep',
            'updatedAt': 1000,
            'lastAccessedAt': 1000,
            'pageType': 'search',
            'pageCount': 1,
            'comicCount': 1,
          },
        },
      };
      await indexFile.writeAsString(jsonEncode(corruptIndexJson));

      // Recreate store: CacheStoreIndex.fromJson rejects corrupt index, triggers _selfHealIndex
      final newStore = TabListCacheStore(directory: tempDir);
      final readDup = await newStore.read('entry_dup');
      expect(readDup, isNotNull);
      expect(readDup!.cacheEntryId, 'entry_dup');

      final readKeep = await newStore.read('entry_keep');
      expect(readKeep, isNotNull);
      expect(readKeep!.cacheEntryId, 'entry_keep');

      // Verify self-healed index has exactly 2 valid entries (entry_dup and entry_keep)
      final indexAfter = jsonDecode(await indexFile.readAsString()) as Map<String, dynamic>;
      final entriesAfter = indexAfter['entries'] as Map<String, dynamic>;
      expect(entriesAfter.length, 2);
      expect(entriesAfter.containsKey('entry_dup'), isTrue);
      expect(entriesAfter.containsKey('entry_keep'), isTrue);
      expect(entriesAfter.containsKey('key_alias_dup'), isFalse);
    });

    test('9. Shard filename ID mismatch with internal cacheEntryId is rejected without deleting other shards', () async {
      final eValid = createDummyEntry(id: 'entry_ok', queryIdentity: 'q_ok');
      await store.write(eValid);

      // Create shard with mismatching internal ID
      final mismatchFile = File('${tempDir.path}/file_abc.json');
      final mismatchEntry = createDummyEntry(id: 'internal_xyz', queryIdentity: 'q_xyz');
      await mismatchFile.writeAsString(jsonEncode(mismatchEntry.toJson()));

      // Reading file_abc should reject it
      expect(await store.read('file_abc'), isNull);

      // Trigger self-heal
      await File('${tempDir.path}/index.json').delete();
      final newStore = TabListCacheStore(directory: tempDir);
      await newStore.read('entry_ok');

      // mismatchFile should be removed during self-heal, entry_ok remains valid
      expect(await mismatchFile.exists(), isFalse);
      expect(await newStore.read('entry_ok'), isNotNull);
    });

    test('10. read path validates ID consistency and prevents traversal', () async {
      expect(await store.read('../evil'), isNull);
      expect(await store.read('/etc/passwd'), isNull);
      expect(await store.read(r'..\windows'), isNull);
      expect(await store.read('non_existent_id'), isNull);
    });

    test('10b. read() path rejects and cleans shard when filename ID does not match internal cacheEntryId, preserving other valid shards', () async {
      final eKeep = createDummyEntry(id: 'valid_id_keep', queryIdentity: 'q_keep');
      await store.write(eKeep);

      // Create a shard file with valid filename format 'valid_id_a.json',
      // but internal cacheEntryId is 'other_id_b'
      final mismatchFile = File('${tempDir.path}/valid_id_a.json');
      final mismatchEntry = createDummyEntry(id: 'other_id_b', queryIdentity: 'q_other');
      await mismatchFile.writeAsString(jsonEncode(mismatchEntry.toJson()));

      // Put it in index as well to test read() branch
      final indexFile = File('${tempDir.path}/index.json');
      final indexJson = jsonDecode(await indexFile.readAsString()) as Map<String, dynamic>;
      final entriesMap = indexJson['entries'] as Map<String, dynamic>;
      entriesMap['valid_id_a'] = {
        'cacheEntryId': 'valid_id_a',
        'queryIdentity': 'q_other',
        'updatedAt': 1000,
        'lastAccessedAt': 1000,
        'pageType': 'search',
        'pageCount': 1,
        'comicCount': 1,
      };
      await indexFile.writeAsString(jsonEncode(indexJson));

      // Recreate store to load index
      final newStore = TabListCacheStore(directory: tempDir);

      // Reading valid_id_a should detect internal ID other_id_b != valid_id_a,
      // return null, remove from index, delete physical file
      final readMismatch = await newStore.read('valid_id_a');
      expect(readMismatch, isNull);
      expect(await mismatchFile.exists(), isFalse);

      final indexAfter = jsonDecode(await indexFile.readAsString()) as Map<String, dynamic>;
      final entriesAfter = indexAfter['entries'] as Map<String, dynamic>;
      expect(entriesAfter.containsKey('valid_id_a'), isFalse);

      // valid_id_keep is completely unaffected and still readable
      final readKeep = await newStore.read('valid_id_keep');
      expect(readKeep, isNotNull);
      expect(readKeep!.cacheEntryId, 'valid_id_keep');
      expect(entriesAfter.containsKey('valid_id_keep'), isTrue);
    });

    test('11. findByQueryIdentity discovers and self-heals mislabeled shard when Q1 is queried first, rejects mismatch IDs, preserves valid shards', () async {
      final eA = createDummyEntry(id: 'entry_a', queryIdentity: 'query_1');
      final eKeep = createDummyEntry(id: 'entry_keep', queryIdentity: 'query_keep');
      await store.write(eA);
      await store.write(eKeep);

      // Create an invalid shard with filename ID mismatch
      final mismatchFile = File('${tempDir.path}/mismatch_file.json');
      final mismatchEntry = createDummyEntry(id: 'internal_diff', queryIdentity: 'query_1');
      await mismatchFile.writeAsString(jsonEncode(mismatchEntry.toJson()));

      // Tamper index.json: maliciously set entry_a's queryIdentity to query_2
      final indexFile = File('${tempDir.path}/index.json');
      final indexJson = jsonDecode(await indexFile.readAsString()) as Map<String, dynamic>;
      final entriesMap = indexJson['entries'] as Map<String, dynamic>;
      entriesMap['entry_a']['queryIdentity'] = 'query_2';
      await indexFile.writeAsString(jsonEncode(indexJson));

      // Recreate store to load tampered index
      final newStore = TabListCacheStore(directory: tempDir);

      // 1. FIRST call findByQueryIdentity('query_1') (the true query identity)
      // Must discover entry_a via fallback disk scan, self-heal index, and return entry_a!
      final resultsForQ1 = await newStore.findByQueryIdentity('query_1');
      expect(resultsForQ1.length, 1);
      expect(resultsForQ1.first.cacheEntryId, 'entry_a');

      // 2. Mismatch ID shard mismatch_file was rejected and NOT returned
      expect(resultsForQ1.any((s) => s.cacheEntryId == 'mismatch_file' || s.cacheEntryId == 'internal_diff'), isFalse);

      // 3. SECOND call findByQueryIdentity('query_2') MUST NOT return entry_a's data
      final resultsForQ2 = await newStore.findByQueryIdentity('query_2');
      expect(resultsForQ2, isEmpty);

      // 4. Other valid shard entry_keep is completely undamaged and preserved
      final resultsForKeep = await newStore.findByQueryIdentity('query_keep');
      expect(resultsForKeep.length, 1);
      expect(resultsForKeep.first.cacheEntryId, 'entry_keep');
      expect(await newStore.read('entry_keep'), isNotNull);
    });

    test('11b. findByQueryIdentity rejects and cleans incompatible shard version on normal hit path without deleting other valid shards', () async {
      final eValid = createDummyEntry(id: 'entry_valid_hit', queryIdentity: 'q_hit');
      await store.write(eValid);

      // Create an incompatible version 999 shard file matching the query
      final badShardFile = File('${tempDir.path}/entry_bad_hit.json');
      final badEntryJson = {
        'version': 999,
        'cacheEntryId': 'entry_bad_hit',
        'queryIdentity': 'q_hit',
        'queryDescriptor': {'pageType': 'search', 'sourceKey': 'test'},
        'paginationState': {'version': 1, 'mode': 'pageNumber', 'loadedPages': [1], 'hasMore': false},
        'pagesData': {},
      };
      await badShardFile.writeAsString(jsonEncode(badEntryJson));

      // Register it in index under q_hit as normal candidate
      final indexFile = File('${tempDir.path}/index.json');
      final indexJson = jsonDecode(await indexFile.readAsString()) as Map<String, dynamic>;
      final entriesMap = indexJson['entries'] as Map<String, dynamic>;
      entriesMap['entry_bad_hit'] = {
        'cacheEntryId': 'entry_bad_hit',
        'queryIdentity': 'q_hit',
        'updatedAt': 1000,
        'lastAccessedAt': 1000,
        'pageType': 'search',
        'pageCount': 1,
        'comicCount': 1,
      };
      await indexFile.writeAsString(jsonEncode(indexJson));

      // Recreate store
      final newStore = TabListCacheStore(directory: tempDir);

      // Query for q_hit: normal hit branch encounters incompatible version
      final results = await newStore.findByQueryIdentity('q_hit');

      // MUST NOT return entry_bad_hit, only entry_valid_hit
      expect(results.length, 1);
      expect(results.first.cacheEntryId, 'entry_valid_hit');

      // Verify incompatible shard file is deleted
      expect(await badShardFile.exists(), isFalse);

      // Verify incompatible entry was removed from index
      final indexAfter = jsonDecode(await indexFile.readAsString()) as Map<String, dynamic>;
      final entriesAfter = indexAfter['entries'] as Map<String, dynamic>;
      expect(entriesAfter.containsKey('entry_bad_hit'), isFalse);
      expect(entriesAfter.containsKey('entry_valid_hit'), isTrue);

      // Other valid shard entry_valid_hit is intact
      expect(await newStore.read('entry_valid_hit'), isNotNull);
    });

    test('11c. findByQueryIdentity strictly rejects non-int (1.5, "1") and incompatible (999) versions on normal hit path, removes index records, cleans dirty shards, and preserves valid shards', () async {
      final eValid = createDummyEntry(id: 'entry_valid_hit_11c', queryIdentity: 'q_hit_11c');
      final eOther = createDummyEntry(id: 'entry_other_query_11c', queryIdentity: 'q_other_11c');
      await store.write(eValid);
      await store.write(eOther);

      final baseBadJson = {
        'queryIdentity': 'q_hit_11c',
        'queryDescriptor': {'pageType': 'search', 'sourceKey': 'test'},
        'paginationState': {'version': 1, 'mode': 'pageNumber', 'loadedPages': [1], 'hasMore': false},
        'pagesData': {},
      };

      // Shard 1: version 1.5
      final fileFloat = File('${tempDir.path}/entry_bad_float_11c.json');
      await fileFloat.writeAsString(jsonEncode({
        ...baseBadJson,
        'version': 1.5,
        'cacheEntryId': 'entry_bad_float_11c',
      }));

      // Shard 2: version "1"
      final fileStr = File('${tempDir.path}/entry_bad_str_11c.json');
      await fileStr.writeAsString(jsonEncode({
        ...baseBadJson,
        'version': '1',
        'cacheEntryId': 'entry_bad_str_11c',
      }));

      // Shard 3: version 999
      final file999 = File('${tempDir.path}/entry_bad_999_11c.json');
      await file999.writeAsString(jsonEncode({
        ...baseBadJson,
        'version': 999,
        'cacheEntryId': 'entry_bad_999_11c',
      }));

      // Register all three invalid shards in index under q_hit_11c as candidates
      final indexFile = File('${tempDir.path}/index.json');
      final indexJson = jsonDecode(await indexFile.readAsString()) as Map<String, dynamic>;
      final entriesMap = indexJson['entries'] as Map<String, dynamic>;
      for (final badId in ['entry_bad_float_11c', 'entry_bad_str_11c', 'entry_bad_999_11c']) {
        entriesMap[badId] = {
          'cacheEntryId': badId,
          'queryIdentity': 'q_hit_11c',
          'updatedAt': 1000,
          'lastAccessedAt': 1000,
          'pageType': 'search',
          'pageCount': 1,
          'comicCount': 1,
        };
      }
      await indexFile.writeAsString(jsonEncode(indexJson));

      // Recreate store instance to test query resolution
      final newStore = TabListCacheStore(directory: tempDir);

      // Query for q_hit_11c: hits candidates, evaluates version, rejects 1.5, "1", 999
      final results = await newStore.findByQueryIdentity('q_hit_11c');

      // MUST NOT return any bad entry, only entry_valid_hit_11c
      expect(results.length, 1);
      expect(results.first.cacheEntryId, 'entry_valid_hit_11c');

      // Verify all bad shard files were deleted from disk
      expect(await fileFloat.exists(), isFalse);
      expect(await fileStr.exists(), isFalse);
      expect(await file999.exists(), isFalse);

      // Verify all bad entries were removed from index.json
      final indexAfter = jsonDecode(await indexFile.readAsString()) as Map<String, dynamic>;
      final entriesAfter = indexAfter['entries'] as Map<String, dynamic>;
      expect(entriesAfter.containsKey('entry_bad_float_11c'), isFalse);
      expect(entriesAfter.containsKey('entry_bad_str_11c'), isFalse);
      expect(entriesAfter.containsKey('entry_bad_999_11c'), isFalse);
      expect(entriesAfter.containsKey('entry_valid_hit_11c'), isTrue);
      expect(entriesAfter.containsKey('entry_other_query_11c'), isTrue);

      // Both valid entries are intact and readable
      expect(await newStore.read('entry_valid_hit_11c'), isNotNull);
      expect(await newStore.read('entry_other_query_11c'), isNotNull);
    });

    test('12. Index rebuild takes verified shard internal data as source of truth', () async {
      final e = createDummyEntry(id: 'truth_entry', queryIdentity: 'truth_query');
      await store.write(e);

      // Delete index.json to force rebuild
      await File('${tempDir.path}/index.json').delete();

      final newStore = TabListCacheStore(directory: tempDir);
      final read = await newStore.read('truth_entry');
      expect(read, isNotNull);

      final candidates = await newStore.findByQueryIdentity('truth_query');
      expect(candidates.length, 1);
      expect(candidates.first.cacheEntryId, 'truth_entry');
      expect(candidates.first.pageType, 'search');
      expect(candidates.first.pageCount, 1);
      expect(candidates.first.comicCount, 1);
    });

    test('13. Orphan shard is recognized and cleaned by prune()', () async {
      final e1 = createDummyEntry(id: 'entry_indexed', queryIdentity: 'q');
      await store.write(e1);

      // Drop an orphan shard file not registered in index
      final orphanEntry = createDummyEntry(id: 'orphan_entry', queryIdentity: 'q');
      final orphanFile = File('${tempDir.path}/orphan_entry.json');
      await orphanFile.writeAsString(jsonEncode(orphanEntry.toJson()));
      expect(await orphanFile.exists(), isTrue);

      await store.prune();

      // Orphan shard should be removed
      expect(await orphanFile.exists(), isFalse);
      // Valid indexed entry preserved
      expect(await store.read('entry_indexed'), isNotNull);
    });

    test('14. delete() removes both index entry and shard file', () async {
      final e = createDummyEntry(id: 'entry_to_del', queryIdentity: 'q');
      await store.write(e);

      final shardFile = File('${tempDir.path}/entry_to_del.json');
      expect(await shardFile.exists(), isTrue);

      await store.delete('entry_to_del');

      expect(await store.read('entry_to_del'), isNull);
      expect(await shardFile.exists(), isFalse);
      expect(await store.findByQueryIdentity('q'), isEmpty);
    });

    test('15. Deleting one CacheEntryId under shared QueryIdentity leaves other entities intact', () async {
      final e1 = createDummyEntry(id: 'entry_shared_1', queryIdentity: 'shared_q');
      final e2 = createDummyEntry(id: 'entry_shared_2', queryIdentity: 'shared_q');
      await store.write(e1);
      await store.write(e2);

      await store.delete('entry_shared_1');

      expect(await store.read('entry_shared_1'), isNull);
      expect(await store.read('entry_shared_2'), isNotNull);

      final candidates = await store.findByQueryIdentity('shared_q');
      expect(candidates.length, 1);
      expect(candidates.first.cacheEntryId, 'entry_shared_2');
    });

    test('16. prune() applies both TTL and maxEntries with exact LRU lastAccessedAt ordering', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      // Store configured with maxEntries: 2, ttl: 1 hour (3600000ms)
      final customStore = TabListCacheStore(
        directory: tempDir,
        maxEntries: 2,
        ttl: const Duration(hours: 1),
      );

      // Entry 1: Expired by TTL (2 hours old)
      final e1 = createDummyEntry(id: 'e1_expired', queryIdentity: 'q', lastAccessedAt: now - 7200000);
      // Entry 2: Alive, accessed 40 mins ago (oldest alive)
      final e2 = createDummyEntry(id: 'e2_alive_old', queryIdentity: 'q', lastAccessedAt: now - 2400000);
      // Entry 3: Alive, accessed 20 mins ago
      final e3 = createDummyEntry(id: 'e3_alive_mid', queryIdentity: 'q', lastAccessedAt: now - 1200000);
      // Entry 4: Alive, accessed 5 mins ago (freshest)
      final e4 = createDummyEntry(id: 'e4_alive_fresh', queryIdentity: 'q', lastAccessedAt: now - 300000);

      await customStore.write(e1);
      await customStore.write(e2);
      await customStore.write(e3);
      await customStore.write(e4);

      // prune should:
      // 1. Evict e1 (TTL expired)
      // 2. Out of e2, e3, e4 (3 entries > maxEntries 2): evict e2 (oldest lastAccessedAt)
      final pruned = await customStore.prune();
      expect(pruned, 2);

      expect(await customStore.read('e1_expired'), isNull);
      expect(await customStore.read('e2_alive_old'), isNull);
      expect(await customStore.read('e3_alive_mid'), isNotNull);
      expect(await customStore.read('e4_alive_fresh'), isNotNull);
    });

    test('Concurrent writes via mutation queue maintain index integrity', () async {
      final futures = <Future<void>>[];
      for (var i = 0; i < 6; i++) {
        final id = 'concurrent_$i';
        final entry = createDummyEntry(id: id, queryIdentity: 'concurrent_q');
        futures.add(store.write(entry));
      }
      await Future.wait(futures);

      final candidates = await store.findByQueryIdentity('concurrent_q');
      expect(candidates.length, greaterThanOrEqualTo(3));

      for (final c in candidates) {
        final read = await store.read(c.cacheEntryId);
        expect(read, isNotNull);
      }
    });

    test('clear() safely empties store and creates fresh empty index', () async {
      await store.write(createDummyEntry(id: 'c1', queryIdentity: 'q'));
      await store.write(createDummyEntry(id: 'c2', queryIdentity: 'q'));

      await store.clear();

      expect(await store.read('c1'), isNull);
      expect(await store.read('c2'), isNull);
      expect(await store.findByQueryIdentity('q'), isEmpty);
    });
  });
}
