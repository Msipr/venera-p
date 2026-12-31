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

final _w1 = TopicWorkItem(
  workKey: 'eh@1',
  memberKeys: const ['eh@1'],
  title: 'One',
  canonicalTags: const {'campus'},
);
final _w2 = TopicWorkItem(
  workKey: 'eh@2',
  memberKeys: const ['eh@2'],
  title: 'Two',
  canonicalTags: const {'music'},
  historyEp: 15,
);
final _w3 = TopicWorkItem(
  workKey: 'jm@3',
  memberKeys: const ['jm@3'],
  title: 'Three',
  canonicalTags: const {'campus'},
);
final _works = [_w1, _w2, _w3];
final _albumA = TopicAlbum(
  id: 'custom:test',
  title: 'Test Topic',
  kind: TopicKind.custom,
  works: [_w1, _w2],
);
final _albumB = TopicAlbum(
  id: 'auto:smart:x',
  title: 'Smart X',
  kind: TopicKind.smart,
  works: [_w3],
);

List<FollowChapterEntry> _chapters(int from, int to) => [
  for (var i = from; i <= to; i++)
    FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
];

class _Harness {
  late Directory dir;
  late FollowUpdateStore store;
  late TopicRepository repo;
  late Map<String, dynamic> settings;
  var saves = 0;
  var fetchCalls = 0;
  var fetchChapterTo = 103;
  final opened = <String>[];

  TopicFollowConfig config({
    bool daily = false,
    bool topicEnter = false,
    List<String> followed = const ['custom:test'],
  }) => TopicFollowConfig(
    followedTopicIds: followed,
    enableDailyTimeCheck: daily,
    checkOnTopicEnter: topicEnter,
  );

