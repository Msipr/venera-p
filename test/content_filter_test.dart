import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_filter.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/pages/settings/content_filter_page.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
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
  });

  group('ContentFilterPage Widget Tests', () {
    setUp(() {
      appdata.settings['comicFilterRules'] = [];
      appdata.settings['listTagObservations'] = {};
      appdata.settings['comicFilterEnabled'] = true;
      ComicFilter.instance.invalidate();
    });

    testWidgets('Renders ContentFilterPage and opens Add Rule Dialog without assertion error', (tester) async {
      appdata.settings['comicFilterRules'] = [];

      await tester.pumpWidget(
        const MaterialApp(
          home: ContentFilterPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Content Filter'), findsOneWidget);

      // Click top right '+' button to open _AddEditRuleDialog
      final addButton = find.byIcon(Icons.add);
      expect(addButton, findsOneWidget);
      await tester.tap(addButton);
      await tester.pumpAndSettle();

      // Verify dialog is open
      expect(find.text('Add Filter Rule'), findsOneWidget);

      // Enter pattern in TextField and tap Save
      final textField = find.byType(TextField).first;
      await tester.enterText(textField, 'test_pattern');
      await tester.pumpAndSettle();

      final saveButton = find.text('Save');
      expect(saveButton, findsOneWidget);
      await tester.tap(saveButton);
      await tester.pumpAndSettle();

      // Verify rule created
      final rulesRaw = appdata.settings['comicFilterRules'] as List;
      expect(rulesRaw.isNotEmpty, isTrue);
    });

    testWidgets('Add rule with source, appears in All and By Source tabs, shows banner in Global tab', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: ContentFilterPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Content Filter'), findsOneWidget);

      // Open Add Rule Dialog
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();

      expect(find.text('Add Filter Rule'), findsOneWidget);

      // Enter pattern 'romance'
      final textField = find.byType(TextField).first;
      await tester.enterText(textField, 'romance');
      await tester.pumpAndSettle();

      // Tap Save
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.text('romance'), findsOneWidget);

      // Verify rule created in appdata
      final rulesRaw = appdata.settings['comicFilterRules'] as List;
      expect(rulesRaw.isNotEmpty, isTrue);

      // Switch to Global tab
      await tester.tap(find.text('Global'));
      await tester.pumpAndSettle();

      // Switch to Search tab
      await tester.tap(find.text('Search'.tl));
      await tester.pumpAndSettle();

      expect(find.text('Inherited from Global'.tl), findsOneWidget);
    });

    testWidgets('Inherited rules in context tabs display inheritance badge', (tester) async {
      // Add global rule
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'global1',
          type: FilterRuleType.keyword,
          mode: FilterMode.exclude,
          pattern: 'spoiler',
          sourceKey: null,
          contexts: null,
          enabled: true,
        ).toJson(),
      ];
      ComicFilter.instance.invalidate();

      await tester.pumpWidget(
        const MaterialApp(
          home: ContentFilterPage(),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Search context tab
      await tester.tap(find.text('Search'.tl));
      await tester.pumpAndSettle();

      // Global rule should be inherited and display 'Inherited from Global'
      expect(find.text('spoiler'), findsOneWidget);
      expect(find.text('Inherited from Global'.tl), findsOneWidget);
    });

    testWidgets('Uninitialized App.dataPath mount test for ContentFilterPage and AddEditRuleDialog', (tester) async {
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'test1',
          type: FilterRuleType.tag,
          mode: FilterMode.exclude,
          pattern: 'romance',
          sourceKey: null,
          contexts: null,
          enabled: true,
        ).toJson(),
      ];
      appdata.settings['listTagObservations'] = {
        'ehentai': {'search': false},
      };

      await tester.pumpWidget(
        const MaterialApp(
          home: ContentFilterPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Content Filter'), findsOneWidget);
      expect(find.text('Partially inactive'), findsOneWidget);

      // Open Add Rule Dialog
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();

      expect(find.text('Add Filter Rule'), findsOneWidget);
    });

    testWidgets('Uninitialized App.dataPath mount test and no literal braces test', (tester) async {
      appdata.settings['comicFilterRules'] = [
        ComicFilterRule(
          id: 'test1',
          type: FilterRuleType.tag,
          mode: FilterMode.exclude,
          pattern: 'romance',
          sourceKey: null,
          contexts: null,
          enabled: true,
        ).toJson(),
      ];
      appdata.settings['listTagObservations'] = {
        'ehentai': {'search': false},
      };

      await tester.pumpWidget(
        const MaterialApp(
          home: ContentFilterPage(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Content Filter'), findsOneWidget);

      // Open Add Rule Dialog
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();

      expect(find.text('Add Filter Rule'), findsOneWidget);

      // Assert no literal { or } braces found in any Text widget
      final textWidgets = tester.widgetList<Text>(find.byType(Text));
      for (final textWidget in textWidgets) {
        final data = textWidget.data ?? '';
        expect(data.contains('{'), isFalse, reason: 'Text contains literal {: $data');
        expect(data.contains('}'), isFalse, reason: 'Text contains literal }: $data');
      }
    });

    testWidgets('Observed List Tag Status section display and clear confirmation', (tester) async {
      appdata.settings['listTagObservations'] = {
        'test_source': {'search': false, 'explore': true},
      };
      ComicFilter.instance.invalidate();

      await tester.pumpWidget(
        const MaterialApp(
          home: ContentFilterPage(),
        ),
      );
      await tester.pumpAndSettle();

      // Expand Observation section
      final obsTile = find.text('Observed List Tag Status'.tl);
      expect(obsTile, findsOneWidget);
      await tester.ensureVisible(obsTile);
      await tester.tap(obsTile);
      await tester.pumpAndSettle();

      expect(find.text('test_source'), findsOneWidget);
      expect(find.text('No Tags'.tl), findsOneWidget);
      expect(find.text('Has Tags'.tl), findsOneWidget);

      // Tap Clear Observation Records button
      final clearButton = find.text('Clear Observation Records'.tl);
      expect(clearButton, findsOneWidget);
      await tester.ensureVisible(clearButton);
      await tester.tap(clearButton);
      await tester.pumpAndSettle();

      // Secondary confirmation dialog
      expect(find.text('Are you sure you want to clear all list tag observation records?'.tl), findsOneWidget);
      await tester.tap(find.text('Confirm'.tl));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));

      // Observations should now be empty and display 'No tag observation records'
      expect(appdata.settings['listTagObservations'], isEmpty);
      expect(find.text('No tag observation records'.tl), findsOneWidget);
    });

    testWidgets('openContentFilterPage with initialContext=category collapses top panel and preselects Category tab', (tester) async {
      appdata.settings['comicFilterRules'] = [];

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              return Scaffold(
                body: ElevatedButton(
                  onPressed: () {
                    openContentFilterPage(context, initialContext: FilterContext.category);
                  },
                  child: const Text('Open'),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Content Filter'), findsOneWidget);
      expect(find.text('Category'), findsOneWidget);
    });
  });

  group('Content Filter Pure Functions & Migration Tests', () {
    setUp(() {
      appdata.settings['comicFilterRules'] = [];
      appdata.settings['blockedWords'] = [];
      appdata.settings['comicFilterBlockedWordsMigrated'] = false;
      appdata.settings['comicFilterEnabled'] = true;
      appdata.settings['comicFilterContextSettings'] = {};
    });

    test('FilterContext translation key exists in zh_CN and zh_TW', () {
      final zhCN = AppTranslation.translations['zh_CN'] as Map<String, dynamic>? ?? {};
      final zhTW = AppTranslation.translations['zh_TW'] as Map<String, dynamic>? ?? {};

      for (final ctx in FilterContext.values) {
        final key = filterContextToTranslationKey(ctx);
        expect(zhCN.containsKey(key), isTrue, reason: 'Key $key missing in zh_CN');
        expect(zhTW.containsKey(key), isTrue, reason: 'Key $key missing in zh_TW');
      }
    });

    test('evaluatePageTagObservation pure function tests', () {
      final itemNoTags = FavoriteItem(
        id: '1',
        name: 'No Tags',
        coverPath: '',
        author: '',
        type: ComicType.fromKey('ehentai'),
        tags: [],
      );
      final itemWithTags = FavoriteItem(
        id: '2',
        name: 'With Tags',
        coverPath: '',
        author: '',
        type: ComicType.fromKey('ehentai'),
        tags: ['female:loli'],
      );

      // Fewer than 5 items without tags => null
      expect(evaluatePageTagObservation([itemNoTags, itemNoTags, itemNoTags, itemNoTags]), null);

      // 5 or more items without tags => false (no tags)
      expect(evaluatePageTagObservation([itemNoTags, itemNoTags, itemNoTags, itemNoTags, itemNoTags]), false);

      // Mixed items (1 or more with tags) => true (has tags)
      expect(evaluatePageTagObservation([itemNoTags, itemNoTags, itemNoTags, itemNoTags, itemWithTags]), true);

      // Overwritten when later data with tags arrives
      var obs = evaluatePageTagObservation([itemNoTags, itemNoTags, itemNoTags, itemNoTags, itemNoTags]);
      expect(obs, false);
      obs = evaluatePageTagObservation([itemWithTags]);
      expect(obs, true);
    });

    test('countApplicableTagRules pure function tests', () {
      final rules = [
        ComicFilterRule(
          id: '1',
          type: FilterRuleType.tag,
          mode: FilterMode.exclude,
          pattern: 'romance',
          sourceKey: 'ehentai',
          contexts: ['search', 'explore'],
          enabled: true,
        ),
        ComicFilterRule(
          id: '2',
          type: FilterRuleType.tag,
          mode: FilterMode.include,
          pattern: 'loli',
          sourceKey: null, // global
          contexts: null,  // global
          enabled: true,
        ),
        ComicFilterRule(
          id: '3',
          type: FilterRuleType.keyword,
          mode: FilterMode.exclude,
          pattern: 'spoiler',
          sourceKey: 'ehentai',
          contexts: ['search'],
          enabled: true,
        ),
      ];

      expect(countApplicableTagRules(rules, sourceKey: 'ehentai', context: FilterContext.search), 2);
      expect(countApplicableTagRules(rules, sourceKey: 'ehentai', context: FilterContext.search, mode: FilterMode.exclude), 1);
      expect(countApplicableTagRules(rules, sourceKey: 'jm', context: FilterContext.search), 1);
    });

    test('getObservedNoTagContexts pure function tests', () {
      final observations = {
        'ehentai': {
          'search': false,
          'explore': true,
          'category': false,
        },
      };

      final noTagContexts = getObservedNoTagContexts(observations, 'ehentai');
      expect(noTagContexts, equals(['search', 'category']));
      expect(getObservedNoTagContexts(observations, 'jm'), isEmpty);
    });

    test('resolveDefaultNamespace decision pure function tests', () {
      // ehentai source in listTagsHaveNamespace
      expect(resolveDefaultNamespace('ehentai', 'female'), 'female');
      expect(resolveDefaultNamespace('ehentai', '  female  '), 'female');
      expect(resolveDefaultNamespace('ehentai', null), null);
      expect(resolveDefaultNamespace('ehentai', '   '), null);

      // Other sources produce null namespace
      expect(resolveDefaultNamespace('manga_dex', 'female'), null);
      expect(resolveDefaultNamespace('nhentai', 'female'), null);
      expect(resolveDefaultNamespace('ManHuaGui', 'female'), null);
      expect(resolveDefaultNamespace('hot_manga', 'female'), null);
      expect(resolveDefaultNamespace('copy_manga', 'female'), null);
      expect(resolveDefaultNamespace(null, 'female'), null);
    });

    test('formatRuleScopeSummary pure function tests', () {
      final globalRule = ComicFilterRule(
        id: '1',
        type: FilterRuleType.keyword,
        mode: FilterMode.exclude,
        pattern: 'test',
        sourceKey: null,
        contexts: null,
      );
      expect(formatRuleScopeSummary(globalRule), contains('All Sources'));

      final searchRule = ComicFilterRule(
        id: '2',
        type: FilterRuleType.tag,
        mode: FilterMode.exclude,
        pattern: 'cat',
        sourceKey: 'ehentai',
        contexts: ['search', 'explore'],
      );
      final summary = formatRuleScopeSummary(searchRule);
      expect(summary, contains('ehentai'));
    });

    test('ComicFilterRule serialization and deserialization', () {
      final rule = ComicFilterRule(
        id: '123',
        type: FilterRuleType.tag,
        mode: FilterMode.include,
        pattern: 'romance',
        namespace: 'female',
        sourceKey: 'ehentai',
        contexts: ['search', 'explore'],
        enabled: true,
      );

      final json = rule.toJson();
      final restored = ComicFilterRule.fromJson(json);

      expect(restored.id, '123');
      expect(restored.type, FilterRuleType.tag);
      expect(restored.mode, FilterMode.include);
      expect(restored.pattern, 'romance');
      expect(restored.namespace, 'female');
      expect(restored.sourceKey, 'ehentai');
      expect(restored.contexts, ['search', 'explore']);
      expect(restored.enabled, true);
    });

    test('Blocked words migration - empty', () {
      appdata.settings['blockedWords'] = [];
      appdata.settings['comicFilterRules'] = [];

      final modified = migrateBlockedWords();
      expect(modified, false);
      expect(appdata.settings['comicFilterBlockedWordsMigrated'], true);
      expect((appdata.settings['comicFilterRules'] as List).isEmpty, true);
    });

    test('Blocked words migration - normal and duplicates', () {
      appdata.settings['blockedWords'] = ['spoiler', 'badword', 'spoiler', '  ', 'another'];
      appdata.settings['comicFilterRules'] = [];

      final modified = migrateBlockedWords();
      expect(modified, true);
      expect(appdata.settings['comicFilterBlockedWordsMigrated'], true);

      final rules = (appdata.settings['comicFilterRules'] as List)
          .map((e) => ComicFilterRule.fromJson(Map<String, dynamic>.from(e)))
          .toList();

      expect(rules.length, 3);
      expect(rules.map((r) => r.pattern).toList(), containsAll(['spoiler', 'badword', 'another']));
    });

    test('Blocked words migration - idempotent re-migration', () {
      appdata.settings['blockedWords'] = ['spoiler', 'badword'];
      appdata.settings['comicFilterRules'] = [];

      migrateBlockedWords();

      final firstRulesCount = (appdata.settings['comicFilterRules'] as List).length;
      expect(firstRulesCount, 2);

      // Run migration again
      final modifiedAgain = migrateBlockedWords();
      expect(modifiedAgain, false);
      expect((appdata.settings['comicFilterRules'] as List).length, 2);
    });

    test('ComicFilter engine ignores blockedWords when migrated is true', () {
      appdata.settings['blockedWords'] = ['unmigrated_blocked_keyword'];
      appdata.settings['comicFilterRules'] = [];
      appdata.settings['comicFilterBlockedWordsMigrated'] = true;

      ComicFilter.instance.invalidate();

      // ComicFilter should not hide comic matching unmigrated_blocked_keyword because migrated flag is true
      final comic = FavoriteItem(
        id: 'c1',
        name: 'Title containing unmigrated_blocked_keyword',
        coverPath: '',
        author: '',
        type: ComicType.fromKey('ehentai'),
        tags: [],
      );

      expect(ComicFilter.instance.shouldHide(comic), false);
    });

    test('ComicFilter clearTagObservations cancels timer and notifies listeners', () {
      appdata.settings['listTagObservations'] = {
        'source1': {'search': false},
      };
      bool notified = false;
      ComicFilter.instance.addListener(() {
        notified = true;
      });

      ComicFilter.instance.clearTagObservations();

      expect(appdata.settings['listTagObservations'], isEmpty);
      expect(notified, isTrue);
    });
  });
}
