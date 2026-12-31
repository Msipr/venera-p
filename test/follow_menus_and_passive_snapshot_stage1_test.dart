import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/follow_update_scheduler.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';

List<FollowChapterEntry> _chapters(int count) => [
  for (var i = 1; i <= count; i++) FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
];

const _works = <TopicWorkItem>[
  TopicWorkItem(
    workKey: 'eh@1',
    memberKeys: ['eh@1'],
    title: 'Followed One',
    chapterCount: 10,
  ),
  TopicWorkItem(
    workKey: 'eh@2',
    memberKeys: ['eh@2'],
    title: 'Unfollowed Two',
    chapterCount: 8,
  ),
];

final _album = TopicAlbum(
  id: 'custom:t1',
  title: 'Alpha Topic',
  kind: TopicKind.custom,
  works: _works,
  favoriteCount: 2,
);

TopicSnapshot _snapshot() => (
  works: _works,
  autoAlbums: const [],
  smartAlbums: const [],
  customAlbums: [_album],
  knownKeys: {'eh@1', 'eh@2'},
  aliasLookup: const {},
  candidates: const [],
);

class _Harness {
  late Directory dir;
  late FollowUpdateStore store;
  late TopicRepository repo;

  Future<void> init({
    TopicFollowConfig? follow,
    TopicHubCardStyle albumDetailStyle = TopicHubCardStyle.grid,
  }) async {
    dir = Directory.systemTemp.createTempSync('follow_p15_1_');
    store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    final def = CustomTopicDefinition(
      id: 'custom:t1',
      title: 'Alpha Topic',
      mode: CustomTopicMode.curated,
      memberKeys: const ['eh@1', 'eh@2'],
    );
    repo = TopicRepository(
      settings: {
        topicScopeConfigPrefsKey: TopicScopeConfig(
          hubCardStyle: TopicHubCardStyle.grid,
          albumViewById: {
            'custom:t1': TopicAlbumViewOverride(style: albumDetailStyle),
          },
          followConfig:
              follow ??
              const TopicFollowConfig(
                followedTopicIds: ['custom:t1'],
                followedWorkKeys: ['eh@1'],
              ),
        ).toJson(),
        customTopicsPrefsKey: [def.toJson()],
      },
    );
  }

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(800, 1400),
    double scaler = 1.0,
    String? initialAlbumId,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scaler)),
          child: child!,
        ),
        home: TopicHubPage(
          repository: repo,
          initialSnapshot: _snapshot(),
          initialAlbumId: initialAlbumId,
          followUpdateStore: store,
          followUpdateScheduler: FollowUpdateScheduler(
            store: store,
            maxRetries: 0,
            retryDelay: Duration.zero,
            fetcher: (_, id) async =>
                FollowFetchedDetails(title: id, chapters: _chapters(10)),
          ),
          onOpenComic: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void dispose() {
    store.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  test(
    'passive snapshot writes event seen=true without polluting unseen count',
    () {
      final dir = Directory.systemTemp.createTempSync('follow_passive_');
      final dbPath = '${dir.path}/fu.db';
      final store = FollowUpdateStore.forTesting(dbPath: dbPath);
      try {
        // Read-only lookup on missing DB must not create file.
        expect(store.latestEventsByWorkKeys(['eh@10']), isEmpty);
        expect(File(dbPath).existsSync(), isFalse);

        // Unfollowed passive observation: baseline then update with seen immediately.
        store.recordObservation(
          sourceKey: 'eh',
          comicId: '10',
          title: 'Silent Comic',
          chapters: _chapters(5),
          markEventSeenImmediately: true,
          nowMs: 1000,
        );
        final silentRes = store.recordObservation(
          sourceKey: 'eh',
          comicId: '10',
          title: 'Silent Comic',
          chapters: _chapters(7),
          markEventSeenImmediately: true,
          nowMs: 2000,
        );
        expect(silentRes.event, isNotNull);
        expect(silentRes.event!.seen, isTrue);
        expect(store.countUnseenEvents(), 0);
        expect(store.getWorkSnapshot('eh', '10')?.chapterCount, 7);

        // Followed observation: default markEventSeenImmediately=false -> unseen.
        store.recordObservation(
          sourceKey: 'eh',
          comicId: '20',
          title: 'Followed Comic',
          chapters: _chapters(3),
          nowMs: 1000,
        );
        final liveRes = store.recordObservation(
          sourceKey: 'eh',
          comicId: '20',
          title: 'Followed Comic',
          chapters: _chapters(4),
          nowMs: 2500,
        );
        expect(liveRes.event, isNotNull);
        expect(liveRes.event!.seen, isFalse);
        expect(store.countUnseenEvents(), 1);

        final latest = store.latestEventsByWorkKeys(['eh@10', 'eh@20', 'bad']);
        expect(latest.keys, containsAll(['eh@10', 'eh@20']));
        expect(latest['eh@10']!.newChapterCount, 7);
        expect(latest['eh@10']!.seen, isTrue);
        expect(latest['eh@20']!.newChapterCount, 4);
        expect(latest['eh@20']!.seen, isFalse);
      } finally {
        store.dispose();
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      }
    },
  );

  testWidgets(
    'album detail grid card long press opens follow policy dialog and saves',
    (tester) async {
      final h = _Harness();
      await h.init(
        follow: const TopicFollowConfig(),
        albumDetailStyle: TopicHubCardStyle.grid,
      );
      addTearDown(h.dispose);
      await h.pump(tester, initialAlbumId: 'custom:t1');

      final card = find.byKey(const ValueKey('topic_work_eh@1'));
      expect(card, findsOneWidget);
      await tester.longPress(card);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('topic_work_menu_follow_policy')),
        findsOneWidget,
      );
      await _tap(tester, 'topic_work_menu_follow_policy');
      await _tap(tester, 'comic_follow_policy_mode_localOnly');
      await _tap(tester, 'comic_follow_policy_save');

      final saved = h.repo.loadScope().followConfig;
      expect(saved.followedWorkKeys, contains('eh@1'));
      expect(saved.networkCheckDisabledWorkKeys, contains('eh@1'));
    },
  );

  testWidgets(
    'Hub album long press exposes topic follow policy dialog and saves rule',
    (tester) async {
      final h = _Harness();
      await h.init();
      addTearDown(h.dispose);
      await h.pump(tester);

      final albumCard = find.byKey(const ValueKey('topic_album_custom:t1'));
      expect(albumCard, findsOneWidget);
      await tester.longPress(albumCard);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('topic_action_follow_policy')),
        findsOneWidget,
      );
      await _tap(tester, 'topic_action_follow_policy');
      await _tap(tester, 'topic_rule_cfg_detect_pages');
      await _tap(tester, 'topic_rule_cfg_save');

      final saved = h.repo.loadScope().followConfig.topicRulesById['custom:t1'];
      expect(saved, isNotNull);
      expect(saved!.detectPages, isFalse);
    },
  );

  testWidgets(
    'embedded follow workspace shows settings button and hides unfollowed events',
    (tester) async {
      final h = _Harness();
      await h.init(
        follow: const TopicFollowConfig(
          followedWorkKeys: ['eh@1'],
          enableIntervalCheck: false,
          enableDailyTimeCheck: false,
          checkOnHomeEnter: false,
          checkOnTopicEnter: false,
        ),
      );
      addTearDown(h.dispose);

      // Seed unseen event for followed work and an unfollowed work.
      h.store.recordObservation(
        sourceKey: 'eh',
        comicId: '1',
        title: 'Followed One',
        chapters: _chapters(5),
        nowMs: 1000,
      );
      final followedEv = h.store
          .recordObservation(
            sourceKey: 'eh',
            comicId: '1',
            title: 'Followed One',
            chapters: _chapters(6),
            nowMs: 2000,
          )
          .event!;
      h.store.recordObservation(
        sourceKey: 'eh',
        comicId: '999',
        title: 'Unfollowed Legacy',
        chapters: _chapters(2),
        nowMs: 1000,
      );
      final unfollowedEv = h.store
          .recordObservation(
            sourceKey: 'eh',
            comicId: '999',
            title: 'Unfollowed Legacy',
            chapters: _chapters(4),
            nowMs: 2100,
          )
          .event!;

      await h.pump(tester);
      // Hub follow rail excludes unfollowed event.
      expect(
        find.byKey(const ValueKey('topic_hub_follow_event_eh@1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('topic_hub_follow_event_eh@999')),
        findsNothing,
      );

      await _tap(tester, 'topic_nav_follow');
      expect(
        find.byKey(const ValueKey('topic_follow_workspace')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('topic_follow_workspace_work_${followedEv.workKey}')),
        findsOneWidget,
      );
      expect(
        find.byKey(
          ValueKey('topic_follow_workspace_work_${unfollowedEv.workKey}'),
        ),
        findsNothing,
      );

      // Embedded settings entry directly accessible.
      expect(
        find.byKey(const ValueKey('topic_follow_settings_button')),
        findsOneWidget,
      );
      await _tap(tester, 'topic_follow_settings_button');
      await _tap(tester, 'topic_follow_cfg_home_badge');
      await _tap(tester, 'topic_follow_cfg_save');
      expect(h.repo.loadScope().followConfig.homeBadgeIndicator, isFalse);
    },
  );

  for (final size in [const Size(360, 800), const Size(768, 1024)]) {
    for (final scaler in [1.0, 1.3]) {
      testWidgets(
        'embedded follow workspace zero overflow at ${size.width.toInt()}dp x $scaler',
        (tester) async {
          final h = _Harness();
          await h.init();
          addTearDown(h.dispose);
          await h.pump(tester, size: size, scaler: scaler);
          await _tap(tester, 'topic_nav_follow');
          expect(tester.takeException(), isNull);
          expect(find.byType(ErrorWidget), findsNothing);
        },
      );
    }
  }

  test('translation keys appear once per locale and zero BackdropFilter', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final json = jsonDecode(raw) as Map<String, dynamic>;
    for (final key in ['Follow policy', 'Topic follow policy', 'Cloud check']) {
      for (final locale in ['zh_CN', 'zh_TW', 'en_US']) {
        final map = json[locale] as Map<String, dynamic>;
        expect(map.containsKey(key), isTrue, reason: 'missing $key in $locale');
      }
      final occurrences = RegExp('"${RegExp.escape(key)}"\\s*:')
          .allMatches(raw)
          .length;
      expect(occurrences, 3, reason: 'expected 3 occurrences for $key');
    }
    for (final path in [
      'lib/foundation/comic_meta_cache.dart',
      'lib/foundation/topic/follow_update_store.dart',
      'lib/pages/topic_hub_page.dart',
    ]) {
      expect(File(path).readAsStringSync().contains('BackdropFilter'), isFalse);
    }
  });
}
