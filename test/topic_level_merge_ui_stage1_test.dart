import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

final int _baseMs = DateTime(2026, 12, 20, 12).millisecondsSinceEpoch;
const int _dayMs = 86400000;

TopicWorkItem _work(
  String key, {
  String? title,
  int readSeconds = 300,
  bool favorite = false,
  int? lastReadAtMs,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: title ?? 'Work $key',
  cover: '',
  author: 'Author $key',
  inFavorite: favorite,
  inHistory: readSeconds > 0,
  readProgress: readSeconds > 0
      ? TopicReadProgress.finished
      : TopicReadProgress.unread,
  totalReadSeconds: readSeconds,
  lastReadAtMs: lastReadAtMs ?? (readSeconds > 0 ? _baseMs : null),
);

TopicAlbum _album(
  String id,
  String title, {
  TopicKind kind = TopicKind.tag,
  required List<TopicWorkItem> works,
  bool isPinned = false,
}) => TopicAlbum(
  id: id,
  title: title,
  kind: kind,
  works: works,
  favoriteCount: works.where((w) => w.inFavorite).length,
  inProgressCount: works.where(isTopicWorkInProgress).length,
  totalReadSeconds: works.fold<int>(0, (s, w) => s + w.totalReadSeconds),
  lastActivityMs: works.fold<int?>(
    null,
    (prev, w) => w.lastReadAtMs == null
        ? prev
        : (prev == null || w.lastReadAtMs! > prev ? w.lastReadAtMs : prev),
  ),
  isPinned: isPinned,
);

({
  TopicSnapshot snapshot,
  List<({String sourceKey, String parent, List<TopicAlbum> albums})> groups,
})
_buildCrossSourceFixture() {
  final shared = _work(
    'srcA@shared_1',
    title: 'Shared Comic',
    readSeconds: 600,
    favorite: true,
    lastReadAtMs: _baseMs - _dayMs,
  );
  final a1 = _album(
    'auto:tag:srcA:female:a1',
    'Alpha Tag',
    works: [shared, _work('srcA@a1_u', title: 'Alpha Unique', readSeconds: 400)],
  );
  final a2 = _album(
    'auto:tag:srcA:female:a2',
    'Beta Tag',
    works: [shared, _work('srcA@a2_u', title: 'Beta Unique', readSeconds: 500)],
  );
  final a3 = _album(
    'auto:tag:srcA:female:a3',
    'Gamma Tag',
    works: [_work('srcA@a3_u', title: 'Gamma Unique', readSeconds: 200)],
  );
  final b1 = _album(
    'auto:tag:srcB:male:b1',
    'Delta Tag',
    works: [_work('srcB@b1_u', title: 'Delta Unique', readSeconds: 300)],
  );
  final b2 = _album(
    'auto:tag:srcB:male:b2',
    'Epsilon Tag',
    works: [_work('srcB@b2_u', title: 'Epsilon Unique', readSeconds: 250)],
  );
  final TopicSnapshot snap = (
    works: [
      shared,
      _work('srcA@a1_u', title: 'Alpha Unique', readSeconds: 400),
      _work('srcA@a2_u', title: 'Beta Unique', readSeconds: 500),
      _work('srcA@a3_u', title: 'Gamma Unique', readSeconds: 200),
      _work('srcB@b1_u', title: 'Delta Unique', readSeconds: 300),
      _work('srcB@b2_u', title: 'Epsilon Unique', readSeconds: 250),
    ],
    autoAlbums: [a1, a2, a3, b1, b2],
    smartAlbums: const <TopicAlbum>[],
    customAlbums: const <TopicAlbum>[],
    knownKeys: const <String>{},
    aliasLookup: const <String, String>{},
    candidates: const <TopicCandidateComic>[],
  );
  final groups = [
    (sourceKey: 'srcA', parent: 'female', albums: [a1, a2, a3]),
    (sourceKey: 'srcB', parent: 'male', albums: [b1, b2]),
  ];
  return (snapshot: snap, groups: groups);
}

({
  TopicSnapshot snapshot,
  List<({String sourceKey, String parent, List<TopicAlbum> albums})> groups,
})
_buildTwoSourcesSingleEachFixture() {
  final a1 = _album(
    'auto:tag:srcA:female:only_a',
    'Only Alpha',
    works: [_work('srcA@oa_1', title: 'Alpha Work')],
  );
  final b1 = _album(
    'auto:tag:srcB:male:only_b',
    'Only Beta',
    works: [_work('srcB@ob_1', title: 'Beta Work')],
  );
  final TopicSnapshot snap = (
    works: [
      _work('srcA@oa_1', title: 'Alpha Work'),
      _work('srcB@ob_1', title: 'Beta Work'),
    ],
    autoAlbums: [a1, b1],
    smartAlbums: const <TopicAlbum>[],
    customAlbums: const <TopicAlbum>[],
    knownKeys: const <String>{},
    aliasLookup: const <String, String>{},
    candidates: const <TopicCandidateComic>[],
  );
  final groups = [
    (sourceKey: 'srcA', parent: 'female', albums: [a1]),
    (sourceKey: 'srcB', parent: 'male', albums: [b1]),
  ];
  return (snapshot: snap, groups: groups);
}

TopicRepository _makeRepo(
  Map<String, dynamic> settings, {
  TopicScopeConfig? initialScope,
}) {
  if (initialScope != null) {
    settings[topicScopeConfigPrefsKey] = initialScope.toJson();
  }
  return TopicRepository(settings: settings, onSave: () {});
}

Future<void> _pumpHub(
  WidgetTester tester, {
  required TopicRepository repo,
  required TopicSnapshot snapshot,
  required List<({String sourceKey, String parent, List<TopicAlbum> albums})>
  groups,
  double width = 390,
  double height = 960,
  double scaler = 1.0,
  String navKey = 'topic_nav_tag',
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      debugShowCheckedModeBanner: false,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scaler)),
        child: child!,
      ),
      home: TopicHubPage(
        key: UniqueKey(),
        repository: repo,
        initialSnapshot: snapshot,
        sourceParentGroupsOverride: groups,
        onOpenComic: (_) async {},
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(ValueKey(navKey)));
  await tester.tap(find.byKey(ValueKey(navKey)));
  await tester.pumpAndSettle();
}

