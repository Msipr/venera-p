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
  bool reading = false,
  int? lastReadAtMs,
  String cover = '',
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: title ?? 'Work $key',
  cover: cover,
  author: 'Author $key',
  inFavorite: favorite,
  inHistory: readSeconds > 0 || reading,
  readProgress: reading
      ? TopicReadProgress.reading
      : readSeconds > 0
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

TopicSnapshot _buildTagSourceSnapshot() {
  final shared = _work(
    'srcA@shared_1',
    title: 'Shared Comic',
    readSeconds: 600,
    favorite: true,
    reading: true,
    lastReadAtMs: _baseMs - _dayMs,
  );
  final big1 = _album(
    'auto:tag:srcA:female:big1',
    'Big One',
    works: [
      for (var i = 0; i < 4; i++)
        _work('srcA@big1_$i', title: 'Big1 Comic $i', readSeconds: 500),
    ],
  );
  final big2 = _album(
    'auto:tag:srcA:female:big2',
    'Big Two',
    works: [
      for (var i = 0; i < 3; i++)
        _work('srcA@big2_$i', title: 'Big2 Comic $i', readSeconds: 400),
    ],
  );
  final small1 = _album(
    'auto:tag:srcA:female:small1',
    'Small Alpha',
    works: [
      shared,
      _work(
        'srcA@small1_only',
        title: 'Alpha Unique',
        readSeconds: 300,
        lastReadAtMs: _baseMs - 2 * _dayMs,
      ),
    ],
  );
  final small2 = _album(
    'auto:tag:srcA:female:small2',
    'Small Beta',
    works: [
      shared,
      _work(
        'srcA@small2_only',
        title: 'Beta Unique',
        readSeconds: 900,
        favorite: true,
        lastReadAtMs: _baseMs,
      ),
    ],
  );
  final small3 = _album(
    'auto:tag:srcA:female:small3',
    'Small Gamma',
    works: [
      _work(
        'srcA@small3_only',
        title: 'Gamma Unique',
        readSeconds: 0,
      ),
    ],
  );
  final tagAlbums = [big1, big2, small1, small2, small3];
  return (
    works: [for (final a in tagAlbums) ...a.works],
    autoAlbums: tagAlbums,
    smartAlbums: const <TopicAlbum>[],
    customAlbums: const <TopicAlbum>[],
    knownKeys: const <String>{},
    aliasLookup: const <String, String>{},
    candidates: const <TopicCandidateComic>[],
  );
}

List<({String sourceKey, String parent, List<TopicAlbum> albums})>
_sourceGroups(TopicSnapshot snapshot) => [
  (
    sourceKey: 'srcA',
    parent: 'female',
    albums: snapshot.autoAlbums.where((a) => a.kind == TopicKind.tag).toList(),
  ),
];

TopicRepository _makeRepo([TopicScopeConfig scope = const TopicScopeConfig()]) {
  return TopicRepository(
    settings: <String, dynamic>{topicScopeConfigPrefsKey: scope.toJson()},
    onSave: () {},
  );
}

