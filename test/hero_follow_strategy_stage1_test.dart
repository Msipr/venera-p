import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/history.dart';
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
final _comedy = TopicAlbum(
  id: 'custom:comedy',
  title: 'Comedy',
  kind: TopicKind.custom,
  works: [_w1],
);
final _love = TopicAlbum(
  id: 'custom:love',
  title: 'Love',
  kind: TopicKind.custom,
  works: [_w2],
);

TopicSnapshot _snapshot() => (
  works: [_w1, _w2],
  autoAlbums: const [],
  smartAlbums: const [],
  customAlbums: [_comedy, _love],
  knownKeys: {'eh@1', 'eh@2'},
  aliasLookup: const {},
  candidates: const [],
);

List<FollowChapterEntry> _chapters(int from, int to) => [
  for (var i = from; i <= to; i++)
    FollowChapterEntry(id: 'c$i', title: 'Ch $i'),
];

History _hist(String id, String title, String cover) => History.fromMap({
  'type': 'eh'.hashCode,
  'time': 1000,
  'title': title,
  'subtitle': '',
  'cover': cover,
  'ep': 1,
  'page': 1,
  'id': id,
  'readEpisode': <String>[],
  'max_page': 20,
});

class _Harness {
  late Directory dir;
  late FollowUpdateStore store;
  late TopicRepository repo;
  late String coverPath;

  TopicFollowConfig config({
    TopicFollowHeroMode mode = TopicFollowHeroMode.takeover,
    TopicFollowReminderFrequency frequency =
        TopicFollowReminderFrequency.unlimited,
    int maxPerDay = 2,
    int intervalDays = 3,
  }) => TopicFollowConfig(
    followedTopicIds: const ['custom:comedy', 'custom:love'],
    homeHeroMode: mode,
    homeHeroMultiMode: FollowHeroMultiMode.perComic,
    homeHeroReminderFrequency: frequency,
    homeHeroReminderMaxPerDay: maxPerDay,
    homeHeroReminderIntervalDays: intervalDays,
    enableDailyTimeCheck: false,
    entryCooldownMinutes: 1440,
  );

