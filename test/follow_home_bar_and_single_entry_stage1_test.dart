import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/follow_update_scheduler.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

final _w1 = TopicWorkItem(
  workKey: 'eh@1',
  memberKeys: const ['eh@1'],
  title: 'One',
  historyEp: 100,
);
final _w2 = TopicWorkItem(
  workKey: 'eh@2',
  memberKeys: const ['eh@2'],
  title: 'Two',
  historyEp: 15,
);
final _album = TopicAlbum(
  id: 'custom:test',
  title: 'Test Topic',
  kind: TopicKind.custom,
  works: [_w1, _w2],
);

TopicSnapshot _snapshot() => (
  works: [_w1, _w2],
  autoAlbums: const [],
  smartAlbums: const [],
  customAlbums: [_album],
  knownKeys: {'eh@1', 'eh@2'},
  aliasLookup: const {},
  candidates: const [],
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
  var fetchCalls = 0;

  void init({
    bool withEvent = false,
    bool withCatchUp = false,
    int? lastRunAtMs,
  }) {
    dir = Directory.systemTemp.createTempSync('follow_p16_1_');
    store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    if (withEvent) {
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
    }
    if (withCatchUp) {
      store.recordObservation(
        sourceKey: 'eh',
        comicId: '2',
        title: 'Two',
        chapters: _chapters(1, 100),
        nowMs: 1000,
      );
    }
    final follow = TopicFollowConfig(
      followedTopicIds: const ['custom:test'],
      enableDailyTimeCheck: false,
      checkOnHomeEnter: false,
      checkOnTopicEnter: false,
      entryCooldownMinutes: 1440,
      homeBadgeIndicator: true,
      catchUpReminderEnabled: withCatchUp,
      homeHeroIncludeCatchUp: withCatchUp,
    );
    settings = {
      topicScopeConfigPrefsKey: TopicScopeConfig(followConfig: follow).toJson(),
    };
    repo = TopicRepository(settings: settings, onSave: () {});
    if (lastRunAtMs != null) {
      repo.saveFollowLastRunAtMs(lastRunAtMs);
    }
  }

  FollowUpdateScheduler scheduler() => FollowUpdateScheduler(
    store: store,
    maxRetries: 0,
    retryDelay: Duration.zero,
    fetcher: (source, id) async {
      fetchCalls++;
      return FollowFetchedDetails(title: 'T$id', chapters: _chapters(1, 100));
    },
  );

  void dispose() {
    store.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }

  Future<void> pumpHome(
    WidgetTester tester, {
    LauncherHomeConfig config = const LauncherHomeConfig(
      heroHeightTier: HeroHeightTier.compact,
    ),
    Size size = const Size(420, 900),
    double scaler = 1.0,
    bool withScheduler = true,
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
        home: Scaffold(
          body: SingleChildScrollView(
            child: LauncherHomePage.coreReadingForTesting(
              config: config,
              topicSnapshot: _snapshot(),
              topicScope: repo.loadScope(),
              followUpdateStore: store,
              followUpdateScheduler: withScheduler ? scheduler() : null,
              topicRepository: repo,
              readEpisodesLoader: () => {
                'eh@2': {for (var i = 1; i <= 15; i++) 'c$i'},
                'eh@1': {for (var i = 1; i <= 100; i++) 'c$i'},
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpHub(
    WidgetTester tester, {
    Size size = const Size(420, 900),
    double scaler = 1.0,
    bool initialOpenFollowCenter = false,
    int initialFollowTab = 0,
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
          followUpdateStore: store,
          followUpdateScheduler: scheduler(),
          readEpisodesLoader: () => {
            'eh@2': {for (var i = 1; i <= 15; i++) 'c$i'},
            'eh@1': {for (var i = 1; i <= 100; i++) 'c$i'},
          },
          initialOpenFollowCenter: initialOpenFollowCenter,
          initialFollowTab: initialFollowTab,
          initialAlbumId: initialAlbumId,
          onOpenComic: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

void _assertNoDuplicateValueKeys(WidgetTester tester) {
  final seen = <String>{};
  for (final element in find.byWidgetPredicate((w) => w.key is ValueKey).evaluate()) {
    final key = element.widget.key as ValueKey;
    final id = '${key.runtimeType}:${key.value}';
    if (key.value is String &&
        (key.value as String).startsWith('topic_follow_')) {
      expect(seen.add(id), isTrue, reason: 'Duplicate key: $id');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('LauncherHomeConfig follow entry defaults, JSON roundtrip, copyWith, ==', () {
    const def = LauncherHomeConfig();
    expect(def.followEntryStyle, LauncherFollowEntryStyle.bar);
    expect(def.followEntryPersistent, isTrue);
    expect(def.followEntryShowCheckTime, isTrue);

    final legacy = LauncherHomeConfig.fromJson({});
    expect(legacy.followEntryStyle, LauncherFollowEntryStyle.bar);
    expect(legacy.followEntryPersistent, isTrue);
    expect(legacy.followEntryShowCheckTime, isTrue);

    final custom = def.copyWith(
      followEntryStyle: LauncherFollowEntryStyle.badge,
      followEntryPersistent: false,
      followEntryShowCheckTime: false,
    );
    expect(custom, isNot(def));
    final restored = LauncherHomeConfig.fromJson(custom.toJson());
    expect(restored.followEntryStyle, LauncherFollowEntryStyle.badge);
    expect(restored.followEntryPersistent, isFalse);
    expect(restored.followEntryShowCheckTime, isFalse);
    expect(restored, equals(custom));
    expect(restored.hashCode, equals(custom.hashCode));
  });

  testWidgets('Home info bar idle state, persistence, badge and hidden modes', (
    tester,
  ) async {
    final h = _Harness()..init();
    addTearDown(h.dispose);

    // Idle + never checked -> persistent bar visible.
    await h.pumpHome(tester);
    expect(find.byKey(const ValueKey('home_topics_follow_bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('home_topics_follow_badge_dot')), findsNothing);
    expect(find.textContaining('Never checked'), findsOneWidget);

    // Save a last-run timestamp -> formatted time appears.
    final now = DateTime.now();
    h.repo.saveFollowLastRunAtMs(now.millisecondsSinceEpoch);
    await h.pumpHome(tester);
    expect(find.textContaining('Last checked'), findsOneWidget);

    // persistent=false when idle -> hidden.
    await h.pumpHome(
      tester,
      config: const LauncherHomeConfig(
        heroHeightTier: HeroHeightTier.compact,
        followEntryPersistent: false,
      ),
    );
    expect(find.byKey(const ValueKey('home_topics_follow_bar')), findsNothing);
    expect(find.byKey(const ValueKey('home_topics_follow_badge')), findsNothing);

    // style=badge + persistent=true -> chip in header, no bar.
    await h.pumpHome(
      tester,
      config: const LauncherHomeConfig(
        heroHeightTier: HeroHeightTier.compact,
        followEntryStyle: LauncherFollowEntryStyle.badge,
        followEntryPersistent: true,
      ),
    );
    expect(find.byKey(const ValueKey('home_topics_follow_bar')), findsNothing);
    expect(find.byKey(const ValueKey('home_topics_follow_badge')), findsOneWidget);

    // style=hidden -> neither bar nor badge.
    await h.pumpHome(
      tester,
      config: const LauncherHomeConfig(
        heroHeightTier: HeroHeightTier.compact,
        followEntryStyle: LauncherFollowEntryStyle.hidden,
      ),
    );
    expect(find.byKey(const ValueKey('home_topics_follow_bar')), findsNothing);
    expect(find.byKey(const ValueKey('home_topics_follow_badge')), findsNothing);
  });

  testWidgets('Home info bar catch-up state opens Catch-up filter in hub', (
    tester,
  ) async {
    final h = _Harness()
      ..init(
        withCatchUp: true,
        lastRunAtMs: DateTime.now().millisecondsSinceEpoch,
      );
    addTearDown(h.dispose);

    await h.pumpHome(tester);
    expect(find.byKey(const ValueKey('home_topics_follow_bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('home_topics_follow_badge_dot')), findsNothing);
    expect(find.textContaining('Catch-up 1'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('home_topics_follow_badge')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_follow_workspace')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_follow_center_subpage')), findsNothing);
    final chip = tester.widget<ChoiceChip>(
      find.byKey(const ValueKey('topic_follow_filter_catchup')),
    );
    expect(chip.selected, isTrue);
  });

  testWidgets('Home info bar unseen updates opens Updates filter + refresh runs', (
    tester,
  ) async {
    final h = _Harness()..init(withEvent: true);
    addTearDown(h.dispose);

    await h.pumpHome(tester);
    expect(find.byKey(const ValueKey('home_topics_follow_bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('home_topics_follow_badge_dot')), findsOneWidget);
    expect(find.textContaining('New updates 1'), findsOneWidget);

    // Refresh button triggers scheduler and writes lastRunAtMs.
    expect(h.repo.loadFollowLastRunAtMs(), isNull);
    await tester.tap(find.byKey(const ValueKey('home_topics_follow_refresh')));
    await tester.pumpAndSettle();
    expect(h.fetchCalls, greaterThan(0));
    expect(h.repo.loadFollowLastRunAtMs(), isNotNull);
    expect(find.textContaining('Last checked'), findsOneWidget);

    // Tapping bar opens hub directly on Updates filter.
    await tester.tap(find.byKey(const ValueKey('home_topics_follow_badge')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_follow_workspace')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_follow_center_subpage')), findsNothing);
    final chip = tester.widget<ChoiceChip>(
      find.byKey(const ValueKey('topic_follow_filter_updates')),
    );
    expect(chip.selected, isTrue);
  });

  testWidgets('TopicHub single entry: top button switches tab 5 + album pops back', (
    tester,
  ) async {
    final h = _Harness()..init(withEvent: true, withCatchUp: true);
    addTearDown(h.dispose);

    await h.pumpHub(tester);
    expect(find.textContaining('Follow center'), findsWidgets);
    expect(find.byKey(const ValueKey('topic_follow_center_button')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_follow_settings_button')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('topic_follow_center_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_follow_workspace')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_follow_center_subpage')), findsNothing);
    expect(find.byKey(const ValueKey('topic_follow_center_button')), findsNothing);
    expect(find.byKey(const ValueKey('topic_follow_settings_button')), findsOneWidget);
    _assertNoDuplicateValueKeys(tester);

    // Album deep link -> tap Follow center -> pops back to hub tab 5.
    await tester.pumpWidget(const SizedBox());
    await h.pumpHub(tester, initialAlbumId: 'custom:test');
    await tester.tap(find.byKey(const ValueKey('topic_album_follow_summary_line')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_album_open_follow_center')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_follow_workspace')), findsOneWidget);
    expect(find.byKey(const ValueKey('topic_follow_center_subpage')), findsNothing);
    expect(find.byKey(const ValueKey('topic_follow_center_button')), findsNothing);
  });

  testWidgets('Narrow & wide widths zero overflow/clipping/BackdropFilter', (
    tester,
  ) async {
    final h = _Harness()
      ..init(
        withEvent: true,
        withCatchUp: true,
        lastRunAtMs: DateTime.now().millisecondsSinceEpoch,
      );
    addTearDown(h.dispose);

    for (final width in [320.0, 360.0, 390.0, 420.0, 768.0, 1024.0]) {
      for (final scaler in [1.0, 1.3]) {
        await h.pumpHub(
          tester,
          size: Size(width, 900),
          scaler: scaler,
          initialOpenFollowCenter: true,
        );
        expect(tester.takeException(), isNull, reason: 'hub $width x$scaler');
        expect(find.byType(ErrorWidget), findsNothing);
        expect(find.byType(BackdropFilter), findsNothing);
        _assertNoDuplicateValueKeys(tester);

        final checkRect = tester.getRect(
          find.byKey(const ValueKey('topic_follow_check_now')),
        );
        final markRect = tester.getRect(
          find.byKey(const ValueKey('topic_follow_mark_all_seen')),
        );
        expect(checkRect.right, lessThanOrEqualTo(width + 0.5),
            reason: 'check clipped at $width x$scaler');
        expect(markRect.right, lessThanOrEqualTo(width + 0.5),
            reason: 'markAll clipped at $width x$scaler');

        await h.pumpHome(
          tester,
          config: const LauncherHomeConfig(
            showHeroCard: false,
            heroHeightTier: HeroHeightTier.standard,
          ),
          size: Size(width, 900),
          scaler: scaler,
        );
        expect(tester.takeException(), isNull, reason: 'home $width x$scaler');
        expect(find.byType(ErrorWidget), findsNothing);
        expect(find.byType(BackdropFilter), findsNothing);
        final barRect = tester.getRect(
          find.byKey(const ValueKey('home_topics_follow_bar')),
        );
        expect(barRect.right, lessThanOrEqualTo(width + 0.5),
            reason: 'home bar clipped at $width x$scaler');
      }
    }
  });

  test('new translation keys exist once in all three sections', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Follow center entry',
      'Info bar',
      'Compact badge',
      'Always show when up to date',
      'Show last check time',
      'New updates',
    ];
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[section] as Map<String, dynamic>;
      for (final key in keys) {
        expect(map.containsKey(key), isTrue, reason: '$section missing $key');
        final pattern = RegExp('"${RegExp.escape(key)}"\\s*:');
        final sectionText = jsonEncode(map);
        expect(
          pattern.allMatches(sectionText).length,
          1,
          reason: '$section duplicate $key',
        );
      }
    }
  });
}