Future<void> _pumpHub(
  WidgetTester tester, {
  required TopicRepository repo,
  TopicSnapshot? snapshot,
  double width = 390,
  double height = 1000,
  double scaler = 1.0,
  String navKey = 'topic_nav_tag',
  Future<void> Function(String)? onOpenComic,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  final snap = snapshot ?? _buildTagSourceSnapshot();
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
        sourceParentGroupsOverride: _sourceGroups(snap),
        onOpenComic: onOpenComic ?? (_) async {},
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

  group('Phase 14-4 buildMergedTopicAlbum & sourceCategory merge', () {
    test('deduplicates works by workKey and recomputes stats accurately', () {
      final wShared = _work(
        'srcA@shared',
        title: 'Shared',
        readSeconds: 600,
        favorite: true,
        reading: true,
        lastReadAtMs: _baseMs - _dayMs,
      );
      final w1 = _work(
        'srcA@only1',
        title: 'Only1',
        readSeconds: 300,
        favorite: false,
        reading: false,
        lastReadAtMs: _baseMs - 2 * _dayMs,
      );
      final w2 = _work(
        'srcA@only2',
        title: 'Only2',
        readSeconds: 900,
        favorite: true,
        reading: true,
        lastReadAtMs: _baseMs,
      );
      final m1 = _album('tag:1', 'Tag 1', works: [wShared, w1], isPinned: true);
      final m2 = _album('tag:2', 'Tag 2', works: [wShared, w2]);

      final merged = buildMergedTopicAlbum([m1, m2]);
      expect(merged.id, 'merged:tag:1+tag:2');
      expect(merged.title, 'Tag 1 × Tag 2');
      expect(merged.kind, TopicKind.tag);
      expect(merged.isPinned, isFalse);
      expect(merged.works.map((w) => w.workKey).toList(), [
        'srcA@shared',
        'srcA@only1',
        'srcA@only2',
      ]);
      expect(merged.workCount, 3);
      expect(merged.favoriteCount, 2);
      expect(
        merged.inProgressCount,
        merged.works.where(isTopicWorkInProgress).length,
      );
      expect(merged.totalReadSeconds, 1800);
      expect(merged.lastActivityMs, _baseMs);
    });

    test('joins all member titles without (+N) truncation when more than 3 subtopics are combined', () {
      final members = [
        for (var i = 1; i <= 5; i++)
          _album('t$i', 'T$i', works: [_work('srcA@w$i')]),
      ];
      final merged = buildMergedTopicAlbum(
        members,
        titleOf: (a) => 'L:${a.title}',
      );
      expect(merged.title, 'L:T1 × L:T2 × L:T3 × L:T4 × L:T5');
      expect(merged.title, isNot(contains('(+3)')));
    });

    test('sourceCategory merges >= 2 cold tags at bottom while keeping regular above', () {
      final regular1 = _album('reg1', 'Reg1', works: [
        for (var i = 0; i < 4; i++) _work('srcA@r1_$i'),
      ]);
      final regular2 = _album('reg2', 'Reg2', works: [
        for (var i = 0; i < 3; i++) _work('srcA@r2_$i'),
      ]);
      final cold1 = _album('cold1', 'Cold1', works: [_work('srcA@c1')]);
      final cold2 = _album('cold2', 'Cold2', works: [_work('srcA@c2')]);
      final cold3 = _album('cold3', 'Cold3', works: [_work('srcA@c3')]);
      final pinnedSmall = _album(
        'pin_small',
        'PinSmall',
        works: [_work('srcA@ps')],
        isPinned: true,
      );
      final customSmall = _album(
        'custom_small',
        'CustomSmall',
        kind: TopicKind.custom,
        works: [_work('srcA@cs')],
      );

      final plan = TopicHubGroupingPlan(
        mode: TopicHubGroupingMode.sourceAndCategory,
        strategy: TopicHubGroupingStrategy.sourceAndCategory,
        activated: true,
        totalInputAlbums: 7,
        zeroReadRatio: 0,
        sections: [
          TopicHubGroupSection(
            id: 'src:srcA:female',
            kind: TopicHubGroupSectionKind.sourceCategory,
            albums: [
              regular1,
              cold1,
              pinnedSmall,
              cold2,
              regular2,
              customSmall,
              cold3,
            ],
          ),
        ],
      );
      final rows = buildTopicHubFlatRows(
        plan,
        columnsForKind: (_) => 1,
        mergeSmallTopics: true,
      );
      final contentRows = rows
          .where((r) => r is! TopicHubSectionHeaderRow)
          .toList();
      expect(contentRows.last, isA<TopicHubMergedAlbumRow>());
      final mergedRow = contentRows.last as TopicHubMergedAlbumRow;
      expect(mergedRow.albums.map((a) => a.id).toSet(), {
        'cold1',
        'cold2',
        'cold3',
      });
      final regularBatchAlbums = [
        for (final r in contentRows.whereType<TopicHubAlbumBatchRow>())
          ...r.albums,
      ];
      expect(regularBatchAlbums.map((a) => a.id).toList(), [
        'reg1',
        'pin_small',
        'reg2',
        'custom_small',
      ]);

      // Only 1 cold tag -> no merge row emitted.
      final singleColdPlan = TopicHubGroupingPlan(
        mode: TopicHubGroupingMode.sourceAndCategory,
        strategy: TopicHubGroupingStrategy.sourceAndCategory,
        activated: true,
        totalInputAlbums: 2,
        zeroReadRatio: 0,
        sections: [
          TopicHubGroupSection(
            id: 'src:srcA:female',
            kind: TopicHubGroupSectionKind.sourceCategory,
            albums: [regular1, cold1],
          ),
        ],
      );
      final singleRows = buildTopicHubFlatRows(
        singleColdPlan,
        columnsForKind: (_) => 1,
        mergeSmallTopics: true,
      );
      expect(singleRows.whereType<TopicHubMergedAlbumRow>(), isEmpty);
    });
  });

  group('Phase 14-4 mega-topic UI & interactions', () {
    const sourceScope = TopicScopeConfig(
      hubGroupingMode: TopicHubGroupingMode.sourceAndCategory,
      mergeSmallTopicsInGrouping: true,
    );

    testWidgets('tap card opens merged dedup detail page; member chip opens subtopic', (
      tester,
    ) async {
      await _pumpHub(tester, repo: _makeRepo(sourceScope), width: 390);
      final openMerged = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('topic_merged_open_') &&
            !(w.key as ValueKey<String>).value.startsWith(
              'topic_merged_open_subtopic_',
            ),
      );
      expect(openMerged, findsOneWidget);
      await tester.ensureVisible(openMerged.first);
      await tester.pumpAndSettle();

      // Summary shows deduplicated work count (4 unique works across 3 subtopics).
      expect(find.textContaining('4 works'), findsWidgets);
      expect(find.textContaining('3 Topics'), findsWidgets);

      // Tap merged header/card -> opens deduplicated _TopicAlbumPage.
      await tester.tap(openMerged.first);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('topic_album_compact_summary_bar')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // Back to Hub and tap a member chip -> opens individual subtopic.
      await tester.pageBack();
      await tester.pumpAndSettle();
      final memberChip = find.byKey(
        const ValueKey('topic_merged_member_auto:tag:srcA:female:small2'),
      );
      await tester.ensureVisible(memberChip);
      await tester.pumpAndSettle();
      await tester.tap(memberChip);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('topic_album_compact_summary_bar')),
        findsOneWidget,
      );
      expect(find.textContaining('Small Beta'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('inline expand shows 3:4 covers, opens comic directly, switches subtabs, collapses', (
      tester,
    ) async {
      final openedKeys = <String>[];
      await _pumpHub(
        tester,
        repo: _makeRepo(sourceScope),
        width: 390,
        onOpenComic: (key) async {
          openedKeys.add(key);
        },
      );

      final expandBtn = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('topic_merged_expand_'),
      );
      expect(expandBtn, findsOneWidget);
      await tester.ensureVisible(expandBtn.first);
      await tester.pumpAndSettle();

      // Expand inline drawer.
      await tester.tap(expandBtn.first);
      await tester.pumpAndSettle();
      final expandedArea = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith(
              'topic_merged_expanded_',
            ),
      );
      expect(expandedArea, findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);

      // First subtopic works are visible with strict 3:4 cover AspectRatio.
      final firstWorkFinder = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith('topic_merged_work_'),
      );
      expect(firstWorkFinder, findsWidgets);
      final aspect = tester.widget<AspectRatio>(
        find
            .descendant(
              of: firstWorkFinder.first,
              matching: find.byType(AspectRatio),
            )
            .first,
      );
      expect(aspect.aspectRatio, closeTo(3 / 4, 0.001));

      // Tap a cover -> directly triggers onOpenComic with workKey.
      final tappedKey =
          ((tester.widget(firstWorkFinder.first).key) as ValueKey<String>).value
              .substring('topic_merged_work_'.length);
      await tester.ensureVisible(firstWorkFinder.first);
      await tester.pumpAndSettle();
      await tester.tap(firstWorkFinder.first);
      await tester.pumpAndSettle();
      expect(openedKeys, [tappedKey]);

      // Switch to subtopic small3 and confirm its unique work is rendered.
      final subtab3 = find.byKey(
        const ValueKey('topic_merged_subtab_auto:tag:srcA:female:small3'),
      );
      await tester.ensureVisible(subtab3);
      await tester.pumpAndSettle();
      await tester.tap(subtab3);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('topic_merged_work_srcA@small3_only')),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey(
            'topic_merged_open_subtopic_auto:tag:srcA:female:small3',
          ),
        ),
        findsOneWidget,
      );

      // Tap expand again -> collapses inline preview.
      await tester.ensureVisible(expandBtn.first);
      await tester.pumpAndSettle();
      await tester.tap(expandBtn.first);
      await tester.pumpAndSettle();
      expect(expandedArea, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('320/360/420/768/1024dp x 1.0/1.3x matrix with expanded mega-topic has zero overflow', (
      tester,
    ) async {
      for (final width in [320.0, 360.0, 420.0, 768.0, 1024.0]) {
        for (final scaler in [1.0, 1.3]) {
          await _pumpHub(
            tester,
            repo: _makeRepo(sourceScope),
            width: width,
            height: 1000,
            scaler: scaler,
          );
          final expandBtn = find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key as ValueKey<String>).value.startsWith(
                  'topic_merged_expand_',
                ),
          );
          await tester.ensureVisible(expandBtn.first);
          await tester.pumpAndSettle();
          await tester.tap(expandBtn.first);
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'width=$width scaler=$scaler',
          );
          expect(find.byType(ErrorWidget), findsNothing);
          expect(find.byType(BackdropFilter), findsNothing);
        }
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  });

  group('Phase 14-4 translation keys', () {
    test('new keys exist exactly once per locale', () {
      const addedKeys = ['Open subtopic', 'Expand subtopics'];
      final raw = File('assets/translation.json').readAsStringSync();
      for (final key in addedKeys) {
        final count = RegExp(
          '"${RegExp.escape(key)}"\\s*:',
        ).allMatches(raw).length;
        expect(count, 3, reason: 'Expected 3 occurrences for "$key", got $count');
        for (final locale in const ['zh_CN', 'zh_TW', 'en_US']) {
          expect(
            rawTranslations[locale]!.containsKey(key),
            isTrue,
            reason: 'Missing "$key" in $locale',
          );
        }
      }
    });
  });
}
