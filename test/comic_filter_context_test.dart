import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_filter.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/utils/opencc.dart';

void main() {
  setUp(() {
    OpenCC.initForTest({});
    appdata.settings['blockedWords'] = [];
    appdata.settings['comicFilterRules'] = [];
    appdata.settings['comicFilterContextSettings'] = {};
    appdata.settings['comicFilterEnabled'] = true;
    appdata.settings['comicFilterStrictInclude'] = false;
    appdata.settings['comicFilterApplyToLocal'] = false;
    ComicFilter.instance.invalidate();
  });

  group('ComicFilter Context Unit Tests', () {
    test('Legacy JSON compatibility and empty contexts list behavior', () {
      final legacyJson = {
        'id': 'legacy1',
        'type': 'keyword',
        'mode': 'exclude',
        'pattern': 'legacy_word',
      };
      final ruleLegacy = ComicFilterRule.fromJson(legacyJson);
      expect(ruleLegacy.contexts, isNull);

      final emptyContextsJson = {
        'id': 'empty_ctx',
        'type': 'keyword',
        'mode': 'exclude',
        'pattern': 'empty_word',
        'contexts': <String>[],
      };
      final ruleEmpty = ComicFilterRule.fromJson(emptyContextsJson);
      expect(ruleEmpty.contexts, isEmpty);

      appdata.settings['comicFilterRules'] = [legacyJson, emptyContextsJson];
      ComicFilter.instance.invalidate();

      final comicLegacy = Comic('legacy_word Title', '', '1', '', [], '', 'src', null, null);
      final comicEmpty = Comic('empty_word Title', '', '2', '', [], '', 'src', null, null);

      // Global rule (null contexts) applies everywhere.
      expect(ComicFilter.instance.shouldHide(comicLegacy, context: FilterContext.search), isTrue);
      // Empty contexts list rule is NOT global, so it never matches any known context.
      expect(ComicFilter.instance.shouldHide(comicEmpty, context: FilterContext.search), isFalse);
      expect(ComicFilter.instance.shouldHide(comicEmpty, context: null), isFalse);
    });

    test('context == null uses global rules only and ignores context settings', () {
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'global_rule',
          type: FilterRuleType.keyword,
          mode: FilterMode.exclude,
          pattern: 'global_keyword',
          contexts: null,
        ).toJson(),
        ComicFilterRule(
          id: 'search_rule',
          type: FilterRuleType.keyword,
          mode: FilterMode.exclude,
          pattern: 'search_keyword',
          contexts: ['search'],
        ).toJson(),
      ];
      ComicFilter.instance.invalidate();

      final comicGlobal = Comic('global_keyword Title', '', '1', '', [], '', 'src', null, null);
      final comicSearch = Comic('search_keyword Title', '', '2', '', [], '', 'src', null, null);

      expect(ComicFilter.instance.shouldHide(comicGlobal, context: null), isTrue);
      expect(ComicFilter.instance.shouldHide(comicSearch, context: null), isFalse);
    });

    test('Context specific rules active only in designated contexts', () {
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'rule_search',
          type: FilterRuleType.keyword,
          mode: FilterMode.exclude,
          pattern: 'exclusive_term',
          contexts: ['search', 'explore'],
        ).toJson(),
      ];
      ComicFilter.instance.invalidate();

      final comic = Comic('exclusive_term Title', '', '1', '', [], '', 'src', null, null);

      expect(ComicFilter.instance.shouldHide(comic, context: FilterContext.search), isTrue);
      expect(ComicFilter.instance.shouldHide(comic, context: FilterContext.explore), isTrue);
      expect(ComicFilter.instance.shouldHide(comic, context: FilterContext.category), isFalse);
      expect(ComicFilter.instance.shouldHide(comic, context: FilterContext.ranking), isFalse);
      expect(ComicFilter.instance.shouldHide(comic, context: FilterContext.favorites), isFalse);
      expect(ComicFilter.instance.shouldHide(comic, context: FilterContext.other), isFalse);
    });

    test('inheritGlobal toggle controls global rules and blockedWords in context', () {
      appdata.settings['blockedWords'] = ['blocked_word'];
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'global_rule',
          type: FilterRuleType.keyword,
          mode: FilterMode.exclude,
          pattern: 'global_word',
          contexts: null,
        ).toJson(),
        ComicFilterRule(
          id: 'search_rule',
          type: FilterRuleType.keyword,
          mode: FilterMode.exclude,
          pattern: 'search_word',
          contexts: ['search'],
        ).toJson(),
      ];

      // inheritGlobal = true (default)
      appdata.settings['comicFilterContextSettings'] = {
        'search': {'enabled': true, 'inheritGlobal': true},
      };
      ComicFilter.instance.invalidate();

      final comicGlobal = Comic('global_word Title', '', '1', '', [], '', 'src', null, null);
      final comicBlocked = Comic('blocked_word Title', '', '2', '', [], '', 'src', null, null);
      final comicSearch = Comic('search_word Title', '', '3', '', [], '', 'src', null, null);

      expect(ComicFilter.instance.shouldHide(comicGlobal, context: FilterContext.search), isTrue);
      expect(ComicFilter.instance.shouldHide(comicBlocked, context: FilterContext.search), isTrue);
      expect(ComicFilter.instance.shouldHide(comicSearch, context: FilterContext.search), isTrue);

      // inheritGlobal = false
      appdata.settings['comicFilterContextSettings'] = {
        'search': {'enabled': true, 'inheritGlobal': false},
      };
      ComicFilter.instance.invalidate();

      expect(ComicFilter.instance.shouldHide(comicGlobal, context: FilterContext.search), isFalse);
      expect(ComicFilter.instance.shouldHide(comicBlocked, context: FilterContext.search), isFalse);
      expect(ComicFilter.instance.shouldHide(comicSearch, context: FilterContext.search), isTrue);
    });

    test('Context enabled == false disables filtering for that context', () {
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'search_rule',
          type: FilterRuleType.keyword,
          mode: FilterMode.exclude,
          pattern: 'bad_word',
          contexts: ['search'],
        ).toJson(),
      ];
      appdata.settings['comicFilterContextSettings'] = {
        'search': {'enabled': false, 'inheritGlobal': true},
      };
      ComicFilter.instance.invalidate();

      final comic = Comic('bad_word Title', '', '1', '', [], '', 'src', null, null);

      expect(ComicFilter.instance.shouldHide(comic, context: FilterContext.search), isFalse);
    });

    test('Context + sourceKey combination filtering', () {
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'fav_srcA_rule',
          type: FilterRuleType.keyword,
          mode: FilterMode.exclude,
          pattern: 'target_word',
          sourceKey: 'sourceA',
          contexts: ['favorites'],
        ).toJson(),
      ];
      ComicFilter.instance.invalidate();

      final comicFavSrcA = Comic('target_word Title', '', '1', '', [], '', 'sourceA', null, null);
      final comicFavSrcB = Comic('target_word Title', '', '2', '', [], '', 'sourceB', null, null);
      final comicOtherSrcA = Comic('target_word Title', '', '3', '', [], '', 'sourceA', null, null);

      expect(ComicFilter.instance.shouldHide(comicFavSrcA, context: FilterContext.favorites), isTrue);
      expect(ComicFilter.instance.shouldHide(comicFavSrcB, context: FilterContext.favorites), isFalse);
      expect(ComicFilter.instance.shouldHide(comicOtherSrcA, context: FilterContext.search), isFalse);
    });

    test('Include rules in context active rule set evaluation', () {
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'inc_search',
          type: FilterRuleType.tag,
          mode: FilterMode.include,
          pattern: 'female:stockings',
          contexts: ['search'],
        ).toJson(),
      ];
      ComicFilter.instance.invalidate();

      final comicHit = Comic('Title', '', '1', '', ['female:stockings'], '', 'src', null, null);
      final comicMiss = Comic('Title', '', '2', '', ['female:swimsuit'], '', 'src', null, null);

      // Under search context, include rule is active. Miss gets hidden.
      expect(ComicFilter.instance.shouldHide(comicHit, context: FilterContext.search), isFalse);
      expect(ComicFilter.instance.shouldHide(comicMiss, context: FilterContext.search), isTrue);

      // Under category context, include rule is NOT active. Both pass.
      expect(ComicFilter.instance.shouldHide(comicHit, context: FilterContext.category), isFalse);
      expect(ComicFilter.instance.shouldHide(comicMiss, context: FilterContext.category), isFalse);
    });

    test('comicFilterContextSettings fallback and fault tolerance', () {
      appdata.settings['comicFilterContextSettings'] = {
        'search': {'enabled': 'invalid_bool', 'inheritGlobal': 123},
        'explore': 'invalid_map_structure',
      };
      ComicFilter.instance.invalidate();

      final searchSettings = ComicFilter.instance.getContextSettings(FilterContext.search);
      expect(searchSettings.enabled, isTrue);
      expect(searchSettings.inheritGlobal, isTrue);

      final exploreSettings = ComicFilter.instance.getContextSettings(FilterContext.explore);
      expect(exploreSettings.enabled, isTrue);
      expect(exploreSettings.inheritGlobal, isTrue);
    });
  });
}
