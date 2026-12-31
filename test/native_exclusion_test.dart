import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_filter.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/native_exclusion.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/pages/search_result_page.dart';
import 'package:venera/pages/settings/content_filter_page.dart';
import 'package:venera/utils/tags_translation.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final file = File('assets/translation.json');
    if (file.existsSync()) {
      final jsonStr = file.readAsStringSync();
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      final Map<String, Map<String, String>> parsed = {};
      decoded.forEach((lang, map) {
        if (map is Map) {
          parsed[lang] = Map<String, String>.from(map);
        }
      });
      AppTranslation.translations = parsed;
    }

    // Load tags translation data for test environment
    final tagsFile = File('assets/tags.json');
    if (tagsFile.existsSync()) {
      final jsonStr = tagsFile.readAsStringSync();
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      decoded.forEach((key, value) {
        if (value is Map) {
          final Map<String, String> innerMap = {};
          value.forEach((k, v) {
            innerMap[k.toString()] = v.toString();
          });
          TagsTranslation.allData[key] = innerMap;
        }
      });
    }

    EHentaiNativeExclusionAdapter.ensureRegistered();
  });

  group('EHentaiNativeExclusionAdapter Pure Function Tests', () {
    late EHentaiNativeExclusionAdapter adapter;

    setUp(() {
      adapter = EHentaiNativeExclusionAdapter();
    });

    test('Rule with namespace produces -namespace:"tag\$"', () {
      final rules = [
        ComicFilterRule(
          id: 'r1',
          type: FilterRuleType.tag,
          mode: FilterMode.exclude,
          pattern: 'futanari',
          namespace: 'female',
        ),
      ];

      final result = adapter.processKeyword('naruto', rules);
      expect(result.nativeExclusionCount, 1);
      expect(result.exclusionTerms, equals(['-female:"futanari\$"']));
      expect(result.effectiveKeyword, equals('naruto -female:"futanari\$"'));
    });

    test('Rule without namespace looks up all matching namespaces in TagsTranslation', () {
      final rules = [
        ComicFilterRule(
          id: 'r1',
          type: FilterRuleType.tag,
          mode: FilterMode.exclude,
          pattern: 'futanari',
        ),
      ];

      final result = adapter.processKeyword('one piece', rules);
      expect(result.nativeExclusionCount, 1);
      expect(result.exclusionTerms, contains('-female:"futanari\$"'));
    });

    test('Chinese tag name reverse lookup converts to English tag in EHentai adapter', () {
      final rules = [
        ComicFilterRule(
          id: 'r1',
          type: FilterRuleType.tag,
          mode: FilterMode.exclude,
          pattern: '女仆装',
          namespace: 'female',
        ),
      ];

      final result = adapter.processKeyword('maid', rules);
      expect(result.nativeExclusionCount, 1);
      expect(result.exclusionTerms, equals(['-female:"maid\$"']));
    });

    test('Chinese tag name reverse lookup without namespace', () {
      final rules = [
        ComicFilterRule(
          id: 'r1',
          type: FilterRuleType.tag,
          mode: FilterMode.exclude,
          pattern: '扶她',
        ),
      ];

      final result = adapter.processKeyword('', rules);
      expect(result.nativeExclusionCount, 1);
      expect(result.exclusionTerms, contains('-female:"futanari\$"'));
      expect(result.effectiveKeyword, contains('-female:"futanari\$"'));
    });

    test('Tag or Chinese tag not in dictionary produces no native exclusion term', () {
      final rules = [
        ComicFilterRule(
          id: 'r1',
          type: FilterRuleType.tag,
          mode: FilterMode.exclude,
          pattern: 'non_existent_unknown_tag_xyz',
        ),
        ComicFilterRule(
          id: 'r2',
          type: FilterRuleType.tag,
          mode: FilterMode.exclude,
          pattern: '未知未在词库中文标签',
        ),
      ];

      final result = adapter.processKeyword('query', rules);
      expect(result.nativeExclusionCount, 0);
      expect(result.exclusionTerms, isEmpty);
      expect(result.effectiveKeyword, equals('query'));
    });

    test('Rule containing quote " or \$ produces no native exclusion term', () {
      final rules = [
        ComicFilterRule(
          id: 'r1',
          type: FilterRuleType.tag,
          mode: FilterMode.exclude,
          pattern: 'test"tag',
          namespace: 'female',
        ),
        ComicFilterRule(
          id: 'r2',
          type: FilterRuleType.tag,
          mode: FilterMode.exclude,
          pattern: 'test\$tag',
          namespace: 'female',
        ),
      ];

      final result = adapter.processKeyword('query', rules);
      expect(result.nativeExclusionCount, 0);
      expect(result.exclusionTerms, isEmpty);
    });

    test('Limit kNativeExclusionMax = 8 with all-or-nothing per rule capacity logic', () {
      final rules = [
        ComicFilterRule(id: '1', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'maid', namespace: 'female'),
        ComicFilterRule(id: '2', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'loli', namespace: 'female'),
        ComicFilterRule(id: '3', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'bbw', namespace: 'female'),
        ComicFilterRule(id: '4', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'milf', namespace: 'female'),
        ComicFilterRule(id: '5', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'ahegao', namespace: 'female'),
        ComicFilterRule(id: '6', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'elf', namespace: 'female'),
        ComicFilterRule(id: '7', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'glasses', namespace: 'female'),
        // 7 terms accumulated so far.
        // Rule 8 without namespace produces terms in multiple namespaces -> >1 term -> 7 + >1 > 8 -> skipped!
        ComicFilterRule(id: '8', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'incest'),
        // Rule 9 produces exactly 1 term -> 7 + 1 = 8 <= 8 -> included!
        ComicFilterRule(id: '9', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'bikini', namespace: 'female'),
      ];

      final result = adapter.processKeyword('test', rules);
      expect(result.exclusionTerms.length, equals(8));
      expect(result.exclusionTerms, contains('-female:"bikini\$"'));
    });

    test('Deduplication of identical terms does not exceed capacity', () {
      final rules = [
        ComicFilterRule(id: '1', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'maid', namespace: 'female'),
        ComicFilterRule(id: '2', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'maid', namespace: 'female'),
      ];

      final result = adapter.processKeyword('test', rules);
      expect(result.exclusionTerms.length, equals(1));
      expect(result.nativeExclusionCount, equals(2));
    });

    test('Non-exclude, keyword, and include rules do not generate native exclusion terms', () {
      final rules = [
        ComicFilterRule(id: '1', type: FilterRuleType.keyword, mode: FilterMode.exclude, pattern: 'spoiler'),
        ComicFilterRule(id: '2', type: FilterRuleType.tag, mode: FilterMode.include, pattern: 'romance'),
        ComicFilterRule(id: '3', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'futanari', enabled: false),
      ];

      final result = adapter.processKeyword('test', rules);
      expect(result.nativeExclusionCount, equals(0));
      expect(result.exclusionTerms, isEmpty);
    });

    test('Empty initial keyword produces query consisting only of native exclusion terms', () {
      final rules = [
        ComicFilterRule(id: '1', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'futanari', namespace: 'female'),
      ];

      final result = adapter.processKeyword('', rules);
      expect(result.effectiveKeyword, equals('-female:"futanari\$"'));
    });
  });

  group('ComicFilter.getApplicableTagExcludeRules Evaluation Order Tests', () {
    setUp(() {
      appdata.settings['comicFilterEnabled'] = true;
      appdata.settings['comicFilterNativeExclusion'] = true;
      appdata.settings['comicFilterContextSettings'] = {};
      appdata.settings['comicFilterRules'] = [];
    });

    test('Returns empty list when comicFilterEnabled is false', () {
      appdata.settings['comicFilterEnabled'] = false;
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(id: '1', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'futanari').toJson(),
      ];

      final rules = ComicFilter.instance.getApplicableTagExcludeRules('ehentai', FilterContext.search);
      expect(rules, isEmpty);
    });

    test('Returns empty list when comicFilterNativeExclusion is false', () {
      appdata.settings['comicFilterNativeExclusion'] = false;
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(id: '1', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'futanari').toJson(),
      ];

      final rules = ComicFilter.instance.getApplicableTagExcludeRules('ehentai', FilterContext.search);
      expect(rules, isEmpty);
    });

    test('Returns empty list when search context settings enabled is false', () {
      appdata.settings['comicFilterContextSettings'] = {
        'search': {'enabled': false, 'inheritGlobal': true},
      };
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(id: '1', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'futanari').toJson(),
      ];

      final rules = ComicFilter.instance.getApplicableTagExcludeRules('ehentai', FilterContext.search);
      expect(rules, isEmpty);
    });

    test('Filters global rules based on inheritGlobal setting', () {
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(id: 'global1', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'futanari').toJson(),
        ComicFilterRule(id: 'search1', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'maid', contexts: ['search']).toJson(),
      ];

      // inheritGlobal = false
      appdata.settings['comicFilterContextSettings'] = {
        'search': {'enabled': true, 'inheritGlobal': false},
      };
      var rules = ComicFilter.instance.getApplicableTagExcludeRules('ehentai', FilterContext.search);
      expect(rules.map((r) => r.id), equals(['search1']));

      // inheritGlobal = true
      appdata.settings['comicFilterContextSettings'] = {
        'search': {'enabled': true, 'inheritGlobal': true},
      };
      rules = ComicFilter.instance.getApplicableTagExcludeRules('ehentai', FilterContext.search);
      expect(rules.map((r) => r.id), containsAll(['global1', 'search1']));
    });

    test('Filters by sourceKey', () {
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(id: '1', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'futanari', sourceKey: 'manga_dex').toJson(),
        ComicFilterRule(id: '2', type: FilterRuleType.tag, mode: FilterMode.exclude, pattern: 'maid', sourceKey: 'ehentai').toJson(),
      ];

      final rules = ComicFilter.instance.getApplicableTagExcludeRules('ehentai', FilterContext.search);
      expect(rules.map((r) => r.id), equals(['2']));
    });

    test('Ignores legacy blockedWords and keyword/include rules', () {
      appdata.settings['blockedWords'] = ['spoiler_keyword'];
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(id: '1', type: FilterRuleType.keyword, mode: FilterMode.exclude, pattern: 'badword').toJson(),
        ComicFilterRule(id: '2', type: FilterRuleType.tag, mode: FilterMode.include, pattern: 'romance').toJson(),
      ];

      final rules = ComicFilter.instance.getApplicableTagExcludeRules('ehentai', FilterContext.search);
      expect(rules, isEmpty);
    });
  });

  group('Mock ComicSource Native Exclusion Search Integration Tests', () {
    testWidgets('Appended keyword passed to loadPage while raw query preserved in search bar and history', (tester) async {
      String? loadedQuery;
      int? loadedPage;

      final searchData = SearchPageData(
        null,
        (keyword, page, options) async {
          loadedQuery = keyword;
          loadedPage = page;
          return const Res([]);
        },
        null,
      );

      final mockSource = ComicSource(
        'E-Hentai Test',
        'ehentai',
        null,
        null,
        null,
        null,
        const [],
        searchData,
        null,
        null,
        null,
        null,
        null,
        null,
        'test.js',
        'https://e-hentai.org',
        '1.0',
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        false,
        false,
        null,
        null,
      );

      ComicSourceManager().add(mockSource);

      appdata.settings['comicFilterEnabled'] = true;
      appdata.settings['comicFilterNativeExclusion'] = true;
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'r1',
          type: FilterRuleType.tag,
          mode: FilterMode.exclude,
          pattern: 'futanari',
          namespace: 'female',
          contexts: ['search'],
        ).toJson(),
      ];

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SearchResultPage(
              text: 'naruto',
              sourceKey: 'ehentai',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify loadPage received appended keyword
      expect(loadedQuery, equals('naruto -female:"futanari\$"'));
      expect(loadedPage, equals(1));

      // Verify raw search term remains in search bar
      expect(find.text('naruto'), findsWidgets);
      expect(find.text('naruto -female:"futanari\$"'), findsNothing);
    });
  });

  group('Uninitialized App.dataPath Widget Tests', () {
    testWidgets('ContentFilterPage and AddEditRuleDialog mount with uninitialized App.dataPath', (tester) async {
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'test_rule',
          type: FilterRuleType.tag,
          mode: FilterMode.exclude,
          pattern: 'futanari',
          namespace: 'female',
          sourceKey: 'ehentai',
        ).toJson(),
      ];

      await tester.pumpWidget(
        const MaterialApp(
          home: ContentFilterPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Content Filter'), findsOneWidget);

      // Tap Add Rule button to open dialog
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();

      expect(find.text('Add Filter Rule'), findsOneWidget);
    });

    testWidgets('SearchResultPage mounts with uninitialized App.dataPath', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SearchResultPage(
              text: 'test_query',
              sourceKey: 'ehentai',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SearchResultPage), findsOneWidget);
    });
  });
}