  void init() {
    dir = Directory.systemTemp.createTempSync('hero_follow_');
    coverPath = '${dir.path}/cover.png';
    File(coverPath).writeAsBytesSync(
      Uint8List.fromList(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=',
        ),
      ),
    );
    store = FollowUpdateStore.forTesting(dbPath: '${dir.path}/fu.db');
    for (final id in ['1', '2']) {
      store.recordObservation(
        sourceKey: 'eh',
        comicId: id,
        title: id == '1' ? 'One' : 'Two',
        cover: coverPath,
        chapters: _chapters(1, 100),
        nowMs: 1000,
      );
      store.recordObservation(
        sourceKey: 'eh',
        comicId: id,
        title: id == '1' ? 'One' : 'Two',
        cover: coverPath,
        chapters: _chapters(1, 103),
        nowMs: id == '1' ? 3000 : 2000,
      );
    }
    repo = TopicRepository(settings: {}, onSave: () {});
    repo.saveFollowLastRunAtMs(DateTime.now().millisecondsSinceEpoch);
  }

  FollowUpdateScheduler scheduler() => FollowUpdateScheduler(
    store: store,
    maxRetries: 0,
    retryDelay: Duration.zero,
    fetcher: (source, id) async =>
        FollowFetchedDetails(title: 'T$id', chapters: _chapters(1, 103)),
  );

  Future<void> pumpHome(
    WidgetTester tester, {
    required TopicFollowConfig follow,
    Size size = const Size(600, 1400),
    double scaler = 1,
    LauncherHeroCarouselTiming timing = LauncherHeroCarouselTiming.auto,
    bool visible = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final histories = [
      _hist('1', 'One', coverPath),
      _hist('2', 'Two', coverPath),
      _hist('3', 'Three', coverPath),
    ];
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scaler)),
          child: child!,
        ),
        home: Scaffold(
          body: TickerMode(
            enabled: visible,
            child: SingleChildScrollView(
              child: LauncherHomePage.coreReadingForTesting(
                config: LauncherHomeConfig(
                  heroSource: LauncherHeroSource.randomHistory,
                  heroCarouselAuto: true,
                  heroCarouselIntervalSec: 5,
                  heroCarouselTiming: timing,
                  heroCarouselCount: 5,
                  heroKenBurns: true,
                  heroMultiCover: true,
                  heroMultiCoverCount: 2,
                  heroHeightTier: HeroHeightTier.large,
                ),
                lastHistory: histories.first,
                recentHistories: histories,
                allHistories: histories,
                randomSeed: 7,
                topicSnapshot: _snapshot(),
                topicScope: TopicScopeConfig(followConfig: follow),
                followUpdateStore: store,
                followUpdateScheduler: scheduler(),
                topicRepository: repo,
                readEpisodesLoader: () => const {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  void dispose() {
    store.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}

Future<void> _cleanup(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 20));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('config modes, legacy compat, clamps, round-trip', () {
    const base = TopicFollowConfig();
    expect(base.effectiveHeroMode, TopicFollowHeroMode.takeover);
    expect(
      const TopicFollowConfig(homeHeroTakeover: false).effectiveHeroMode,
      TopicFollowHeroMode.badgeOnly,
    );
    expect(
      TopicFollowConfig.fromJson({'homeHeroTakeover': false}).effectiveHeroMode,
      TopicFollowHeroMode.badgeOnly,
    );
    expect(
      TopicFollowConfig.fromJson({
        'homeHeroMode': 'bogus',
        'homeHeroReminderFrequency': 'bogus',
      }).effectiveHeroMode,
      TopicFollowHeroMode.takeover,
    );
    final c = base.copyWith(
      homeHeroMode: TopicFollowHeroMode.integrate,
      homeHeroReminderFrequency: TopicFollowReminderFrequency.dailyLimit,
      homeHeroReminderMaxPerDay: 99,
      homeHeroReminderIntervalDays: 0,
      homeHeroNewUpdateBypassesCooldown: false,
    );
    expect(c.homeHeroReminderMaxPerDay, 20);
    expect(c.homeHeroReminderIntervalDays, 1);
    expect(TopicFollowConfig.fromJson(c.toJson()), c);
    expect(
      c.copyWith(homeHeroMode: TopicFollowHeroMode.badgeOnly).homeHeroTakeover,
      isFalse,
    );
    expect(
      c
          .copyWith(homeHeroMode: TopicFollowHeroMode.badgeOnly)
          .copyWith(homeHeroTakeover: true)
          .effectiveHeroMode,
      TopicFollowHeroMode.takeover,
    );
  });

  test('reminder store isolation and frequency rules', () {
    final h = _Harness()..init();
    addTearDown(h.dispose);
    final day1 = DateTime(2026, 1, 2, 10).millisecondsSinceEpoch;
    final day2 = DateTime(2026, 1, 3, 10).millisecondsSinceEpoch;
    h.store.recordHeroReminderInteraction(
      targetKey: 'topic:custom:comedy',
      fingerprint: 'a',
      nowMs: day1,
    );
    const cfg = TopicFollowConfig();
    expect(
      h.store.isHeroReminderEligible(
        targetKey: 'topic:custom:comedy',
        fingerprint: 'a',
        config: cfg,
        nowMs: day1,
      ),
      isFalse,
    );
    // Isolation: love untouched.
    expect(
      h.store.isHeroReminderEligible(
        targetKey: 'topic:custom:love',
        fingerprint: 'a',
        config: cfg,
        nowMs: day1,
      ),
      isTrue,
    );
    // 2B bypass on/off.
    expect(
      h.store.isHeroReminderEligible(
        targetKey: 'topic:custom:comedy',
        fingerprint: 'b',
        config: cfg,
        nowMs: day1,
      ),
      isTrue,
    );
    final strict = cfg.copyWith(
      homeHeroReminderFrequency: TopicFollowReminderFrequency.everyNDays,
      homeHeroReminderIntervalDays: 3,
      homeHeroNewUpdateBypassesCooldown: false,
    );
    expect(
      h.store.isHeroReminderEligible(
        targetKey: 'topic:custom:comedy',
        fingerprint: 'b',
        config: strict,
        nowMs: day2,
      ),
      isFalse,
    );
    expect(
      h.store.isHeroReminderEligible(
        targetKey: 'topic:custom:comedy',
        fingerprint: 'b',
        config: strict,
        nowMs: day1 + 3 * 86400000,
      ),
      isTrue,
    );
    // Daily limit + cross-day reset.
    final daily = cfg.copyWith(
      homeHeroReminderFrequency: TopicFollowReminderFrequency.dailyLimit,
      homeHeroReminderMaxPerDay: 2,
    );
    h.store.recordHeroReminderShown(
      targetKey: 'work:eh@9',
      fingerprint: 'x',
      nowMs: day1,
    );
    h.store.recordHeroReminderShown(
      targetKey: 'work:eh@9',
      fingerprint: 'x',
      nowMs: day1 + 1000,
    );
    expect(h.store.getHeroReminderState('work:eh@9')!.dayShownCount, 2);
    expect(
      h.store.isHeroReminderEligible(
        targetKey: 'work:eh@9',
        fingerprint: 'x',
        config: daily,
        nowMs: day1 + 2000,
      ),
      isFalse,
    );
    expect(
      h.store.isHeroReminderEligible(
        targetKey: 'work:eh@9',
        fingerprint: 'x',
        config: daily,
        nowMs: day2,
      ),
      isTrue,
    );
    h.store.recordHeroReminderShown(
      targetKey: 'work:eh@9',
      fingerprint: 'x',
      nowMs: day2,
    );
    expect(h.store.getHeroReminderState('work:eh@9')!.dayShownCount, 1);
  });

  testWidgets('takeover exit restores multi-cover, 1A capsule remains', (
    tester,
  ) async {
    final h = _Harness()..init();
    addTearDown(h.dispose);
    await h.pumpHome(tester, follow: h.config());
    // Static takeover first (split card), no multi band.
    expect(
      find.byKey(const ValueKey('core_reading_split_info_card')),
      findsWidgets,
    );
    expect(find.byType(MultiCoverKenBurns), findsNothing);
    expect(
      find.byKey(const ValueKey('home_topics_follow_badge')),
      findsOneWidget,
    );
    // Manual switch ends only this target, hands back this visit.
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      h.store.getHeroReminderState('topic:custom:comedy')!.lastAckFingerprint,
      isNotEmpty,
    );
    expect(h.store.getHeroReminderState('topic:custom:love'), isNull);
    // Normal multi-cover restored and enabled.
    final band = find.byType(MultiCoverKenBurns);
    expect(band, findsOneWidget);
    expect(tester.widget<MultiCoverKenBurns>(band).enabled, isTrue);
    // Remaining unseen still highlighted on shelf header.
    expect(
      find.byKey(const ValueKey('home_topics_follow_badge')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('home_topics_follow_badge_dot')),
      findsOneWidget,
    );
    // New visit: love still eligible, comedy acked/filtered.
    await h.pumpHome(tester, follow: h.config());
    expect(find.text('Love'), findsWidgets);
    expect(
      h.store.isHeroReminderEligible(
        targetKey: 'topic:custom:love',
        fingerprint: 'whatever',
        config: h.config(),
        nowMs: DateTime.now().millisecondsSinceEpoch,
      ),
      isTrue,
    );
    await _cleanup(tester);
  });

  testWidgets('integrate static card advances on fallback clock', (
    tester,
  ) async {
    final h = _Harness()..init();
    addTearDown(h.dispose);
    await h.pumpHome(
      tester,
      follow: h.config(mode: TopicFollowHeroMode.integrate),
    );
    final before = tester
        .widget<Text>(find.byKey(const ValueKey('core_reading_position')))
        .data;
    await tester.pump(const Duration(seconds: 16));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final after = tester
        .widget<Text>(find.byKey(const ValueKey('core_reading_position')))
        .data;
    expect(after, isNot(before));
    // HeroFollowFix-1 P1-3: integrate records shown (not ack).
    final shownState = h.store.getHeroReminderState('topic:custom:comedy');
    expect(shownState, isNotNull);
    expect(shownState!.dayShownCount, 1);
    expect(shownState.lastAckFingerprint, isEmpty);
    await _cleanup(tester);
  });

  testWidgets('badgeOnly injects no takeover card', (tester) async {
    final h = _Harness()..init();
    addTearDown(h.dispose);
    await h.pumpHome(
      tester,
      follow: h.config(mode: TopicFollowHeroMode.badgeOnly),
    );
    expect(
      find.byKey(const ValueKey('core_reading_split_info_card')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('home_topics_follow_badge')),
      findsOneWidget,
    );
    await _cleanup(tester);
  });

  testWidgets('settings dialog strategy and frequency persist', (tester) async {
    TopicFollowConfig? result;
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                opened = true;
                result = await showTopicFollowSettingsDialog(
                  context,
                  initial: const TopicFollowConfig(
                    followedTopicIds: ['custom:comedy'],
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    Future<void> tapKey(String key) async {
      final f = find.byKey(ValueKey(key));
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tapKey('topic_follow_hero_mode_integrate');
    await tapKey('topic_follow_freq_dailyLimit');
    await tapKey('topic_follow_freq_daily_value_3');
    await tapKey('topic_follow_new_update_bypass_switch');
    await tapKey('topic_follow_cfg_save');
    expect(result, isNotNull);
    expect(result!.effectiveHeroMode, TopicFollowHeroMode.integrate);
    expect(
      result!.homeHeroReminderFrequency,
      TopicFollowReminderFrequency.dailyLimit,
    );
    expect(result!.homeHeroReminderMaxPerDay, 3);
    expect(result!.homeHeroNewUpdateBypassesCooldown, isFalse);
  });

  testWidgets('width matrix no overflow', (tester) async {
    final h = _Harness()..init();
    addTearDown(h.dispose);
    for (final width in [200.0, 360.0, 600.0, 1100.0]) {
      for (final scaler in [1.0, 1.3]) {
        await h.pumpHome(
          tester,
          follow: h.config(),
          size: Size(width, 1200),
          scaler: scaler,
        );
        expect(tester.takeException(), isNull, reason: '$width x$scaler');
        expect(
          find.byWidgetPredicate(
            (w) =>
                w.runtimeType.toString() ==
                'Backdrop'
                    'Filter',
          ),
          findsNothing,
        );
      }
    }
    await _cleanup(tester);
  });

  test('translation keys present in three locales', () {
    final text = File('assets/translation.json').readAsStringSync();
    for (final key in [
      'Core Reading follow display',
      'Temporary takeover',
      'Integrate into Core Reading',
      'Badge only',
      'Reminder frequency',
      'No frequency limit',
      'Daily maximum',
      'Every few days',
      'Maximum reminders per day',
      'Reminder interval (days)',
      'Remind immediately on new updates',
    ]) {
      expect('"$key":'.allMatches(text).length, 3, reason: key);
    }
  });

  testWidgets('P1-1 takeover holds; integrate single clock driver', (
    tester,
  ) async {
    final h = _Harness()..init();
    addTearDown(h.dispose);
    await h.pumpHome(tester, follow: h.config());
    expect(find.text('Comedy'), findsWidgets);
    final pos = tester
        .widget<Text>(find.byKey(const ValueKey('core_reading_position')))
        .data;
    await tester.pump(const Duration(seconds: 30));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Comedy'), findsWidgets);
    expect(
      find.byKey(const ValueKey('core_reading_split_info_card')),
      findsWidgets,
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('core_reading_position')))
          .data,
      pos,
    );
    // Integrate: fixed clock advances exactly one step per interval.
    await h.pumpHome(
      tester,
      follow: h.config(mode: TopicFollowHeroMode.integrate),
    );
    final before = tester
        .widget<Text>(find.byKey(const ValueKey('core_reading_position')))
        .data;
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 100));
    final after = tester
        .widget<Text>(find.byKey(const ValueKey('core_reading_position')))
        .data;
    expect(before, '1/5');
    expect(after, '2/5');
    await _cleanup(tester);
  });

  testWidgets('P1-2 shown item does not self-hide on rebuild', (tester) async {
    final h = _Harness()..init();
    addTearDown(h.dispose);
    final follow = h.config(
      frequency: TopicFollowReminderFrequency.dailyLimit,
      maxPerDay: 1,
    );
    await h.pumpHome(tester, follow: follow);
    expect(find.text('Comedy'), findsWidgets);
    expect(
      h.store.getHeroReminderState('topic:custom:comedy')!.dayShownCount,
      1,
    );
    // Parent rebuilds: exempt this visit, no self-disappear.
    await h.pumpHome(tester, follow: follow);
    await h.pumpHome(tester, follow: follow);
    expect(find.text('Comedy'), findsWidgets);
    expect(
      h.store.getHeroReminderState('topic:custom:comedy')!.dayShownCount,
      1,
    );
    // everyNDays ignore-cooldown unit check; ack still wins.
    final every = h.config(
      frequency: TopicFollowReminderFrequency.everyNDays,
      intervalDays: 3,
    );
    final state = h.store.getHeroReminderState('topic:custom:comedy')!;
    final now = DateTime.now().millisecondsSinceEpoch;
    expect(
      h.store.isHeroReminderEligible(
        targetKey: 'topic:custom:comedy',
        fingerprint: state.lastShownFingerprint,
        config: every,
        nowMs: now,
      ),
      isFalse,
    );
    expect(
      h.store.isHeroReminderEligible(
        targetKey: 'topic:custom:comedy',
        fingerprint: state.lastShownFingerprint,
        config: every,
        nowMs: now,
        ignoreFrequencyCooldown: true,
      ),
      isTrue,
    );
    // Interaction ack exits immediately despite exemption.
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(MultiCoverKenBurns), findsOneWidget);
    expect(
      h.store.isHeroReminderEligible(
        targetKey: 'topic:custom:comedy',
        fingerprint: state.lastShownFingerprint,
        config: every,
        nowMs: now,
        ignoreFrequencyCooldown: true,
      ),
      isFalse,
    );
    await _cleanup(tester);
  });

  testWidgets('P1-3 integrate shown recorded and suppresses next visit', (
    tester,
  ) async {
    final h = _Harness()..init();
    addTearDown(h.dispose);
    final follow = h.config(
      mode: TopicFollowHeroMode.integrate,
      frequency: TopicFollowReminderFrequency.dailyLimit,
      maxPerDay: 1,
    );
    await h.pumpHome(tester, follow: follow);
    expect(find.text('Comedy'), findsWidgets);
    final state = h.store.getHeroReminderState('topic:custom:comedy');
    expect(state, isNotNull);
    expect(state!.dayShownCount, 1);
    expect(state.lastAckFingerprint, isEmpty);
    // Fresh visit (new State): comedy suppressed, love first.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
    await h.pumpHome(tester, follow: follow);
    expect(find.text('Love'), findsWidgets);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('core_reading_position')))
          .data,
      '1/4',
    );
    await _cleanup(tester);
  });

  testWidgets('P2-7 leaving and returning resets visit state', (tester) async {
    final h = _Harness()..init();
    addTearDown(h.dispose);
    await h.pumpHome(tester, follow: h.config());
    expect(find.text('Comedy'), findsWidgets);
    await tester.tap(find.byIcon(Icons.chevron_right).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(MultiCoverKenBurns), findsOneWidget);
    // Leave (TickerMode off) and return: consumed/shown reset,
    // remaining love target takes over on the new visit.
    await h.pumpHome(tester, follow: h.config(), visible: false);
    await tester.pump(const Duration(milliseconds: 100));
    await h.pumpHome(tester, follow: h.config(), visible: true);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Love'), findsWidgets);
    expect(
      find.byKey(const ValueKey('core_reading_split_info_card')),
      findsWidgets,
    );
    await _cleanup(tester);
  });

  test('P2-8 eligibility filter before maxItems truncation', () {
    final h = _Harness()..init();
    addTearDown(h.dispose);
    final works = [
      for (var i = 1; i <= 7; i++)
        TopicWorkItem(
          workKey: 'eh@$i',
          memberKeys: ['eh@$i'],
          title: 'W$i',
          historyEp: 1,
          chapterCount: 10,
        ),
    ];
    final albums = [
      for (var i = 1; i <= 7; i++)
        TopicAlbum(
          id: 'custom:t$i',
          title: 'T$i',
          kind: TopicKind.custom,
          works: [works[i - 1]],
        ),
    ];
    final TopicSnapshot snapshot = (
      works: works,
      autoAlbums: const <TopicAlbum>[],
      smartAlbums: const <TopicAlbum>[],
      customAlbums: albums,
      knownKeys: {for (var i = 1; i <= 7; i++) 'eh@$i'},
      aliasLookup: const <String, String>{},
      candidates: const [],
    );
    final scope = TopicScopeConfig(
      followConfig: TopicFollowConfig(
        followedTopicIds: [for (var i = 1; i <= 7; i++) 'custom:t$i'],
        homeHeroMultiMode: FollowHeroMultiMode.perComic,
        catchUpReminderEnabled: true,
        homeHeroIncludeCatchUp: true,
      ),
    );
    FollowUpdateEvent event(int i) => FollowUpdateEvent(
      id: i,
      sourceKey: 'eh',
      comicId: '$i',
      title: 'W$i',
      newChapters: [FollowChapterEntry(id: 'c9', title: 'Ch 9')],
      newChapterCount: 10,
      detectedAtMs: 10000 - i,
      hasNewChapters: true,
    );
    String fp(int i) => '$i|${10000 - i}|10|';
    final now = DateTime.now().millisecondsSinceEpoch;
    for (var i = 1; i <= 5; i++) {
      h.store.recordHeroReminderInteraction(
        targetKey: 'topic:custom:t$i',
        fingerprint: fp(i),
        nowMs: now,
      );
    }
    // 6th update backfills past 5 acked.
    final items = buildFollowHeroTakeoverItems(
      snapshot: snapshot,
      scope: scope,
      unseenEvents: [for (var i = 1; i <= 6; i++) event(i)],
      workSnapshots: const [],
      readEpisodesByWorkKey: const {},
      maxItems: 5,
      reminderStore: h.store,
      nowMs: now,
    );
    expect(items.map((d) => d.id), contains('6'));
    // 5 acked updates + 1 catch-up (work 7, no event).
    final items2 = buildFollowHeroTakeoverItems(
      snapshot: snapshot,
      scope: scope,
      unseenEvents: [for (var i = 1; i <= 5; i++) event(i)],
      workSnapshots: [
        FollowWorkSnapshot(
          sourceKey: 'eh',
          comicId: '7',
          title: 'W7',
          chapters: _chapters(1, 10),
        ),
      ],
      readEpisodesByWorkKey: const {
        'eh@7': {'c1'},
      },
      maxItems: 5,
      reminderStore: h.store,
      nowMs: now,
    );
    expect(items2, isNotEmpty);
    expect(items2.map((d) => d.id), contains('7'));
  });
}
