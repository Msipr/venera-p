import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/follow_update_scheduler.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

const int _dayMs = 86400000;

List<FollowChapterEntry> _chapters(int count) => [
  for (var i = 1; i <= count; i++) FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
];

int _nowMs() => DateTime.now().millisecondsSinceEpoch;

void _seedDiff(
  FollowUpdateStore store, {
  required String sourceKey,
  required String comicId,
  required String title,
  required int oldChapters,
  required int newChapters,
  required int eventAtMs,
  bool seen = false,
}) {
  store.recordObservation(
    sourceKey: sourceKey,
    comicId: comicId,
    title: title,
    chapters: _chapters(oldChapters),
    nowMs: eventAtMs - _dayMs,
  );
  store.recordObservation(
    sourceKey: sourceKey,
    comicId: comicId,
    title: title,
    chapters: _chapters(newChapters),
    markEventSeenImmediately: seen,
    nowMs: eventAtMs,
  );
}

TopicAlbum _tagAlbum(String id, String title, List<TopicWorkItem> works) =>
    TopicAlbum(
      id: id,
      title: title,
      kind: TopicKind.tag,
      works: works,
      favoriteCount: works.where((w) => w.inFavorite).length,
      inProgressCount: 0,
      totalReadSeconds: works.fold(0, (s, w) => s + w.totalReadSeconds),
    );

void _assertNoDuplicatesOrErrors(WidgetTester tester) {
  expect(tester.takeException(), isNull);
  expect(find.byType(ErrorWidget), findsNothing);
  expect(find.byType(BackdropFilter), findsNothing);
  final seen = <Key>{};
  for (final el
      in find.byWidgetPredicate((w) => w.key is ValueKey<String>).evaluate()) {
    final k = el.widget.key!;
    expect(seen.add(k), isTrue, reason: 'Duplicate key: $k');
  }
}