  Future<void> init({TopicFollowConfig? follow}) async {
    dir = Directory.systemTemp.createTempSync('follow_ui_');
    store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    // eh@1: baseline 100 chapters / 24p, then +101..103 / 32p.
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '1',
      title: 'One',
      updateTime: '2026-01-01',
      maxPage: 24,
      chapters: _chapters(1, 100),
      nowMs: 1000,
    );
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '1',
      title: 'One',
      updateTime: '2026-02-01',
      maxPage: 32,
      chapters: _chapters(1, 103),
      nowMs: 2000,
    );
    // eh@2: 100 chapters, read 15 via loader.
    store.recordObservation(
      sourceKey: 'eh',
      comicId: '2',
      title: 'Two',
      chapters: _chapters(1, 100),
      nowMs: 1000,
    );
    final def = CustomTopicDefinition(
      id: 'custom:test',
      title: 'Test Topic',
      mode: CustomTopicMode.rule,
      includeTags: const ['campus'],
    );
    settings = {
      topicScopeConfigPrefsKey: TopicScopeConfig(
        followConfig: follow ?? config(),
      ).toJson(),
      customTopicsPrefsKey: [def.toJson()],
    };
    repo = TopicRepository(settings: settings, onSave: () => saves++);
  }

  FollowUpdateScheduler scheduler() => FollowUpdateScheduler(
    store: store,
    maxRetries: 0,
    retryDelay: Duration.zero,
    fetcher: (source, id) async {
      fetchCalls++;
      if (source == 'eh' && id == '1') {
        return FollowFetchedDetails(
          title: 'One',
          updateTime: '2026-03-01',
          maxPage: 32,
          chapters: _chapters(1, fetchChapterTo),
        );
      }
      return FollowFetchedDetails(
        title: id == '2' ? 'Two' : 'Three',
        chapters: _chapters(1, 100),
      );
    },
  );

  TopicSnapshot snapshot() => (
    works: _works,
    autoAlbums: const [],
    smartAlbums: [_albumB],
    customAlbums: [_albumA],
    knownKeys: {'eh@1', 'eh@2', 'jm@3'},
    aliasLookup: const {},
    candidates: const [],
  );

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1000, 1600),
    double scaler = 1,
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
          initialSnapshot: snapshot(),
          initialAlbumId: initialAlbumId,
          followUpdateStore: store,
          followUpdateScheduler: scheduler(),
          readEpisodesLoader: () => {
            'eh@2': {for (var i = 1; i <= 15; i++) 'c$i'},
          },
          onOpenComic: (key) async => opened.add(key),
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
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  testWidgets('rule overrides editor preview + save, detail exclude', (
    tester,
  ) async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    await h.pump(tester);
    await _tap(tester, 'topic_nav_custom');
    // Long-press album card -> edit.
    final card = find.byKey(const ValueKey('topic_album_custom:test'));
    expect(card, findsWidgets);
    await tester.longPress(card.first);
    await tester.pumpAndSettle();
    await _tap(tester, 'topic_action_edit');
    String preview() => tester
        .widget<Text>(find.byKey(const ValueKey('custom_topic_preview_count')))
        .data!;
    expect(preview(), contains('2'));
    await _tap(tester, 'custom_topic_manage_rule_works');
    // Include Two (music, not matching campus).
    await _tap(tester, 'custom_topic_override_eh@2');
    // Exclude Three (campus hit).
    await _tap(tester, 'custom_topic_override_mode_exclude');
    await _tap(tester, 'custom_topic_override_jm@3');
    await _tap(tester, 'custom_topic_override_save');
    expect(preview(), contains('2')); // One + Two, Three excluded
    await _tap(tester, 'custom_topic_save');
    final def = h.repo.loadCustomTopics().single;
    expect(def.extraMemberKeys, ['eh@2']);
    expect(def.excludedMemberKeys, ['jm@3']);

    // Detail page: remove One via exclude button.
    await tester.pumpWidget(const SizedBox());
    await h.pump(tester, initialAlbumId: 'custom:test');
    expect(
      find.byKey(const ValueKey('topic_work_exclude_from_rule_eh@1')),
      findsWidgets,
    );
    await tester.tap(
      find.byKey(const ValueKey('topic_work_exclude_from_rule_eh@1')).first,
    );
    await tester.pumpAndSettle();
    final def2 = h.repo.loadCustomTopics().single;
    expect(def2.excludedMemberKeys, contains('eh@1'));
    expect(def2.extraMemberKeys, ['eh@2']);
  });

  testWidgets('follow toggle + select works persists whitelist', (
    tester,
  ) async {
    final h = _Harness();
    await h.init(follow: h.config(followed: const []));
    addTearDown(h.dispose);
    await h.pump(tester, initialAlbumId: 'custom:test');
    expect(find.byKey(const ValueKey('topic_album_follow_rail')), findsNothing);
    await _tap(tester, 'topic_album_overflow_menu');
    await _tap(tester, 'topic_album_follow_toggle');
    expect(h.repo.loadScope().followConfig.followedTopicIds, ['custom:test']);
    await _tap(tester, 'topic_album_follow_summary_line');
    expect(
      find.byKey(const ValueKey('topic_album_follow_rail')),
      findsOneWidget,
    );
    await _tap(tester, 'topic_album_follow_works_button');
    await _tap(tester, 'topic_follow_work_eh@2'); // uncheck Two
    await _tap(tester, 'topic_follow_works_save');
    final cfg = h.repo.loadScope().followConfig;
    final resolved = resolveFollowedWorksForAlbum(_albumA, cfg);
    expect(resolved.map((w) => w.workKey), ['eh@1']);
  });

  testWidgets('follow center updates/catchup/topics/check/mark-all', (
    tester,
  ) async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    await h.pump(tester);
    expect(
      find.byKey(const ValueKey('topic_hub_follow_section')),
      findsOneWidget,
    );
    expect(h.store.countUnseenEvents(), 1);
    await _tap(tester, 'topic_follow_center_button');
    expect(
      find.byKey(const ValueKey('topic_follow_workspace')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topic_follow_center_subpage')),
      findsNothing,
    );
    for (final t in ['Ch 101', 'Ch 102', 'Ch 103']) {
      expect(find.text(t), findsWidgets);
    }
    expect(find.textContaining('24p → 32p'), findsWidgets);
    expect(find.textContaining('2026-02-01'), findsWidgets);
    // Check now with mock fetcher adds Ch 104 event.
    h.fetchChapterTo = 104;
    await _tap(tester, 'topic_follow_check_now');
    expect(h.fetchCalls, greaterThan(0));
    expect(find.text('Ch 104'), findsWidgets);
    expect(h.store.countUnseenEvents(), 2);
    await _tap(tester, 'topic_follow_mark_all_seen');
    expect(h.store.countUnseenEvents(), 0);
    // Catch-up: 85 unread, next Ch 16.
    await _tap(tester, 'topic_follow_filter_catchup');
    expect(find.textContaining('85'), findsWidgets);
    expect(find.textContaining('Ch 16'), findsWidgets);
    // Topics: open manage sheet directly from topics strip, toggle Smart X on, Test Topic off.
    await _tap(tester, 'topic_follow_topics_manage_btn');
    await _tap(tester, 'topic_follow_topic_toggle_auto:smart:x');
    expect(
      h.repo.loadScope().followConfig.followedTopicIds,
      contains('auto:smart:x'),
    );
    await _tap(tester, 'topic_follow_topic_toggle_custom:test');
    expect(
      h.repo.loadScope().followConfig.followedTopicIds,
      isNot(contains('custom:test')),
    );
  });

  testWidgets('follow settings persist; no-change writes zero', (tester) async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    await h.pump(tester);
    await _tap(tester, 'topic_follow_center_button');
    final before = h.saves;
    await _tap(tester, 'topic_follow_settings_button');
    await _tap(tester, 'topic_follow_cfg_save');
    expect(h.saves, before);
    await _tap(tester, 'topic_follow_settings_button');
    await _tap(tester, 'topic_follow_cfg_daily_switch');
    await _tap(tester, 'topic_follow_cfg_hero_takeover');
    await _tap(tester, 'topic_follow_cfg_home_badge');
    await _tap(tester, 'topic_follow_cfg_save');
    expect(h.saves, before + 1);
    final cfg = h.repo.loadScope().followConfig;
    expect(cfg.enableDailyTimeCheck, isTrue);
    expect(cfg.homeHeroTakeover, isFalse);
    expect(cfg.homeBadgeIndicator, isFalse);
  });

  testWidgets('topicEnter daily window triggers once, records daily', (
    tester,
  ) async {
    final h = _Harness();
    await h.init(follow: h.config(daily: true, topicEnter: true));
    addTearDown(h.dispose);
    await h.pump(tester);
    expect(h.fetchCalls, greaterThan(0));
    expect(h.repo.loadFollowLastDailyRunAtMs(), isNotNull);
    final calls = h.fetchCalls;
    // Re-pump: daily already recorded + entry cooldown -> no refetch.
    await h.pump(tester);
    expect(h.fetchCalls, calls);
  });

  testWidgets('narrow widths center tabs + album rail zero overflow', (
    tester,
  ) async {
    final h = _Harness();
    await h.init();
    addTearDown(h.dispose);
    for (final width in [200.0, 360.0, 600.0, 1100.0]) {
      for (final scaler in [1.0, 1.3]) {
        await h.pump(
          tester,
          size: Size(width, 900),
          scaler: scaler,
          initialAlbumId: 'custom:test',
        );
        expect(tester.takeException(), isNull, reason: '$width x$scaler');
        await _tap(tester, 'topic_album_follow_summary_line');
        expect(
          find.byKey(const ValueKey('topic_album_follow_rail')),
          findsOneWidget,
        );
        await _tap(tester, 'topic_album_open_follow_center');
        for (final filter in [
          'topic_follow_filter_all',
          'topic_follow_filter_updates',
          'topic_follow_filter_catchup',
          'topic_follow_filter_cloud',
          'topic_follow_filter_local',
        ]) {
          await _tap(tester, filter);
          expect(tester.takeException(), isNull, reason: '$filter $width');
        }
        expect(
          find.byWidgetPredicate(
            (w) => w.runtimeType.toString().contains('Backdrop'),
          ),
          findsNothing,
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      }
    }
  });

  test('translation new keys in three sections exactly once as keys', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Follow updates',
      'Unfollow',
      'Check now',
      'Follow center',
      'Follow settings',
      'Mark all read',
      'Select followed comics',
      'Manual comic overrides',
      'Remove from this topic',
      'Catch-up',
      'Followed topics',
      'Select all',
      'Invert selection',
      'New chapters',
      'unread',
      'Latest',
      'Daily check',
      'Interval check',
      'Check on home enter',
      'Check on topic enter',
      'Entry cooldown',
      'Catch-up reminder',
      'Minimum unread chapters',
      'Home hero takeover',
      'Home badge',
      'No updates yet',
      'No catch-up works',
    ];
    for (final k in keys) {
      for (final loc in ['zh_CN', 'zh_TW', 'en_US']) {
        expect((decoded[loc] as Map).containsKey(k), isTrue, reason: '$loc $k');
      }
      expect('"$k":'.allMatches(raw).length, 3, reason: k);
    }
  });
}
