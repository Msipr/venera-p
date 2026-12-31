import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_ai_organizer.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';

TopicWorkItem _work(
  int i, {
  double? rating,
  int comments = 0,
  TopicReadProgress progress = TopicReadProgress.unread,
}) => TopicWorkItem(
  workKey: 'src@$i',
  memberKeys: ['src@$i'],
  title: 'Work $i',
  author: 'Author $i',
  inFavorite: true,
  totalReadSeconds: 600,
  maxSourceTier: 3,
  canonicalTags: {'campus', 'music'},
  userRating: rating,
  commentCount: comments,
  readProgress: progress,
  lastReadAtMs: 1700000000000,
);

TopicSnapshot _snapshot() => (
  works: [_work(1), _work(2)],
  autoAlbums: const [],
  smartAlbums: const <TopicAlbum>[],
  customAlbums: const [],
  knownKeys: {'src@1', 'src@2'},
  aliasLookup: const {},
  candidates: const [],
);

const _mixedAiJson =
    '{"topics":['
    '{"title":"Legacy","indices":[1]},'
    '{"title":"Campus Rule","mode":"rule",'
    '"includeTags":["campus","music"],"tagMatchAll":true,'
    '"includeProgress":["reading","bogus"],"timeWindow":"recent-7d",'
    '"minRating":9,"hasComments":true,'
    '"viewOverride":{"style":"timeline","showHeaderBanner":true,'
    '"headerStyle":"wideHero","statsStyle":"kpiGrid"}},'
    '{"title":"Empty Rule","mode":"rule","includeTags":[]}'
    '],"scopePatch":{"discoverMode":"gallery",'
    '"smartViewMode":"dashboard","hubCardStyle":"overlayPoster",'
    '"hubGroupingMode":"none",'
    '"hubGroupingModeByNav":{"nav:author":"sourceAndCategory","nav:tag":"bogus"},'
    '"sectionStyleById":{"discover:hot":"magazineSlanted","x":"bogus"},'
    '"albumHeaderStyle":"coverTrack","albumStatsStyle":"timelineChart",'
    '"albumShowHeaderBanner":true,"albumShowStatsPanel":true,'
    '"albumStatsPanelPlacement":"bottom",'
    '"albumDenoiseShallowProgress":false,"showTranslatedTags":false,'
    '"excludedAlbumIds":["evil"],"includeFavorites":false,'
    '"networkFavoriteSnapshotEnabled":false,"pinnedTopicIds":["evil"]}}';

