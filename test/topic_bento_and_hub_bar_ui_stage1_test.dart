import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(
  String key, {
  String sourceKey = 'srcA',
  int readSeconds = 600,
  bool favorite = false,
  String? cover,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: cover ?? '',
  author: 'Author $key',
  inFavorite: favorite,
  inHistory: readSeconds > 0,
  totalReadSeconds: readSeconds,
  lastReadAtMs: readSeconds > 0 ? DateTime(2026, 12, 20).millisecondsSinceEpoch : null,
);

TopicAlbum _album(
  String id,
  String title,
  TopicKind kind, {
  int workCount = 4,
  int readSeconds = 1200,
  String sourceKey = 'srcA',
  bool isPinned = false,
}) => TopicAlbum(
  id: id,
  title: title,
  kind: kind,
  works: [
    for (var i = 0; i < workCount; i++)
      _work(
        '$sourceKey@${id}_$i',
        sourceKey: sourceKey,
        readSeconds: readSeconds ~/ workCount,
        favorite: i.isEven,
      ),
  ],
  favoriteCount: (workCount + 1) ~/ 2,
  totalReadSeconds: readSeconds,
  isPinned: isPinned,
  lastActivityMs: DateTime(2026, 12, 20).millisecondsSinceEpoch,
);

TopicSnapshot _makeSnapshot() {
  final tags = [
    for (var i = 0; i < 24; i++)
      _album(
        i < 14 ? 'auto:tag:srcA:female:tag$i' : 'auto:tag:srcB:genre:tag$i',
        'Tag $i',
        TopicKind.tag,
        workCount: i % 3 == 0 ? 5 : 2,
        readSeconds: 3600 - i * 120,
        sourceKey: i < 14 ? 'srcA' : 'srcB',
      ),
  ];
  final authors = [
    for (var i = 0; i < 24; i++)
      _album(
        'auto:author:auth$i',
        'Author $i',
        TopicKind.author,
        workCount: i < 3 ? 5 : (i < 16 ? 3 : 1),
        readSeconds: i < 16 ? 2400 - i * 80 : 0,
        sourceKey: i.isEven ? 'srcA' : 'srcB',
        isPinned: i == 0,
      ),
  ];
  final custom = [
    for (var i = 0; i < 4; i++)
      _album('custom:c$i', 'Custom $i', TopicKind.custom, workCount: 3),
  ];
  return (
    works: [for (final a in [...tags, ...authors, ...custom]) ...a.works],
    autoAlbums: [...tags, ...authors],
    smartAlbums: const <TopicAlbum>[],
    customAlbums: custom,
    knownKeys: const <String>{},
    aliasLookup: const <String, String>{},
    candidates: const <TopicCandidateComic>[],
  );
}

List<({String sourceKey, String parent, List<TopicAlbum> albums})>
_makeSourceGroups(TopicSnapshot snapshot) {
  final tagAlbums = snapshot.autoAlbums.where((a) => a.kind == TopicKind.tag);
  return [
    (
      sourceKey: 'srcA',
      parent: 'female',
      albums: tagAlbums.where((a) => a.id.startsWith('auto:tag:srcA:')).toList(),
    ),
    (
      sourceKey: 'srcB',
      parent: 'genre',
      albums: tagAlbums.where((a) => a.id.startsWith('auto:tag:srcB:')).toList(),
    ),
  ];
}

TopicRepository _makeRepo([TopicScopeConfig scope = const TopicScopeConfig()]) {
  final settings = <String, dynamic>{
    topicScopeConfigPrefsKey: scope.toJson(),
  };
  return TopicRepository(settings: settings, onSave: () {});
}

Future<void> _pumpHub(
  WidgetTester tester, {
  required TopicRepository repo,
  TopicSnapshot? snapshot,
  double width = 380,
  double height = 1000,
  double scaler = 1.0,
  String navKey = 'topic_nav_author',
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  final snap = snapshot ?? _makeSnapshot();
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
        initialSnapshot: snap,
        sourceParentGroupsOverride: _makeSourceGroups(snap),
        onOpenComic: (_) {},
      ),
    ),
  );
  await tester.pumpAndSettle();
  final nav = find.byKey(ValueKey(navKey));
  if (nav.evaluate().isNotEmpty) {
    await tester.ensureVisible(nav);
    await tester.pumpAndSettle();
    await tester.tap(nav);
    await tester.pumpAndSettle();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, Map<String, String>> rawTranslations;

  setUpAll(() {
    final raw =
        jsonDecode(File('assets/translation.json').readAsStringSync())
            as Map<String, dynamic>;
    rawTranslations = {
      for (final e in raw.entries)
        e.key: (e.value as Map<String, dynamic>).map(
          (k, v) => MapEntry(k, v.toString()),
        ),
    };
    AppTranslation.translations = {
      'zh_CN': rawTranslations['zh_CN']!,
      'zh_TW': rawTranslations['zh_TW']!,
      'en_US': rawTranslations['en_US']!,
    };
  });

  testWidgets('380dp tag tab collapses 4 rows into single control bar with working sheets', (
    tester,
  ) async {
    final repo = _makeRepo();
    await _pumpHub(tester, repo: repo, width: 380, navKey: 'topic_nav_tag');

    // Single compact bar is visible; legacy stacked chips are NOT directly rendered.
    expect(
      find.byKey(const ValueKey('topic_hub_compact_control_bar')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('topic_source_all')), findsNothing);
    expect(find.byKey(const ValueKey('topic_parent_all')), findsNothing);
    expect(find.byKey(const ValueKey('topic_group_mode_smart')), findsNothing);
    expect(
      find.byKey(const ValueKey('topic_group_anchor_tier:standard')),
      findsNothing,
    );

    // Filter sheet opens source/parent controls and filters live.
    final filterBtn = find.byKey(const ValueKey('topic_hub_filter_sheet_button'));
    await tester.ensureVisible(filterBtn);
    await tester.pumpAndSettle();
    await tester.tap(filterBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_source_srcA')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('topic_source_srcA')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_parent_srcA_female')));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byKey(const ValueKey('topic_source_srcA')))).pop();
    await tester.pumpAndSettle();

    // Group mode sheet switches mode and persists.
    await tester.tap(find.byKey(const ValueKey('topic_hub_group_mode_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_group_mode_sourceAndCategory')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('topic_group_mode_sourceAndCategory')));
    await tester.pumpAndSettle();
    expect(
      repo.loadScope().hubGroupingModeByNav['nav:tag'],
      TopicHubGroupingMode.sourceAndCategory,
    );

    // Reset filter and open anchor jump sheet on author tab with multiple sections.
    await _pumpHub(tester, repo: _makeRepo(), width: 380, navKey: 'topic_nav_author');
    final anchorBtn = find.byKey(const ValueKey('topic_hub_anchor_sheet_button'));
    expect(anchorBtn, findsOneWidget);
    await tester.tap(anchorBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_group_anchor_tier:standard')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('topic_group_anchor_tier:standard')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Bento 1+2 narrow & 1+4 wide aligned geometry, tap opens album, narrow/large-text fallback', (
    tester,
  ) async {
    final bentoScope = const TopicScopeConfig(
      hubVisualPreset: TopicHubVisualPreset.bento,
      groupFeaturedAsSeparateTier: false,
      hubGroupingMode: TopicHubGroupingMode.smart,
    );

    // Narrow 380dp -> 1+2 Bento row
    await _pumpHub(tester, repo: _makeRepo(bentoScope), width: 380, height: 1200);
    final narrowBento = find.byWidgetPredicate(
      (w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('topic_bento_row_'),
    );
    expect(narrowBento, findsWidgets);
    final rowRect = tester.getRect(narrowBento.first);
    final slotFinder = find.descendant(
      of: narrowBento.first,
      matching: find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('topic_album_'),
      ),
    );
    expect(slotFinder, findsNWidgets(3));
    final r0 = tester.getRect(slotFinder.at(0));
    final r1 = tester.getRect(slotFinder.at(1));
    final r2 = tester.getRect(slotFinder.at(2));
    expect(r0.width, greaterThan(r1.width));
    expect((r0.top - r1.top).abs(), lessThan(2));
    expect((r0.bottom - r2.bottom).abs(), lessThan(2));
    expect((r1.right - r2.right).abs(), lessThan(2));
    expect((r0.bottom - rowRect.bottom).abs(), lessThan(2));
    expect(find.byType(BackdropFilter), findsNothing);

    // Tapping a Bento slot opens topic detail page.
    await tester.tap(slotFinder.at(0));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_album_compact_summary_bar')), findsOneWidget);

    // Wide 1024dp -> 1+4 Bento row (2x2 secondary grid)
    await _pumpHub(tester, repo: _makeRepo(bentoScope), width: 1024, height: 1200);
    final wideBento = find.byWidgetPredicate(
      (w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('topic_bento_row_'),
    );
    expect(wideBento, findsWidgets);
    final wSlots = find.descendant(
      of: wideBento.first,
      matching: find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('topic_album_'),
      ),
    );
    expect(wSlots, findsNWidgets(5));
    final wp = tester.getRect(wSlots.at(0));
    final ws0 = tester.getRect(wSlots.at(1));
    final ws3 = tester.getRect(wSlots.at(4));
    expect((wp.top - ws0.top).abs(), lessThan(2));
    expect((wp.bottom - ws3.bottom).abs(), lessThan(2));
    expect(tester.takeException(), isNull);

    // Fallback: 320dp disables Bento with zero overflow.
    await _pumpHub(tester, repo: _makeRepo(bentoScope), width: 320, height: 1000);
    expect(
      find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('topic_bento_row_'),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);

    // Fallback: textScale 1.4 disables Bento with zero overflow.
    await _pumpHub(tester, repo: _makeRepo(bentoScope), width: 720, height: 1000, scaler: 1.4);
    expect(
      find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('topic_bento_row_'),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('sectionStyleById overrides Bento; clear button restores Bento immediately', (
    tester,
  ) async {
    final repo = _makeRepo(
      const TopicScopeConfig(
        hubVisualPreset: TopicHubVisualPreset.bento,
        groupFeaturedAsSeparateTier: false,
        sectionStyleById: {'group:standard': TopicHubCardStyle.detailedList},
      ),
    );
    await _pumpHub(tester, repo: repo, width: 760, height: 1000);

    // Overridden section does NOT emit Bento row.
    expect(
      find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('topic_bento_row_tier:standard_'),
      ),
      findsNothing,
    );

    // Open layout dialog and clear section overrides.
    await tester.tap(find.byKey(const ValueKey('topic_layout_menu')));
    await tester.pumpAndSettle();
    final clearBtn = find.byKey(const ValueKey('topic_layout_clear_section_overrides'));
    expect(clearBtn, findsOneWidget);
    await tester.tap(clearBtn);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    expect(repo.loadScope().sectionStyleById, isEmpty);
    expect(
      find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('topic_bento_row_tier:standard_'),
      ),
      findsWidgets,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  testWidgets('4 presets persist per nav and responsive matrix has zero overflow/backdrop', (
    tester,
  ) async {
    final repo = _makeRepo();
    await _pumpHub(tester, repo: repo, width: 380, navKey: 'topic_nav_author');

    for (final preset in TopicHubVisualPreset.values) {
      await tester.tap(find.byKey(const ValueKey('topic_hub_preset_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('topic_preset_opt_${preset.name}')));
      await tester.pumpAndSettle();
      if (preset != TopicHubVisualPreset.classic) {
        expect(repo.loadScope().hubVisualPresetByNav['nav:author'], preset);
      }
    }

    // Matrix check in Bento mode (stress test).
    final bentoRepo = _makeRepo(
      const TopicScopeConfig(
        hubVisualPreset: TopicHubVisualPreset.bento,
        groupFeaturedAsSeparateTier: false,
      ),
    );
    for (final width in [320.0, 360.0, 380.0, 420.0, 720.0, 1024.0]) {
      for (final scaler in [1.0, 1.3]) {
        await _pumpHub(
          tester,
          repo: bentoRepo,
          width: width,
          height: 900,
          scaler: scaler,
          navKey: 'topic_nav_tag',
        );
        expect(tester.takeException(), isNull, reason: 'width=$width scaler=$scaler');
        expect(find.byType(ErrorWidget), findsNothing);
        expect(find.byType(BackdropFilter), findsNothing);
      }
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  test('6 new translation keys exist exactly once per locale', () {
    const newKeys = [
      'Visual preset',
      'Bento collage',
      'Bookshelf',
      'Directory',
      'Clear section overrides',
      'Jump to section',
    ];
    final raw = File('assets/translation.json').readAsStringSync();
    for (final key in newKeys) {
      final count = RegExp('"${RegExp.escape(key)}"\\s*:').allMatches(raw).length;
      expect(count, 3, reason: 'Expected 3 occurrences for "$key", got $count');
      for (final locale in const ['zh_CN', 'zh_TW', 'en_US']) {
        expect(rawTranslations[locale]!.containsKey(key), isTrue, reason: 'Missing "$key" in $locale');
      }
    }
  });
}
