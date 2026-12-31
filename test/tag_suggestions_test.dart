import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/tag_suggestions.dart';

void main() {
  group('Tag Suggestions Pure Function Tests', () {
    final mockTranslationData = {
      'female': {
        'solo': '单人',
        'big breasts': '巨乳',
      },
      'male': {
        'solo': '单人',
        'teacher': '教师',
      },
    };

    final mockTagMappingLookup = {
      'single': 'solo',
    };

    test('English query matching', () {
      final results = matchTagSuggestions(
        query: 'sol',
        translationData: mockTranslationData,
        tagMappingLookup: mockTagMappingLookup,
      );

      expect(results.isNotEmpty, isTrue);
      expect(results.any((e) => e.englishName == 'solo'), isTrue);
    });

    test('Chinese query matching', () {
      final results = matchTagSuggestions(
        query: '巨乳',
        translationData: mockTranslationData,
        tagMappingLookup: mockTagMappingLookup,
      );

      expect(results.length, equals(1));
      expect(results.first.englishName, equals('big breasts'));
      expect(results.first.chineseName, equals('巨乳'));
      expect(results.first.namespace, equals('female'));
    });

    test('Empty and whitespace queries return empty list', () {
      expect(
        matchTagSuggestions(
          query: '',
          translationData: mockTranslationData,
        ),
        isEmpty,
      );
      expect(
        matchTagSuggestions(
          query: '   ',
          translationData: mockTranslationData,
        ),
        isEmpty,
      );
    });

    test('Special characters return no match gracefully', () {
      final results = matchTagSuggestions(
        query: '!@#\$%',
        translationData: mockTranslationData,
      );
      expect(results, isEmpty);
    });

    test('enableTagsTranslate == false disables dictionary candidates', () {
      final results = matchTagSuggestions(
        query: 'solo',
        translationData: mockTranslationData,
        extraTags: ['custom_tag'],
        enableTagsTranslate: false,
      );

      // Should not contain dictionary 'solo' candidate
      expect(results.any((e) => e.englishName == 'solo' && e.chineseName == '单人'), isFalse);
    });

    test('Synonym deduplication merges by canonical name and increments occurrenceCount', () {
      final results = matchTagSuggestions(
        query: 'solo',
        translationData: mockTranslationData,
        tagMappingLookup: mockTagMappingLookup,
      );

      // 'female:solo' and 'male:solo' both map to canonical 'solo'
      expect(results.length, equals(1));
      expect(results.first.canonicalName, equals('solo'));
      expect(results.first.occurrenceCount, equals(2));
    });
  });
}
