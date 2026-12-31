import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_filter.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/utils/opencc.dart';

void main() {
  setUp(() {
    OpenCC.initForTest({
      '監': '监',
      '禁': '禁',
      '東': '东',
      '方': '方',
    });

    appdata.settings['blockedWords'] = [];
    appdata.settings['comicFilterRules'] = [];
    appdata.settings['comicFilterEnabled'] = true;
    appdata.settings['comicFilterStrictInclude'] = false;
    appdata.settings['comicFilterApplyToLocal'] = false;
    ComicFilter.instance.invalidate();
  });

  group('ComicFilter Engine Tests', () {
    test('blockedWords equivalent to legacy isBlocked with case/OpenCC normalization', () {
      appdata.settings['blockedWords'] = ['监禁', 'Gag'];
      ComicFilter.instance.invalidate();

      final comic1 = Comic('Title 監禁', '', '1', '', [], '', 'sourceA', null, null);
      final comic2 = Comic('Normal Title', '', '2', '', ['female:gag'], '', 'sourceA', null, null);
      final comic3 = Comic('Clean Comic', '', '3', '', ['female:stockings'], '', 'sourceA', null, null);

      expect(ComicFilter.instance.shouldHide(comic1), isTrue);
      expect(ComicFilter.instance.shouldHide(comic2), isTrue);
      expect(ComicFilter.instance.shouldHide(comic3), isFalse);
    });

    test('Keyword rules do not use translation matching', () {
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'rule1',
          type: FilterRuleType.keyword,
          mode: FilterMode.exclude,
          pattern: '丝袜',
        ).toJson(),
      ];
      ComicFilter.instance.invalidate();

      final comicUntranslatedTag = Comic('Title', '', '1', '', ['female:stockings'], '', 'sourceA', null, null);
      final comicTitleWithWord = Comic('Title 丝袜', '', '2', '', [], '', 'sourceA', null, null);

      expect(ComicFilter.instance.shouldHide(comicUntranslatedTag), isFalse);
      expect(ComicFilter.instance.shouldHide(comicTitleWithWord), isTrue);
    });

    test('Exclude rules take priority over Include rules', () {
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'inc1',
          type: FilterRuleType.tag,
          mode: FilterMode.include,
          pattern: 'female:stockings',
        ).toJson(),
        ComicFilterRule(
          id: 'exc1',
          type: FilterRuleType.tag,
          mode: FilterMode.exclude,
          pattern: 'male:males_only',
        ).toJson(),
      ];
      ComicFilter.instance.invalidate();

      final comicBoth = Comic('Title', '', '1', '', ['female:stockings', 'male:males_only'], '', 'sourceA', null, null);
      final comicIncludeOnly = Comic('Title', '', '2', '', ['female:stockings'], '', 'sourceA', null, null);

      expect(ComicFilter.instance.shouldHide(comicBoth), isTrue);
      expect(ComicFilter.instance.shouldHide(comicIncludeOnly), isFalse);
    });

    test('Include rules behavior (hit vs miss)', () {
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'inc1',
          type: FilterRuleType.tag,
          mode: FilterMode.include,
          pattern: 'female:stockings',
        ).toJson(),
      ];
      ComicFilter.instance.invalidate();

      final comicHit = Comic('Title', '', '1', '', ['female:stockings'], '', 'sourceA', null, null);
      final comicMiss = Comic('Title', '', '2', '', ['female:swimsuit'], '', 'sourceA', null, null);

      expect(ComicFilter.instance.shouldHide(comicHit), isFalse);
      expect(ComicFilter.instance.shouldHide(comicMiss), isTrue);
    });

    test('Comics without tags under strict include switch', () {
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'inc1',
          type: FilterRuleType.tag,
          mode: FilterMode.include,
          pattern: 'female:stockings',
        ).toJson(),
      ];

      appdata.settings['comicFilterStrictInclude'] = false;
      ComicFilter.instance.invalidate();

      final comicNoTags = Comic('Title', '', '1', '', null, '', 'sourceA', null, null);
      expect(ComicFilter.instance.shouldHide(comicNoTags), isFalse);

      appdata.settings['comicFilterStrictInclude'] = true;
      ComicFilter.instance.invalidate();

      expect(ComicFilter.instance.shouldHide(comicNoTags), isTrue);
    });

    test('sourceKey scope behavior', () {
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'exc1',
          type: FilterRuleType.tag,
          mode: FilterMode.exclude,
          pattern: 'female:stockings',
          sourceKey: 'sourceA',
        ).toJson(),
      ];
      ComicFilter.instance.invalidate();

      final comicSourceA = Comic('Title', '', '1', '', ['female:stockings'], '', 'sourceA', null, null);
      final comicSourceB = Comic('Title', '', '2', '', ['female:stockings'], '', 'sourceB', null, null);

      expect(ComicFilter.instance.shouldHide(comicSourceA), isTrue);
      expect(ComicFilter.instance.shouldHide(comicSourceB), isFalse);
    });

    test('scope == local behavior with comicFilterApplyToLocal', () {
      appdata.settings['blockedWords'] = ['bad_word'];

      appdata.settings['comicFilterApplyToLocal'] = false;
      ComicFilter.instance.invalidate();

      final comic = Comic('bad_word Title', '', '1', '', [], '', 'sourceA', null, null);

      expect(ComicFilter.instance.shouldHide(comic, scope: FilterScope.network), isTrue);
      expect(ComicFilter.instance.shouldHide(comic, scope: FilterScope.local), isFalse);

      appdata.settings['comicFilterApplyToLocal'] = true;
      ComicFilter.instance.invalidate();

      expect(ComicFilter.instance.shouldHide(comic, scope: FilterScope.local), isTrue);
    });

    test('Malformed JSON elements skipped gracefully', () {
      appdata.settings['comicFilterRules'] = [
        {'invalid': 'data'},
        {'id': '1', 'type': 'invalid_type', 'mode': 'exclude', 'pattern': 'test'},
        ComicFilterRule(
          id: 'valid1',
          type: FilterRuleType.keyword,
          mode: FilterMode.exclude,
          pattern: 'blocked_title',
        ).toJson(),
      ];
      ComicFilter.instance.invalidate();

      final comic = Comic('blocked_title', '', '1', '', [], '', 'sourceA', null, null);
      expect(ComicFilter.instance.shouldHide(comic), isTrue);
    });

    test('Rule compilation before OpenCC init, then OpenCC init and invalidate()', () {
      OpenCC.initForTest({});

      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'trad_rule',
          type: FilterRuleType.tag,
          mode: FilterMode.exclude,
          pattern: '東方project',
        ).toJson(),
      ];
      ComicFilter.instance.invalidate();

      final comicSimp = Comic('Title', '', '1', '', ['parody:东方project'], '', 'sourceA', null, null);

      expect(ComicFilter.instance.shouldHide(comicSimp), isFalse);

      OpenCC.initForTest({
        '東': '东',
        '方': '方',
      });
      ComicFilter.instance.invalidate();

      expect(ComicFilter.instance.shouldHide(comicSimp), isTrue);
    });
  });
}