Future<void> _openLevelMergeDialog(WidgetTester tester) async {
  final btn = find.byKey(const ValueKey('topic_hub_merge_manage_button'));
  if (btn.evaluate().isEmpty) {
    await tester.tap(
      find.byKey(const ValueKey('topic_hub_controls_expand_toggle')),
    );
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(btn);
  await tester.tap(btn);
  await tester.pumpAndSettle();
}

void _assertNoDuplicateValueKeys(WidgetTester tester) {
  final seen = <String>{};
  for (final element in find.bySubtype<Widget>().evaluate()) {
    final key = element.widget.key;
    if (key is ValueKey<String>) {
      expect(
        seen.add(key.value),
        isTrue,
        reason: 'Duplicate ValueKey found: ${key.value}',
      );
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    final raw =
        jsonDecode(File('assets/translation.json').readAsStringSync())
            as Map<String, dynamic>;
    final parsed = {
      for (final e in raw.entries)
        e.key: (e.value as Map<String, dynamic>).map(
          (k, v) => MapEntry(k, v.toString()),
        ),
    };
    AppTranslation.translations = {
      'zh_CN': parsed['zh_CN']!,
      'zh_TW': parsed['zh_TW']!,
      'en_US': parsed['en_US']!,
    };
  });

  tearDown(() {});

  testWidgets('auto-merge UI config persists and merges topics immediately in grid and directory views', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = <String, dynamic>{};
    final repo = _makeRepo(
      settings,
      initialScope: const TopicScopeConfig(
        hubCardStyle: TopicHubCardStyle.grid,
        hubGroupingMode: TopicHubGroupingMode.none,
        hubVisualPreset: TopicHubVisualPreset.classic,
      ),
    );
    final fx = _buildCrossSourceFixture();
    await _pumpHub(tester, repo: repo, snapshot: fx.snapshot, groups: fx.groups);

    expect(
      find.byKey(const ValueKey('topic_album_auto:tag:srcA:female:a1')),
      findsOneWidget,
    );
    await _openLevelMergeDialog(tester);

    await tester.tap(find.byKey(const ValueKey('topic_auto_merge_enabled')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_auto_merge_source_5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_auto_merge_target_50')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_auto_merge_members_2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_level_merge_apply')));
    await tester.pumpAndSettle();

    final saved = resolveTopicAutoMergeConfig(repo.loadScope(), 'nav:tag');
    expect(saved.enabled, isTrue);
    expect(saved.maxSourceWorkCount, 5);
    expect(saved.targetMaxWorks, 50);
    expect(saved.maxMembersPerMerge, 2);
    expect(saved.allowCrossSource, isFalse);

    // Merged auto albums exist and contain deduplicated work detail page.
    final autoCard = find.byWidgetPredicate((w) {
      final k = w.key;
      return k is ValueKey<String> &&
          k.value.startsWith('topic_album_merged:auto:');
    });
    expect(autoCard, findsNWidgets(2));
    await tester.tap(autoCard.first);
    await tester.pumpAndSettle();
    expect(find.text('Shared Comic'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    // Directory view renders the same merged topics cleanly.
    final dirRepo = _makeRepo(
      settings,
      initialScope: repo.loadScope().copyWith(
        hubVisualPreset: TopicHubVisualPreset.directory,
      ),
    );
    await _pumpHub(
      tester,
      repo: dirRepo,
      snapshot: fx.snapshot,
      groups: fx.groups,
      width: 600,
    );
    expect(
      find.byWidgetPredicate((w) {
        final k = w.key;
        return k is ValueKey<String> &&
            k.value.startsWith('topic_album_merged:auto:');
      }),
      findsNWidgets(2),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('allow cross-source toggle controls cross-source merging', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = <String, dynamic>{};
    final repo = _makeRepo(
      settings,
      initialScope: const TopicScopeConfig(
        hubGroupingMode: TopicHubGroupingMode.none,
        topicAutoMerge: TopicAutoMergeConfig(
          enabled: true,
          allowCrossSource: false,
        ),
      ),
    );
    final fx = _buildTwoSourcesSingleEachFixture();
    await _pumpHub(tester, repo: repo, snapshot: fx.snapshot, groups: fx.groups);

    expect(
      find.byWidgetPredicate((w) {
        final k = w.key;
        return k is ValueKey<String> &&
            k.value.startsWith('topic_album_merged:auto:');
      }),
      findsNothing,
    );

    await _openLevelMergeDialog(tester);
    await tester.ensureVisible(
      find.byKey(const ValueKey('topic_auto_merge_cross_source')),
    );
    await tester.tap(find.byKey(const ValueKey('topic_auto_merge_cross_source')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_level_merge_apply')));
    await tester.pumpAndSettle();

    expect(
      resolveTopicAutoMergeConfig(repo.loadScope(), 'nav:tag').allowCrossSource,
      isTrue,
    );
    expect(
      find.byWidgetPredicate((w) {
        final k = w.key;
        return k is ValueKey<String> &&
            k.value.startsWith('topic_album_merged:auto:');
      }),
      findsOneWidget,
    );
  });

  testWidgets('manual multi-select merge persists across rebuild and splits back cleanly', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = <String, dynamic>{};
    final repo = _makeRepo(
      settings,
      initialScope: const TopicScopeConfig(
        hubGroupingMode: TopicHubGroupingMode.none,
        hubCardStyle: TopicHubCardStyle.detailedList,
      ),
    );
    final fx = _buildCrossSourceFixture();
    await _pumpHub(tester, repo: repo, snapshot: fx.snapshot, groups: fx.groups);

    await _openLevelMergeDialog(tester);
    await tester.ensureVisible(
      find.byKey(const ValueKey('topic_manual_merge_create_button')),
    );
    await tester.tap(
      find.byKey(const ValueKey('topic_manual_merge_create_button')),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('topic_manual_merge_title_input')),
      'Weekend Bundle',
    );
    await tester.enterText(
      find.byKey(const ValueKey('topic_manual_merge_search_input')),
      'tag',
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('topic_manual_merge_pick_auto:tag:srcA:female:a1')),
    );
    await tester.tap(
      find.byKey(const ValueKey('topic_manual_merge_pick_auto:tag:srcA:female:a2')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_manual_merge_confirm')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_level_merge_apply')));
    await tester.pumpAndSettle();

    final savedGroups = repo.loadMergedTopicGroups();
    expect(savedGroups.length, 1);
    expect(savedGroups.single.customTitle, 'Weekend Bundle');
    expect(savedGroups.single.memberAlbumIds, [
      'auto:tag:srcA:female:a1',
      'auto:tag:srcA:female:a2',
    ]);

    final mergedKey = 'topic_album_merged:manual:${savedGroups.single.id}';
    expect(find.byKey(ValueKey(mergedKey)), findsOneWidget);
    expect(find.text('Weekend Bundle'), findsOneWidget);

    // Merged detail page includes deduplicated works from both members.
    await tester.tap(find.byKey(ValueKey(mergedKey)));
    await tester.pumpAndSettle();
    expect(find.text('Shared Comic'), findsOneWidget);
    expect(find.text('Alpha Unique'), findsOneWidget);
    expect(find.text('Beta Unique'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    // Simulate restart by rebuilding with a fresh TopicRepository over same settings.
    final restartedRepo = TopicRepository(settings: settings, onSave: () {});
    await _pumpHub(
      tester,
      repo: restartedRepo,
      snapshot: fx.snapshot,
      groups: fx.groups,
    );
    expect(find.text('Weekend Bundle'), findsOneWidget);

    // Manage button / action sheet splits back into both original tags.
    final manageKey = 'topic_merged_manage_merged:manual:${savedGroups.single.id}';
    expect(find.byKey(ValueKey(manageKey)), findsOneWidget);
    await tester.tap(find.byKey(ValueKey(manageKey)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_merged_sheet_split')));
    await tester.pumpAndSettle();

    expect(restartedRepo.loadMergedTopicGroups(), isEmpty);
    expect(
      find.byKey(const ValueKey('topic_album_auto:tag:srcA:female:a1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topic_album_auto:tag:srcA:female:a2')),
      findsOneWidget,
    );
  });

  testWidgets('auto-merged topic supports member jump and pinning as manual group', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final settings = <String, dynamic>{};
    final repo = _makeRepo(
      settings,
      initialScope: const TopicScopeConfig(
        hubGroupingMode: TopicHubGroupingMode.none,
        hubCardStyle: TopicHubCardStyle.detailedList,
        topicAutoMerge: TopicAutoMergeConfig(
          enabled: true,
          maxMembersPerMerge: 2,
        ),
      ),
    );
    final fx = _buildCrossSourceFixture();
    await _pumpHub(tester, repo: repo, snapshot: fx.snapshot, groups: fx.groups);

    final autoManage = find.byWidgetPredicate((w) {
      final k = w.key;
      return k is ValueKey<String> &&
          k.value.startsWith('topic_merged_manage_merged:auto:');
    });
    expect(autoManage, findsNWidgets(2));

    // Jump straight to a member subtopic.
    await tester.tap(autoManage.first);
    await tester.pumpAndSettle();
    final memberTile = find.byWidgetPredicate((w) {
      final k = w.key;
      return k is ValueKey<String> &&
          k.value.startsWith('topic_merged_sheet_member_');
    });
    expect(memberTile, findsNWidgets(2));
    await tester.tap(memberTile.first);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.arrow_back), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    // Pin auto-merged group as manual group.
    await tester.tap(autoManage.first);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_merged_sheet_pin_manual')),
    );
    await tester.pumpAndSettle();

    final pinned = repo.loadMergedTopicGroups();
    expect(pinned.length, 1);
    expect(pinned.single.memberAlbumIds.length, 2);

    // Disable auto-merge: pinned manual group stays intact.
    await _openLevelMergeDialog(tester);
    await tester.tap(find.byKey(const ValueKey('topic_auto_merge_enabled')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_level_merge_apply')));
    await tester.pumpAndSettle();

    expect(
      resolveTopicAutoMergeConfig(repo.loadScope(), 'nav:tag').enabled,
      isFalse,
    );
    expect(
      find.byKey(ValueKey('topic_album_merged:manual:${pinned.single.id}')),
      findsOneWidget,
    );
  });

  testWidgets('multi-width and large-font matrix has zero overflow, zero ErrorWidget, zero duplicate ValueKey', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fx = _buildCrossSourceFixture();
    for (final width in const [320.0, 360.0, 420.0, 768.0, 1024.0]) {
      for (final scaler in const [1.0, 1.3]) {
        final settings = <String, dynamic>{};
        final repo = _makeRepo(
          settings,
          initialScope: TopicScopeConfig(
            hubGroupingMode: TopicHubGroupingMode.none,
            hubVisualPreset: width >= 768
                ? TopicHubVisualPreset.directory
                : TopicHubVisualPreset.classic,
            hubCardStyle: TopicHubCardStyle.grid,
            topicAutoMerge: const TopicAutoMergeConfig(
              enabled: true,
              maxMembersPerMerge: 2,
            ),
          ),
        );
        await _pumpHub(
          tester,
          repo: repo,
          snapshot: fx.snapshot,
          groups: fx.groups,
          width: width,
          scaler: scaler,
        );
        expect(find.byType(ErrorWidget), findsNothing);
        _assertNoDuplicateValueKeys(tester);
        expect(tester.takeException(), isNull, reason: 'Hub $width x $scaler');

        if ((width == 320.0 || width == 768.0) && scaler == 1.3) {
          await _openLevelMergeDialog(tester);
          expect(find.byType(ErrorWidget), findsNothing);
          expect(
            tester.takeException(),
            isNull,
            reason: 'MergeDialog $width x $scaler',
          );
          await tester.ensureVisible(
            find.byKey(const ValueKey('topic_manual_merge_create_button')),
          );
          await tester.tap(
            find.byKey(const ValueKey('topic_manual_merge_create_button')),
          );
          await tester.pumpAndSettle();
          expect(find.byType(ErrorWidget), findsNothing);
          expect(
            tester.takeException(),
            isNull,
            reason: 'ManualPicker $width x $scaler',
          );
          await tester.tap(find.text('Cancel').last);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Cancel').last);
          await tester.pumpAndSettle();
        }
      }
    }
  });

  test('new translation keys exist exactly once per locale and zero BackdropFilter', () {
    final json =
        jsonDecode(File('assets/translation.json').readAsStringSync())
            as Map<String, dynamic>;
    const requiredKeys = [
      'Topic merging',
      'Topic-level auto merge',
      'Max works per merged topic',
      'Max works per source topic',
      'Max topics per merge',
      'Unlimited',
      'Allow cross-source merge',
      'Manual merged topics',
      'Select topics to merge',
      'Merge with other topics',
      'Split merged topic',
      'Pin as manual merge',
      'Custom merged title (optional)',
      'Edit merged topic',
    ];
    for (final locale in const ['zh_CN', 'zh_TW', 'en_US']) {
      final map = json[locale] as Map<String, dynamic>;
      for (final k in requiredKeys) {
        expect(map.containsKey(k), isTrue, reason: '$locale missing $k');
      }
    }
    final rawText = File('assets/translation.json').readAsStringSync();
    for (final k in requiredKeys) {
      final matches = RegExp('"${RegExp.escape(k)}"\\s*:').allMatches(rawText);
      expect(matches.length, 3, reason: 'Key "$k" count across 3 locales');
    }
    final hubSrc = File('lib/pages/topic_hub_page.dart').readAsStringSync();
    expect(hubSrc.contains('BackdropFilter'), isFalse);
  });

  testWidgets('12 merged members with long titles show full title in action sheet and zero overflow at 320dp x 1.3', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final albums = [
      for (var i = 1; i <= 12; i++)
        _album(
          'auto:tag:srcA:female:long_$i',
          'LongTopicName$i',
          works: [_work('srcA@long_$i', title: 'Work $i')],
        ),
    ];
    final TopicSnapshot snap = (
      works: [for (final a in albums) ...a.works],
      autoAlbums: albums,
      smartAlbums: const <TopicAlbum>[],
      customAlbums: const <TopicAlbum>[],
      knownKeys: const <String>{},
      aliasLookup: const <String, String>{},
      candidates: const <TopicCandidateComic>[],
    );
    final groups = [
      (sourceKey: 'srcA', parent: 'female', albums: albums),
    ];
    final fullExpectedTitle = albums.map((a) => a.title).join(' × ');
    final settings = <String, dynamic>{
      mergedTopicGroupsPrefsKey: [
        ManualMergedTopicGroup(
          id: 'mm_12',
          navScope: 'nav:tag',
          memberAlbumIds: [for (final a in albums) a.id],
        ).toJson(),
      ],
    };

    for (final preset in const [
      TopicHubVisualPreset.classic,
      TopicHubVisualPreset.directory,
    ]) {
      final repo = _makeRepo(
        settings,
        initialScope: TopicScopeConfig(
          hubGroupingMode: TopicHubGroupingMode.none,
          hubVisualPreset: preset,
          hubCardStyle: TopicHubCardStyle.grid,
        ),
      );
      await _pumpHub(
        tester,
        repo: repo,
        snapshot: snap,
        groups: groups,
        width: 320,
        scaler: 1.3,
      );
      expect(find.byType(ErrorWidget), findsNothing);
      expect(
        tester.takeException(),
        isNull,
        reason: '12-member merge overflow in ${preset.name}',
      );

      final manageBtn = find.byKey(
        const ValueKey('topic_merged_manage_merged:manual:mm_12'),
      );
      expect(manageBtn, findsOneWidget);
      await tester.tap(manageBtn);
      await tester.pumpAndSettle();
      final sheetTitleFinder = find.descendant(
        of: find.byKey(const ValueKey('topic_album_action_sheet')),
        matching: find.text(fullExpectedTitle),
      );
      expect(sheetTitleFinder, findsOneWidget);
      final sheetTitleWidget = tester.widget<Text>(sheetTitleFinder);
      expect(sheetTitleWidget.maxLines, isNull);
      expect(fullExpectedTitle, isNot(contains('(+')));
      expect(
        tester.takeException(),
        isNull,
        reason: 'Action sheet overflow for 12-member title in ${preset.name}',
      );
      Navigator.of(tester.element(find.byKey(const ValueKey('topic_album_action_sheet')))).pop();
      await tester.pumpAndSettle();
    }
  });
}
