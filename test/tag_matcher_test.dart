import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/tag_matcher.dart';
import 'package:venera/utils/opencc.dart';

void main() {
  setUp(() {
    OpenCC.initForTest({
      '監': '监',
      '禁': '禁',
      '東': '东',
      '方': '方',
    });
  });

  group('TagMatcher Tests', () {
    test('Case-insensitivity & OpenCC simplified normalization', () {
      final matcher = TagMatcher();

      expect(matcher.matches(['Female:Stockings'], 'female:stockings'), isTrue);
      expect(matcher.matches(['female:stockings'], 'FEMALE:STOCKINGS'), isTrue);

      expect(matcher.matches(['东方project'], '東方project'), isTrue);
      expect(matcher.matches(['東方project'], '东方project'), isTrue);
    });

    test('With and without namespace strict semantics', () {
      final matcher = TagMatcher();

      expect(matcher.matches(['female:stockings'], 'female:stockings'), isTrue);
      expect(matcher.matches(['male:stockings'], 'female:stockings'), isFalse);

      expect(matcher.matches(['female:stockings'], 'stockings'), isTrue);
      expect(matcher.matches(['male:stockings'], 'stockings'), isTrue);

      expect(matcher.matches(['stockings'], 'female:stockings'), isFalse);
      expect(matcher.matches(['stockings'], 'stockings'), isTrue);
    });

    test('Male vs female non-cross-matching', () {
      final matcher = TagMatcher();

      final maleTags = ['male:stockings', 'male:swimsuit'];
      expect(matcher.matches(maleTags, 'female:stockings'), isFalse);
      expect(matcher.matches(maleTags, 'male:stockings'), isTrue);
    });

    test('Translated name matching via injected translation function', () {
      final matcher = TagMatcher(
        translationFunction: (namespace, name) {
          if (namespace == 'female' && name == 'stockings') {
            return '丝袜';
          }
          if (name == 'touhou') {
            return '东方';
          }
          return null;
        },
      );

      expect(matcher.matches(['female:stockings'], 'female:丝袜'), isTrue);
      expect(matcher.matches(['female:stockings'], '丝袜'), isTrue);
      expect(matcher.matches(['parody:touhou'], '东方'), isTrue);
    });

    test('Empty set and null tag semantics', () {
      final matcher = TagMatcher();

      expect(matcher.matchesAll(['female:stockings'], []), isTrue);
      expect(matcher.matchesAny(['female:stockings'], []), isFalse);

      expect(matcher.matchesAll(null, ['stockings']), isFalse);
      expect(matcher.matchesAll([], ['stockings']), isFalse);

      expect(matcher.matchesAny(null, ['stockings']), isFalse);
      expect(matcher.matchesAny([], ['stockings']), isFalse);

      expect(matcher.matches(null, 'stockings'), isFalse);
      expect(matcher.matches([], 'stockings'), isFalse);
    });

    test('matchesAll and matchesAny functionality', () {
      final matcher = TagMatcher();
      final tags = ['female:stockings', 'female:cat_ears', 'parody:touhou'];

      expect(matcher.matchesAll(tags, ['stockings', 'cat_ears']), isTrue);
      expect(matcher.matchesAll(tags, ['stockings', 'glasses']), isFalse);

      expect(matcher.matchesAny(tags, ['glasses', 'stockings']), isTrue);
      expect(matcher.matchesAny(tags, ['glasses', 'maid']), isFalse);
    });

    test('Cache clearing and LRU limit (exceeding 5000 entries)', () {
      final matcher = TagMatcher();

      for (int i = 0; i < 6000; i++) {
        matcher.normalize('Tag_$i');
      }

      expect(matcher.normalize('TAG_5999'), 'tag_5999');
      matcher.clearCaches();
      expect(matcher.normalize('TAG_1'), 'tag_1');
    });

    test('aliasKeys extension behavior', () {
      final aliasMap = {
        'sourceA:female:stockings': {'group_stockings'},
        'sourceB:other:pantyhose': {'group_stockings'},
      };

      final matcher = TagMatcher(
        aliasKeysFunction: (sourceKey, namespace, name) {
          final key = '${sourceKey ?? ""}:$namespace:$name';
          return aliasMap[key];
        },
      );

      expect(
        matcher.matches(
          ['female:stockings'],
          'other:pantyhose',
          sourceKey: 'sourceA',
        ),
        isFalse,
      );

      final compiledPattern = matcher.compilePattern(
        'other:pantyhose',
        sourceKey: 'sourceB',
      );
      expect(
        matcher.matchesCompiled(
          ['female:stockings'],
          compiledPattern,
          sourceKey: 'sourceA',
        ),
        isTrue,
      );

      final matcherNoAlias = TagMatcher();
      expect(
        matcherNoAlias.matches(
          ['female:stockings'],
          'other:pantyhose',
          sourceKey: 'sourceA',
        ),
        isFalse,
      );

      final matcherDisjoint = TagMatcher(
        aliasKeysFunction: (sourceKey, namespace, name) {
          if (name == 'stockings') return {'group_1'};
          if (name == 'pantyhose') return {'group_2'};
          return null;
        },
      );
      expect(
        matcherDisjoint.matches(
          ['female:stockings'],
          'other:pantyhose',
          sourceKey: 'sourceA',
        ),
        isFalse,
      );
    });
  });
}