void main() {
  test('envelope scope/ai roundtrip, legacy and illegal fallback', () {
    const scope = TopicScopeConfig(
      discoverMode: TopicDiscoverMode.gallery,
      smartViewMode: TopicSmartViewMode.dashboard,
      sectionStyleById: {'discover:hot': TopicHubCardStyle.magazineSlanted},
      hubGroupingMode: TopicHubGroupingMode.none,
      hubGroupingModeByNav: {'nav:author': TopicHubGroupingMode.smart},
      albumHeaderStyle: TopicAlbumHeaderStyle.wideHero,
      albumStatsStyle: TopicAlbumStatsStyle.kpiGrid,
      albumShowHeaderBanner: true,
      albumShowStatsPanel: true,
      albumStatsPanelPlacement: TopicStatsPanelPlacement.bottom,
      albumDenoiseShallowProgress: false,
      showTranslatedTags: false,
      albumViewById: {
        'custom:x': TopicAlbumViewOverride(
          style: TopicHubCardStyle.timeline,
          updatedAtMs: 7,
        ),
      },
    );
    final json = exportTopicsEnvelopeJson(
      topics: const [
        CustomTopicDefinition(id: 'custom:x', title: 'X', memberKeys: ['s@1']),
      ],
      exportedAtMs: 123,
      scope: scope,
      aiConfig: const TopicAiPortableConfig(
        customSystemPrompt: 'prompt',
        memoryText: 'memory',
        maxItems: 42,
      ),
    );
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    expect(decoded['version'], 1);
    expect(json, isNot(contains('providerId')));
    expect(json, isNot(contains('apiKey')));
    final imported = importTopicsEnvelopeJson(json);
    expect(imported.errorMessage, isNull);
    expect(imported.hasScope, isTrue);
    expect(imported.hasAiConfig, isTrue);
    expect(imported.scope!.discoverMode, TopicDiscoverMode.gallery);
    expect(imported.scope!.smartViewMode, TopicSmartViewMode.dashboard);
    expect(
      imported.scope!.sectionStyleById['discover:hot'],
      TopicHubCardStyle.magazineSlanted,
    );
    expect(
      imported.scope!.hubGroupingModeByNav['nav:author'],
      TopicHubGroupingMode.smart,
    );
    expect(imported.scope!.albumHeaderStyle, TopicAlbumHeaderStyle.wideHero);
    expect(imported.scope!.albumStatsStyle, TopicAlbumStatsStyle.kpiGrid);
    expect(imported.scope!.albumDenoiseShallowProgress, isFalse);
    expect(imported.scope!.showTranslatedTags, isFalse);
    expect(
      imported.scope!.albumViewById['custom:x']!.style,
      TopicHubCardStyle.timeline,
    );
    expect(imported.aiConfig!.customSystemPrompt, 'prompt');
    expect(imported.aiConfig!.memoryText, 'memory');
    expect(imported.aiConfig!.maxItems, 42);

    final legacy = importTopicsEnvelopeJson(
      '{"version":1,"topics":[],"aliases":[]}',
    );
    expect(legacy.errorMessage, isNull);
    expect(legacy.scope, isNull);
    expect(legacy.aiConfig, isNull);
    expect(legacy.hasScope, isFalse);
    expect(legacy.hasAiConfig, isFalse);

    final illegal = importTopicsEnvelopeJson(
      '{"version":1,"topics":[],"aliases":[],'
      '"scope":{"discoverMode":"bogus","smartViewMode":"bogus",'
      '"sectionStyleById":{"a":"overlayPoster","b":"bogus"}},'
      '"ai":{"maxItems":9999,"providerId":"evil"}}',
    );
    expect(illegal.scope!.discoverMode, TopicDiscoverMode.portal);
    expect(illegal.scope!.smartViewMode, TopicSmartViewMode.workbench);
    expect(
      illegal.scope!.sectionStyleById['a'],
      TopicHubCardStyle.detailedList,
    );
    expect(illegal.scope!.sectionStyleById.containsKey('b'), isFalse);
    expect(illegal.aiConfig!.maxItems, 200);

    // No scope/ai arguments: byte-shape stays legacy (no new keys).
    final plain =
        jsonDecode(exportTopicsEnvelopeJson(topics: const [], exportedAtMs: 1))
            as Map<String, dynamic>;
    expect(plain.containsKey('scope'), isFalse);
    expect(plain.containsKey('ai'), isFalse);
  });

  test('prompt carries scope snapshot, signals and rule contract', () {
    final prompt = buildAiOrganizerPrompt(
      works: [
        _work(1, rating: 4.5, comments: 3, progress: TopicReadProgress.reading),
        _work(2),
      ],
      currentScope: const TopicScopeConfig(
        discoverMode: TopicDiscoverMode.magazine,
      ),
      nowMs: 1700000000000 + 2 * 86400000,
    );
    expect(prompt.systemPrompt, contains('Current UI/style snapshot'));
    expect(prompt.systemPrompt, contains('"discoverMode":"magazine"'));
    expect(prompt.systemPrompt, contains('"mode": "rule"'));
    expect(prompt.systemPrompt, contains('tagMatchAll'));
    expect(prompt.systemPrompt, contains('viewOverride'));
    expect(prompt.systemPrompt, contains('scopePatch'));
    expect(prompt.userPrompt, contains('"source":"src"'));
    expect(prompt.userPrompt, contains('"progress":"reading"'));
    expect(prompt.userPrompt, contains('"rating":4.5'));
    expect(prompt.userPrompt, contains('"comments":3'));
    expect(prompt.userPrompt, contains('"lastReadDaysAgo":2'));
  });

  test('mixed AI response: rule, viewOverride, whitelist patch', () {
    final works = [_work(1), _work(2)];
    final indexMap = {1: works[0], 2: works[1]};
    final result = parseAiOrganizerPlan(_mixedAiJson, indexMap);
    expect(result.errorMessage, isNull);
    expect(result.groups.length, 2);
    expect(result.groups.first.isRule, isFalse);
    expect(result.groups.first.memberKeys, ['src@1']);
    final rule = result.groups[1];
    expect(rule.isRule, isTrue);
    expect(rule.includeTags, ['campus', 'music']);
    expect(rule.tagMatchAll, isTrue);
    expect(rule.includeProgress, [TopicReadProgress.reading]);
    expect(rule.timeWindow, 'recent-7d');
    expect(rule.minRating, 5.0);
    expect(rule.hasComments, isTrue);
    expect(rule.viewOverride!.style, TopicHubCardStyle.timeline);
    expect(rule.viewOverride!.headerStyle, TopicAlbumHeaderStyle.wideHero);
    final def = rule.toCustomTopic(id: 'custom:rule');
    expect(def.mode, CustomTopicMode.rule);
    expect(def.memberKeys, isEmpty);
    expect(def.includeTags, ['campus', 'music']);

    final patch = result.scopePatch!;
    expect(patch.discoverMode, TopicDiscoverMode.gallery);
    expect(patch.hubCardStyle, TopicHubCardStyle.detailedList);
    expect(patch.hubGroupingModeByNav, {
      'nav:author': TopicHubGroupingMode.sourceAndCategory,
    });
    expect(patch.sectionStyleById, {
      'discover:hot': TopicHubCardStyle.magazineSlanted,
    });
    expect(patch.describeChanges(), isNotEmpty);
    expect(patch.toJson().containsKey('excludedAlbumIds'), isFalse);
    expect(patch.toJson().containsKey('includeFavorites'), isFalse);

    const base = TopicScopeConfig(
      excludedAlbumIds: ['keep'],
      pinnedTopicIds: ['pin'],
      includeFavorites: true,
      networkFavoriteSnapshotEnabled: true,
    );
    final applied = patch.applyTo(base);
    expect(applied.discoverMode, TopicDiscoverMode.gallery);
    expect(applied.smartViewMode, TopicSmartViewMode.dashboard);
    expect(applied.hubGroupingMode, TopicHubGroupingMode.none);
    expect(applied.albumShowHeaderBanner, isTrue);
    expect(applied.showTranslatedTags, isFalse);
    expect(applied.excludedAlbumIds, ['keep']);
    expect(applied.pinnedTopicIds, ['pin']);
    expect(applied.includeFavorites, isTrue);
    expect(applied.networkFavoriteSnapshotEnabled, isTrue);

    final exported = jsonDecode(result.toExportJson()) as Map<String, dynamic>;
    expect(exported['version'], 1);
    final topics = exported['topics'] as List;
    final ruleJson = topics[1] as Map<String, dynamic>;
    expect(ruleJson['mode'], 'rule');
    expect(ruleJson['includeTags'], ['campus', 'music']);
    expect(ruleJson['viewOverride'], isA<Map>());
    expect(exported['scopePatch'], isA<Map>());
  });

  testWidgets('import scope/ai opt-in preserves local provider', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = <String, dynamic>{};
    final repo = TopicRepository(settings: settings, onSave: () {});
    repo.saveScope(
      const TopicScopeConfig(discoverMode: TopicDiscoverMode.list),
    );
    repo.saveAiConfig(
      const TopicAiConfig(
        providerId: 'local-provider',
        temperature: 0.5,
        maxTokens: 1024,
        maxItems: 80,
        customSystemPrompt: 'old prompt',
        memoryText: 'old memory',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(repository: repo, initialSnapshot: _snapshot()),
      ),
    );
    await tester.pump();
    final envelope = exportTopicsEnvelopeJson(
      topics: const [
        CustomTopicDefinition(
          id: 'custom:imported',
          title: 'Imported',
          memberKeys: ['src@1'],
        ),
      ],
      scope: const TopicScopeConfig(discoverMode: TopicDiscoverMode.gallery),
      aiConfig: const TopicAiPortableConfig(
        customSystemPrompt: 'new prompt',
        memoryText: 'new memory',
        maxItems: 42,
      ),
    );

    Future<void> importOnce() async {
      await tester.tap(find.byKey(const ValueKey('topic_import_export_menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import from text'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('topic_import_text_field')),
        envelope,
      );
      await tester.tap(find.byKey(const ValueKey('topic_import_text_button')));
      await tester.pumpAndSettle();
    }

    await importOnce();
    expect(
      tester
          .widget<CheckboxListTile>(
            find.byKey(const ValueKey('topic_import_apply_scope')),
          )
          .value,
      isFalse,
    );
    expect(
      tester
          .widget<CheckboxListTile>(
            find.byKey(const ValueKey('topic_import_apply_ai')),
          )
          .value,
      isFalse,
    );
    await tester.tap(find.byKey(const ValueKey('topic_import_confirm')));
    await tester.pumpAndSettle();
    expect(repo.loadScope().discoverMode, TopicDiscoverMode.list);
    expect(repo.loadAiConfig().customSystemPrompt, 'old prompt');
    expect(
      repo.loadCustomTopics().any((t) => t.id == 'custom:imported'),
      isTrue,
    );

    await importOnce();
    await tester.tap(find.byKey(const ValueKey('topic_import_apply_scope')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_import_apply_ai')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_import_confirm')));
    await tester.pumpAndSettle();
    expect(repo.loadScope().discoverMode, TopicDiscoverMode.gallery);
    final ai = repo.loadAiConfig();
    expect(ai.customSystemPrompt, 'new prompt');
    expect(ai.memoryText, 'new memory');
    expect(ai.maxItems, 42);
    expect(ai.providerId, 'local-provider');
    expect(ai.temperature, 0.5);
    expect(ai.maxTokens, 1024);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AI dialog rule/patch default off, opt-in applies', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Future<TopicRepository> run({required bool applyPatch}) async {
      final repo = TopicRepository(
        settings: <String, dynamic>{},
        onSave: () {},
      );
      await tester.pumpWidget(
        MaterialApp(
          home: TopicHubPage(
            key: ValueKey('hub_$applyPatch'),
            repository: repo,
            initialSnapshot: _snapshot(),
            aiCompleter: (s, u) async => _mixedAiJson,
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('topic_ai_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic_ai_run')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('topic_ai_group_1')), findsOneWidget);
      expect(find.textContaining('Rule topic'), findsWidgets);
      final patchTile = find.byKey(
        const ValueKey('topic_ai_apply_scope_patch'),
      );
      expect(patchTile, findsOneWidget);
      expect(tester.widget<CheckboxListTile>(patchTile).value, isFalse);
      if (applyPatch) {
        await tester.ensureVisible(patchTile);
        await tester.pumpAndSettle();
        await tester.tap(patchTile);
        await tester.pump();
      }
      await tester.tap(find.byKey(const ValueKey('topic_ai_save_topics')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      return repo;
    }

    final off = await run(applyPatch: false);
    final offTopics = off.loadCustomTopics();
    expect(offTopics.length, 2);
    final offRule = offTopics.firstWhere((t) => t.title == 'Campus Rule');
    expect(offRule.mode, CustomTopicMode.rule);
    expect(offRule.tagMatchAll, isTrue);
    expect(off.loadScope().discoverMode, TopicDiscoverMode.portal);
    expect(
      off.loadScope().albumViewById[offRule.id]!.style,
      TopicHubCardStyle.timeline,
    );

    final on = await run(applyPatch: true);
    expect(on.loadScope().discoverMode, TopicDiscoverMode.gallery);
    expect(on.loadScope().smartViewMode, TopicSmartViewMode.dashboard);
    expect(on.loadScope().showTranslatedTags, isFalse);
    final onRule = on.loadCustomTopics().firstWhere(
      (t) => t.title == 'Campus Rule',
    );
    expect(on.loadScope().albumViewById.containsKey(onRule.id), isTrue);
  });

  test('translation keys three sections exactly', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Import global topic settings & styles',
      'Import AI prompt & memory',
      'Apply suggested UI & style changes',
    ];
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[section] as Map<String, dynamic>;
      for (final k in keys) {
        expect(map.containsKey(k), isTrue, reason: '$section $k');
      }
    }
    for (final k in keys) {
      expect('"$k":'.allMatches(raw).length, 3, reason: k);
    }
  });
}