void main() {
  late Map<String, Map<String, String>> rawTranslations;

  setUpAll(() {
    final decoded =
        jsonDecode(File('assets/translation.json').readAsStringSync())
            as Map<String, dynamic>;
    rawTranslations = {
      for (final locale in const ['zh_CN', 'zh_TW', 'en_US'])
        locale: {
          for (final e in (decoded[locale] as Map).entries)
            '${e.key}': '${e.value}',
        },
    };
    AppTranslation.translations = rawTranslations;
  });

  group('translation.json new keys', () {
    test('new phase 15-3b keys exist once in all 3 locales', () {
      const keys = [
        'Recent updates & diffs',
        'By updates & diffs',
        'Unseen updates',
        'Recent updates & discoveries',
        'Passive discovery',
        'Diff observed',
        'Behind',
      ];
      final text = File('assets/translation.json').readAsStringSync();
      for (final key in keys) {
        final pattern = RegExp('"${RegExp.escape(key)}"\\s*:');
        expect(
          pattern.allMatches(text).length,
          3,
          reason: 'Expected "$key" exactly once per locale',
        );
        for (final locale in const ['zh_CN', 'zh_TW', 'en_US']) {
          expect(rawTranslations[locale]![key], isNotNull);
          expect(rawTranslations[locale]![key]!.trim(), isNotEmpty);
        }
      }
    });
  });

  group('Hub observed updates sort & grouping UI', () {
    testWidgets(
      'inline byObservedUpdates groups into unseen/7d/30d/none and sorts accurately',
      (tester) async {
        final dir = Directory.systemTemp.createTempSync('p15_3b_hub_');
        final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
        addTearDown(() {
          store.dispose();
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });

        final now = _nowMs();
        _seedDiff(
          store,
          sourceKey: 'eh',
          comicId: 'unseen',
          title: 'Unseen Work',
          oldChapters: 5,
          newChapters: 8,
          eventAtMs: now - 10 * _dayMs,
          seen: false,
        );
        _seedDiff(
          store,
          sourceKey: 'eh',
          comicId: 'd7',
          title: 'Week Work',
          oldChapters: 4,
          newChapters: 6,
          eventAtMs: now - 2 * _dayMs,
          seen: true,
        );
        _seedDiff(
          store,
          sourceKey: 'eh',
          comicId: 'd30',
          title: 'Month Work',
          oldChapters: 3,
          newChapters: 4,
          eventAtMs: now - 15 * _dayMs,
          seen: true,
        );

        final wUnseen = const TopicWorkItem(
          workKey: 'eh@unseen',
          memberKeys: ['eh@unseen'],
          title: 'Unseen Work',
          canonicalTags: {'t_unseen'},
        );
        final w7d = const TopicWorkItem(
          workKey: 'eh@d7',
          memberKeys: ['eh@d7'],
          title: 'Week Work',
          canonicalTags: {'t_7d'},
        );
        final w30d = const TopicWorkItem(
          workKey: 'eh@d30',
          memberKeys: ['eh@d30'],
          title: 'Month Work',
          canonicalTags: {'t_30d'},
        );
        final wNone = const TopicWorkItem(
          workKey: 'eh@none',
          memberKeys: ['eh@none'],
          title: 'None Work',
          canonicalTags: {'t_none'},
        );

        final autoAlbums = [
          _tagAlbum('auto:tag:t_none', 'None Topic', [wNone]),
          _tagAlbum('auto:tag:t_30d', 'Month Topic', [w30d]),
          _tagAlbum('auto:tag:t_7d', 'Week Topic', [w7d]),
          _tagAlbum('auto:tag:t_unseen', 'Unseen Topic', [wUnseen]),
        ];
        final snap = (
          works: [wUnseen, w7d, w30d, wNone],
          autoAlbums: autoAlbums,
          smartAlbums: const <TopicAlbum>[],
          customAlbums: const <TopicAlbum>[],
          knownKeys: {'eh@unseen', 'eh@d7', 'eh@d30', 'eh@none'},
          aliasLookup: const <String, String>{},
          candidates: const <TopicCandidateComic>[],
        );
        final repo = TopicRepository(
          settings: {
            topicScopeConfigPrefsKey: const TopicScopeConfig(
              hubCardStyle: TopicHubCardStyle.grid,
              hubGroupingModeByNav: {
                'nav:tag': TopicHubGroupingMode.byObservedUpdates,
              },
              hubAlbumSortByNav: {
                'nav:tag': TopicHubAlbumSort.recentObservedUpdates,
              },
              followConfig: TopicFollowConfig(followedWorkKeys: ['eh@unseen']),
            ).toJson(),
          },
        );

        tester.view.physicalSize = const Size(480, 2000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: TopicHubPage(
              repository: repo,
              initialSnapshot: snap,
              followUpdateStore: store,
              readEpisodesLoader: () => {
                'eh@behind': {'c1', 'c2', 'c3', 'c4', 'c5'},
              },
              onOpenComic: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Tags tab (index 2).
        final tagNav = find.byKey(const ValueKey('topic_nav_tag'));
        await tester.ensureVisible(tagNav);
        await tester.pumpAndSettle();
        await tester.tap(tagNav);
        await tester.pumpAndSettle();

        expect(find.text('Unseen updates'), findsWidgets);
        expect(find.text('Last 7 days'), findsWidgets);
        expect(find.text('Last 30 days'), findsWidgets);
        expect(find.text('No updates'), findsWidgets);

        final yUnseen = tester
            .getTopLeft(find.byKey(const ValueKey('topic_album_auto:tag:t_unseen')))
            .dy;
        final y7d = tester
            .getTopLeft(find.byKey(const ValueKey('topic_album_auto:tag:t_7d')))
            .dy;
        final y30d = tester
            .getTopLeft(find.byKey(const ValueKey('topic_album_auto:tag:t_30d')))
            .dy;
        final yNone = tester
            .getTopLeft(find.byKey(const ValueKey('topic_album_auto:tag:t_none')))
            .dy;
        expect(yUnseen, lessThan(y7d));
        expect(y7d, lessThan(y30d));
        expect(y30d, lessThan(yNone));

        // Expand hub controls bar and verify inline chip exists.
        await tester.tap(
          find.byKey(const ValueKey('topic_hub_controls_expand_toggle')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(
            const ValueKey('topic_hub_inline_group_byObservedUpdates'),
          ),
          findsOneWidget,
        );
        _assertNoDuplicatesOrErrors(tester);
      },
    );
  });

  group('Topic detail reminders, follow-focused view & grouping', () {
    testWidgets(
      'normal detail shows reminders only for diff/catch-up works (card + compactList) and groups by observedUpdates',
      (tester) async {
        final dir = Directory.systemTemp.createTempSync('p15_3b_detail_');
        final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
        addTearDown(() {
          store.dispose();
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });

        final now = _nowMs();
        // Followed unseen (+3)
        _seedDiff(
          store,
          sourceKey: 'eh',
          comicId: 'unseen',
          title: 'Unseen Title',
          oldChapters: 5,
          newChapters: 8,
          eventAtMs: now - 1 * _dayMs,
          seen: false,
        );
        // Followed catch-up (snapshot has 12 ch, user read ep 5 -> behind 7)
        store.recordObservation(
          sourceKey: 'eh',
          comicId: 'behind',
          title: 'Behind Title',
          chapters: _chapters(12),
          nowMs: now - 4 * _dayMs,
        );
        // Unfollowed passive diff (+2)
        _seedDiff(
          store,
          sourceKey: 'eh',
          comicId: 'passive',
          title: 'Passive Title',
          oldChapters: 4,
          newChapters: 6,
          eventAtMs: now - 2 * _dayMs,
          seen: true,
        );

        final works = [
          TopicWorkItem(
            workKey: 'eh@unseen',
            memberKeys: const ['eh@unseen'],
            title: 'Unseen Title',
            chapterCount: 8,
            historyEp: 5,
            lastReadAtMs: now - 3 * _dayMs,
          ),
          TopicWorkItem(
            workKey: 'eh@behind',
            memberKeys: const ['eh@behind'],
            title: 'Behind Title',
            chapterCount: 12,
            historyEp: 5,
            lastReadAtMs: now - 6 * _dayMs,
          ),
          TopicWorkItem(
            workKey: 'eh@passive',
            memberKeys: const ['eh@passive'],
            title: 'Passive Title',
            chapterCount: 6,
            hasProgress: true,
            readProgress: TopicReadProgress.finished,
            lastReadAtMs: now - 10 * _dayMs,
          ),
          const TopicWorkItem(
            workKey: 'eh@plain',
            memberKeys: ['eh@plain'],
            title: 'Plain Title',
          ),
        ];

        final album = TopicAlbum(
          id: 'custom:mix',
          title: 'Mix Topic',
          kind: TopicKind.custom,
          works: works,
          favoriteCount: 0,
        );
        final snap = (
          works: works,
          autoAlbums: const <TopicAlbum>[],
          smartAlbums: const <TopicAlbum>[],
          customAlbums: [album],
          knownKeys: {for (final w in works) w.workKey},
          aliasLookup: const <String, String>{},
          candidates: const <TopicCandidateComic>[],
        );

        final repo = TopicRepository(
          settings: {
            topicScopeConfigPrefsKey: const TopicScopeConfig(
              albumViewById: {
                'custom:mix': TopicAlbumViewOverride(
                  style: TopicHubCardStyle.grid,
                  groupBy: TopicAlbumGroupBy.observedUpdates,
                  sort: TopicAlbumSort.recentObservedUpdates,
                ),
              },
              followConfig: TopicFollowConfig(
                followedWorkKeys: ['eh@unseen', 'eh@behind'],
              ),
            ).toJson(),
            customTopicsPrefsKey: [
              const CustomTopicDefinition(
                id: 'custom:mix',
                title: 'Mix Topic',
                mode: CustomTopicMode.curated,
                memberKeys: ['eh@unseen', 'eh@behind', 'eh@passive', 'eh@plain'],
              ).toJson(),
            ],
          },
        );

        tester.view.physicalSize = const Size(768, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: TopicHubPage(
              repository: repo,
              initialSnapshot: snap,
              initialAlbumId: 'custom:mix',
              followUpdateStore: store,
              readEpisodesLoader: () => {
                'eh@behind': {'c1', 'c2', 'c3', 'c4', 'c5'},
              },
              onOpenComic: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch from default continueReading perspective to All so finished passive work is visible.
        final allPersp = find.byKey(
          const ValueKey('topic_album_perspective_all'),
        );
        if (allPersp.evaluate().isNotEmpty) {
          await tester.ensureVisible(allPersp);
          await tester.pumpAndSettle();
          await tester.tap(allPersp);
          await tester.pumpAndSettle();
        }

        expect(
          find.byKey(const ValueKey('topic_work_obs_badge_eh@unseen')),
          findsOneWidget,
        );
        expect(find.text('Has updates +3'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('topic_work_obs_badge_eh@behind')),
          findsOneWidget,
        );
        expect(find.text('Behind 7'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('topic_work_obs_badge_eh@passive')),
          findsOneWidget,
        );
        expect(find.text('Diff observed +2'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('topic_work_obs_badge_eh@plain')),
          findsNothing,
        );

        // Follow-focused view surfaces Last read & Last checked metadata.
        expect(find.textContaining('Last read'), findsWidgets);
        expect(find.textContaining('Last checked'), findsWidgets);

        // Grouping headers for observedUpdates are rendered.
        expect(find.textContaining('Unseen updates'), findsWidgets);
        expect(find.textContaining('Last 7 days'), findsWidgets);
        expect(find.textContaining('No updates'), findsWidgets);
        _assertNoDuplicatesOrErrors(tester);

        // Verify compactList directory row mode as well.
        final dirRepo = TopicRepository(
          settings: {
            topicScopeConfigPrefsKey: const TopicScopeConfig(
              albumViewById: {
                'custom:mix': TopicAlbumViewOverride(
                  style: TopicHubCardStyle.compactList,
                  groupBy: TopicAlbumGroupBy.observedUpdates,
                  sort: TopicAlbumSort.recentObservedUpdates,
                ),
              },
              followConfig: TopicFollowConfig(
                followedWorkKeys: ['eh@unseen', 'eh@behind'],
              ),
            ).toJson(),
            customTopicsPrefsKey: [
              const CustomTopicDefinition(
                id: 'custom:mix',
                title: 'Mix Topic',
                mode: CustomTopicMode.curated,
                memberKeys: ['eh@unseen', 'eh@behind', 'eh@passive', 'eh@plain'],
              ).toJson(),
            ],
          },
        );
        await tester.pumpWidget(
          MaterialApp(
            home: TopicHubPage(
              key: const ValueKey('compact_detail_app'),
              repository: dirRepo,
              initialSnapshot: snap,
              initialAlbumId: 'custom:mix',
              followUpdateStore: store,
              readEpisodesLoader: () => {
                'eh@behind': {'c1', 'c2', 'c3', 'c4', 'c5'},
              },
              onOpenComic: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final allPerspCompact = find.byKey(
          const ValueKey('topic_album_perspective_all'),
        );
        if (allPerspCompact.evaluate().isNotEmpty) {
          await tester.ensureVisible(allPerspCompact);
          await tester.pumpAndSettle();
          await tester.tap(allPerspCompact);
          await tester.pumpAndSettle();
        }

        expect(
          find.byKey(const ValueKey('topic_work_obs_badge_eh@unseen')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('topic_work_obs_badge_eh@passive')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('topic_work_obs_badge_eh@plain')),
          findsNothing,
        );
        _assertNoDuplicatesOrErrors(tester);
      },
    );
  });

  group('Discover & Smart passive discovery section + matrix', () {
    testWidgets(
      'hidden on empty DB, shown on Discover & Smart with passive diff, long-press converts to followed',
      (tester) async {
        final dir = Directory.systemTemp.createTempSync('p15_3b_discover_');
        final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
        addTearDown(() {
          store.dispose();
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });

        final now = _nowMs();
        final passiveWork = TopicWorkItem(
          workKey: 'eh@p1',
          memberKeys: const ['eh@p1'],
          title: 'Finished Unfavorited Updated',
          inFavorite: false,
          hasProgress: true,
          readProgress: TopicReadProgress.finished,
          lastReadAtMs: now - 14 * _dayMs,
        );
        final smartAlbum = TopicAlbum(
          id: 'auto:smart:recent-7d',
          title: 'Last 7 days',
          kind: TopicKind.smart,
          works: [passiveWork],
          favoriteCount: 0,
        );
        final snap = (
          works: [passiveWork],
          autoAlbums: [
            _tagAlbum('auto:tag:demo', 'Demo', [passiveWork]),
          ],
          smartAlbums: [smartAlbum],
          customAlbums: const <TopicAlbum>[],
          knownKeys: {'eh@p1'},
          aliasLookup: const <String, String>{},
          candidates: const <TopicCandidateComic>[],
        );
        final repo = TopicRepository(
          settings: {
            topicScopeConfigPrefsKey: const TopicScopeConfig(
              discoverMode: TopicDiscoverMode.list,
              smartViewMode: TopicSmartViewMode.list,
            ).toJson(),
          },
        );

        tester.view.physicalSize = const Size(420, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: TopicHubPage(
              repository: repo,
              initialSnapshot: snap,
              followUpdateStore: store,
              followUpdateScheduler: FollowUpdateScheduler(
                store: store,
                maxRetries: 0,
                retryDelay: Duration.zero,
                fetcher: (_, id) async =>
                    FollowFetchedDetails(title: id, chapters: _chapters(7)),
              ),
              onOpenComic: (_) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Empty DB: rail must not render.
        expect(
          find.byKey(const ValueKey('topic_hub_observed_updates_section')),
          findsNothing,
        );

        // Seed 1 unfollowed passive +2 chapters diff.
        _seedDiff(
          store,
          sourceKey: 'eh',
          comicId: 'p1',
          title: 'Finished Unfavorited Updated',
          oldChapters: 5,
          newChapters: 7,
          eventAtMs: now - 1 * _dayMs,
          seen: true,
        );
        await tester.pumpAndSettle();

        // Discover tab renders observed updates section with passive card.
        expect(
          find.byKey(const ValueKey('topic_hub_observed_updates_section')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('topic_observed_work_eh@p1')),
          findsOneWidget,
        );
        expect(find.text('Passive discovery'), findsOneWidget);

        // Switch to Smart tab (index 4): also renders the rail.
        final smartNav = find.byKey(const ValueKey('topic_nav_smart'));
        await tester.ensureVisible(smartNav);
        await tester.pumpAndSettle();
        await tester.tap(smartNav);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('topic_hub_observed_updates_section')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('topic_observed_work_eh@p1')),
          findsOneWidget,
        );

        // Long-press opens follow policy dialog -> switch to cloud check -> save.
        await tester.longPress(
          find.byKey(const ValueKey('topic_observed_work_eh@p1')),
        );
        await tester.pumpAndSettle();
        final networkRadio = find.byKey(
          const ValueKey('comic_follow_policy_mode_network'),
        );
        expect(networkRadio, findsOneWidget);
        await tester.tap(networkRadio);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('comic_follow_policy_save')));
        await tester.pumpAndSettle();

        expect(
          repo.loadScope().followConfig.followedWorkKeys,
          contains('eh@p1'),
        );
        _assertNoDuplicatesOrErrors(tester);
      },
    );

    testWidgets(
      'responsive width x text scale matrix (320/360/420/768/1024 x 1.0/1.3) zero overflow',
      (tester) async {
        final dir = Directory.systemTemp.createTempSync('p15_3b_matrix_');
        final store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
        addTearDown(() {
          store.dispose();
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });

        final now = _nowMs();
        _seedDiff(
          store,
          sourceKey: 'eh',
          comicId: 'm1',
          title: 'Very Long Passive Discovery Title That Must Ellipsize Cleanly',
          oldChapters: 10,
          newChapters: 14,
          eventAtMs: now - 1 * _dayMs,
          seen: true,
        );
        final work = TopicWorkItem(
          workKey: 'eh@m1',
          memberKeys: const ['eh@m1'],
          title: 'Very Long Passive Discovery Title That Must Ellipsize Cleanly',
          hasProgress: true,
          lastReadAtMs: now - 5 * _dayMs,
        );
        final snap = (
          works: [work],
          autoAlbums: [
            _tagAlbum('auto:tag:m', 'Matrix Topic', [work]),
          ],
          smartAlbums: const <TopicAlbum>[],
          customAlbums: const <TopicAlbum>[],
          knownKeys: {'eh@m1'},
          aliasLookup: const <String, String>{},
          candidates: const <TopicCandidateComic>[],
        );
        final repo = TopicRepository(
          settings: {
            topicScopeConfigPrefsKey: const TopicScopeConfig(
              discoverMode: TopicDiscoverMode.list,
            ).toJson(),
          },
        );

        for (final width in const [320.0, 360.0, 420.0, 768.0, 1024.0]) {
          for (final scaler in const [1.0, 1.3]) {
            tester.view.physicalSize = Size(width, 900);
            tester.view.devicePixelRatio = 1;
            await tester.pumpWidget(
              MaterialApp(
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scaler)),
                  child: child!,
                ),
                home: TopicHubPage(
                  key: ValueKey('matrix_${width}_$scaler'),
                  repository: repo,
                  initialSnapshot: snap,
                  followUpdateStore: store,
                  onOpenComic: (_) async {},
                ),
              ),
            );
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('topic_hub_observed_updates_section')),
              findsOneWidget,
              reason: 'Missing rail at ${width}x$scaler',
            );
            _assertNoDuplicatesOrErrors(tester);
          }
        }
        addTearDown(tester.view.reset);
      },
    );
  });
}
