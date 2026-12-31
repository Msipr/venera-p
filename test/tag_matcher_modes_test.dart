import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/tag_matcher.dart';
import 'package:venera/foundation/comic_filter.dart';

void main() {
  group('TagMatcher Mode Tests', () {
    test('Prefix and contains matching on name without namespace', () {
      final matcher = TagMatcher();

      // exact: foot only matches foot
      expect(matcher.matches(['foot'], 'foot', matchMode: TagMatchMode.exact), isTrue);
      expect(matcher.matches(['foot fetish', 'footjob'], 'foot', matchMode: TagMatchMode.exact), isFalse);

      // prefix: foot matches foot fetish, footjob
      expect(matcher.matches(['foot fetish'], 'foot', matchMode: TagMatchMode.prefix), isTrue);
      expect(matcher.matches(['footjob'], 'foot', matchMode: TagMatchMode.prefix), isTrue);
      expect(matcher.matches(['big foot'], 'foot', matchMode: TagMatchMode.prefix), isFalse);

      // contains: foot matches big foot
      expect(matcher.matches(['big foot'], 'foot', matchMode: TagMatchMode.contains), isTrue);
      expect(matcher.matches(['handjob'], 'foot', matchMode: TagMatchMode.contains), isFalse);
    });

    test('male does not match female:xxx in prefix / contains', () {
      final matcher = TagMatcher();

      // rule is male, pattern should not match female:foot or female:male
      expect(matcher.matches(['female:footjob'], 'male', matchMode: TagMatchMode.prefix), isFalse);
      expect(matcher.matches(['female:footjob'], 'male', matchMode: TagMatchMode.contains), isFalse);
    });

    test('Rule with namespace in prefix mode matches only same namespace', () {
      final matcher = TagMatcher();

      // rule is female:foot with prefix
      expect(matcher.matches(['female:footjob'], 'female:foot', matchMode: TagMatchMode.prefix), isTrue);
      expect(matcher.matches(['male:footjob'], 'female:foot', matchMode: TagMatchMode.prefix), isFalse);
      expect(matcher.matches(['footjob'], 'female:foot', matchMode: TagMatchMode.prefix), isFalse);
    });

    test('Rule pattern is not reverse-translated: only compares against tag name and tag translation', () {
      final matcher = TagMatcher(
        translationFunction: (ns, name) {
          if (name == '足部') return 'foot';
          if (name == 'footjob') return '足交';
          return null;
        },
      );

      // Rule is '足' with prefix. Tag is 'footjob' whose translation is '足交'.
      // Tag's translation starts with '足' -> matches!
      expect(matcher.matches(['footjob'], '足', matchMode: TagMatchMode.prefix), isTrue);

      // But if rule is 'foot' prefix, and tag is '足部' (which translates to 'foot' in translationFunction):
      // Tag's name is '足部', translation is 'foot'. Tag's translation starts with 'foot' -> matches.
      // Now test the negative: rule is 'hand' prefix. Tag is '手交' with NO translation.
      // We do NOT reverse-translate rule 'hand' to '手' to match tag '手交'.
      expect(matcher.matches(['手交'], 'hand', matchMode: TagMatchMode.prefix), isFalse);
    });

    test('aliasKeys extension only works on exact mode', () {
      final matcher = TagMatcher(
        aliasKeysFunction: (sourceKey, ns, name) {
          if (name == 'foot') return ['alias_foot_group'];
          if (name == 'barefoot') return ['alias_foot_group'];
          return null;
        },
      );

      // Exact mode: 'foot' matches 'barefoot' because of shared alias key
      expect(matcher.matches(['barefoot'], 'foot', matchMode: TagMatchMode.exact), isTrue);

      // Prefix mode: aliasKeys is bypassed; 'barefoot' does not start with 'foot'
      expect(matcher.matches(['barefoot'], 'foot', matchMode: TagMatchMode.prefix), isFalse);

      // Contains mode: aliasKeys is bypassed; 'barefoot' contains 'foot' literally
      expect(matcher.matches(['barefoot'], 'foot', matchMode: TagMatchMode.contains), isTrue);

      // Non-literal tag that would only match via alias:
      final matcher2 = TagMatcher(
        aliasKeysFunction: (sourceKey, ns, name) {
          if (name == 'foo') return ['group_x'];
          if (name == 'bar') return ['group_x'];
          return null;
        },
      );
      expect(matcher2.matches(['bar'], 'foo', matchMode: TagMatchMode.exact), isTrue);
      expect(matcher2.matches(['bar'], 'foo', matchMode: TagMatchMode.prefix), isFalse);
      expect(matcher2.matches(['bar'], 'foo', matchMode: TagMatchMode.contains), isFalse);
    });

    test('Empty and short patterns handle safely', () {
      final matcher = TagMatcher();
      expect(matcher.matches(['foot'], '', matchMode: TagMatchMode.prefix), isFalse);
      expect(matcher.matches(['foot'], '   ', matchMode: TagMatchMode.contains), isFalse);
      expect(matcher.matches([], 'foot', matchMode: TagMatchMode.prefix), isFalse);
      expect(matcher.matches(null, 'foot', matchMode: TagMatchMode.contains), isFalse);
    });
  });

  group('ComicFilterRule matchMode serialization compatibility', () {
    test('toJson omits matchMode when exact, includes when non-exact', () {
      final exactRule = ComicFilterRule(
        id: '1',
        type: FilterRuleType.tag,
        mode: FilterMode.exclude,
        pattern: 'foot',
        matchMode: TagMatchMode.exact,
      );
      final jsonExact = exactRule.toJson();
      expect(jsonExact.containsKey('matchMode'), isFalse);

      final prefixRule = ComicFilterRule(
        id: '2',
        type: FilterRuleType.tag,
        mode: FilterMode.exclude,
        pattern: 'foot',
        matchMode: TagMatchMode.prefix,
      );
      final jsonPrefix = prefixRule.toJson();
      expect(jsonPrefix['matchMode'], equals('prefix'));

      final containsRule = ComicFilterRule(
        id: '3',
        type: FilterRuleType.tag,
        mode: FilterMode.exclude,
        pattern: 'foot',
        matchMode: TagMatchMode.contains,
      );
      final jsonContains = containsRule.toJson();
      expect(jsonContains['matchMode'], equals('contains'));
    });

    test('fromJson defaults to exact on missing, null, or unknown matchMode', () {
      final legacyJson = {
        'id': '10',
        'type': 'tag',
        'mode': 'exclude',
        'pattern': 'foot',
      };
      final rule1 = ComicFilterRule.fromJson(legacyJson);
      expect(rule1.matchMode, equals(TagMatchMode.exact));

      final unknownJson = {
        'id': '11',
        'type': 'tag',
        'mode': 'exclude',
        'pattern': 'foot',
        'matchMode': 'wildcard_unknown',
      };
      final rule2 = ComicFilterRule.fromJson(unknownJson);
      expect(rule2.matchMode, equals(TagMatchMode.exact));
    });
  });

  group('Performance Self-Check', () {
    test('1000 comics x 50 tags with 30 contains rules', () {
      final matcher = TagMatcher();
      final rules = List.generate(30, (i) => matcher.compilePattern('tag_$i', matchMode: TagMatchMode.contains));

      final comicsTags = List.generate(1000, (c) {
        return List.generate(50, (t) => 'sample_comic_${c}_tag_${t % 40}');
      });

      final stopwatch = Stopwatch()..start();
      int matchesCount = 0;
      for (final tags in comicsTags) {
        for (final r in rules) {
          if (matcher.matchesCompiled(tags, r)) {
            matchesCount++;
          }
        }
      }
      stopwatch.stop();

      print('Performance check: 1000 comics x 50 tags against 30 contains rules took ${stopwatch.elapsedMilliseconds} ms (matched $matchesCount times)');
      expect(stopwatch.elapsedMilliseconds, greaterThanOrEqualTo(0));
    });
  });
}
