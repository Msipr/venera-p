import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

final _now = DateTime.now().millisecondsSinceEpoch;
const _day = 86400000;

TopicWorkItem _work(String key, {int secs = 0, int? lastMs}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: '',
  inFavorite: true,
  inHistory: secs > 0,
  hasProgress: secs > 0,
  totalReadSeconds: secs,
  lastReadAtMs: lastMs,
  readProgress: secs > 0 ? TopicReadProgress.reading : TopicReadProgress.unread,
);

TopicAlbum _album(
  String id, {
  int works = 1,
  int secs = 0,
  int? lastMs,
  String source = 'src',
  TopicKind kind = TopicKind.author,
  bool pinned = false,
  bool fav = true,
}) => TopicAlbum(
  id: id,
  title: 'Topic $id',
  kind: kind,
  works: [
    for (var i = 0; i < works; i++)
      _work('$source@$id-$i', secs: secs, lastMs: lastMs),
  ],
  favoriteCount: fav ? works : 0,
  inProgressCount: secs > 0 ? works : 0,
  totalReadSeconds: secs * works,
  lastActivityMs: lastMs,
  isPinned: pinned,
);

List<TopicAlbum> _authors() => [
  for (var i = 0; i < 6; i++)
    _album('feat$i', works: 10, secs: 2000, lastMs: _now - _day),
  _album('big25', works: 25),
  for (var i = 0; i < 5; i++)
    _album('std$i', works: 5, secs: 1000, lastMs: _now - _day),
  for (var i = 0; i < 4; i++)
    _album('small$i', works: 2, secs: 1800, lastMs: _now - _day),
  for (var i = 0; i < 10; i++) _album('tail$i', fav: false),
];

TopicSnapshot _snapshot(List<TopicAlbum> author) {
  final works = <String, TopicWorkItem>{};
  for (final a in author) {
    for (final w in a.works) {
      works[w.workKey] = w;
    }
  }
  return (
    works: works.values.toList(),
    autoAlbums: author,
    smartAlbums: const <TopicAlbum>[],
    customAlbums: const <TopicAlbum>[],
    knownKeys: works.keys.toSet(),
    aliasLookup: const {},
    candidates: const [],
  );
}

TopicRepository _repo({void Function()? onSave, TopicScopeConfig? scope}) =>
    TopicRepository(
      settings: {
        topicScopeConfigPrefsKey: (scope ?? const TopicScopeConfig()).toJson(),
      },
      onSave: onSave,
    );

Future<void> _pump(
  WidgetTester tester, {
  required TopicRepository repo,
  double width = 360,
  double scaler = 1,
}) async {
  tester.view.physicalSize = Size(width, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  await tester.pumpWidget(
    MaterialApp(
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
        initialSnapshot: _snapshot(_authors()),
        onOpenComic: (_) {},
        discoverySeedOverride: 424242,
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('topic_nav_author')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('topic_nav_author')));
  await tester.pumpAndSettle();
}

Future<void> _scrollUntil(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 30 && finder.evaluate().isEmpty; i++) {
    await tester.drag(
      find.byKey(const ValueKey('topic_grouped_list')),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();
  }
}

void _clean(WidgetTester tester) {
  expect(tester.takeException(), isNull);
  final blur = 'Backdrop' 'Filter';
  expect(
    find.byWidgetPredicate((w) => w.runtimeType.toString() == blur),
    findsNothing,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('config roundtrip, legacy and invalid fallback', () {
    const config = TopicScopeConfig(
      smartPriority: TopicSmartPriority.largeVolume,
      groupFeaturedAsSeparateTier: false,
      mergeSmallTopicsInGrouping: false,
      hubGroupingMode: TopicHubGroupingMode.byReadTime,
      hubGroupingModeByNav: {'nav:tag': TopicHubGroupingMode.byWorkCount},
    );
    final restored = TopicScopeConfig.fromJson(
      jsonDecode(jsonEncode(config.toJson())),
    );
    expect(restored.smartPriority, TopicSmartPriority.largeVolume);
    expect(restored.groupFeaturedAsSeparateTier, isFalse);
    expect(restored.mergeSmallTopicsInGrouping, isFalse);
    expect(restored.hubGroupingMode, TopicHubGroupingMode.byReadTime);
    expect(
      restored.hubGroupingModeByNav['nav:tag'],
      TopicHubGroupingMode.byWorkCount,
    );
    final legacy = TopicScopeConfig.fromJson({});
    expect(legacy.smartPriority, TopicSmartPriority.balanced);
    expect(legacy.groupFeaturedAsSeparateTier, isTrue);
    expect(legacy.mergeSmallTopicsInGrouping, isTrue);
    final invalid = TopicScopeConfig.fromJson({
      'smartPriority': 'bogus',
      'hubGroupingMode': 'bogus',
    });
    expect(invalid.smartPriority, TopicSmartPriority.balanced);
    expect(invalid.hubGroupingMode, TopicHubGroupingMode.smart);
    for (final mode in TopicHubGroupingMode.values) {
      expect(TopicHubGroupingMode.fromString(mode.toValue()), mode);
    }
  });

  test('anti-inversion order and featured merge', () {
    for (final priority in [
      TopicSmartPriority.balanced,
      TopicSmartPriority.largeVolume,
    ]) {
      final plan = buildTopicHubGroupingPlan(
        albums: _authors(),
        totalTabAlbumCount: 26,
        mode: TopicHubGroupingMode.smart,
        nowMs: _now,
        smartPriority: priority,
      );
      expect(
        plan.sections.map((s) => s.id).toList(),
        ['tier:featured', 'tier:standard', 'tier:compact', 'tier:long_tail'],
      );
      final beforeCompact = [
        for (final section in plan.sections.take(2)) ...section.albums,
      ];
      expect(beforeCompact.map((a) => a.id), contains('big25'));
      final all = [for (final s in plan.sections) ...s.albums];
      expect(all.map((a) => a.id).toSet().length, all.length);
      expect(all.length, 26);
    }
    final merged = buildTopicHubGroupingPlan(
      albums: _authors(),
      totalTabAlbumCount: 26,
      mode: TopicHubGroupingMode.smart,
      nowMs: _now,
      groupFeaturedAsSeparateTier: false,
    );
    expect(merged.sections.map((s) => s.id), isNot(contains('tier:featured')));
    expect(merged.sections.first.id, 'tier:standard');
    expect(merged.sections.first.albums.first.id, startsWith('feat'));
  });

  test('manual buckets exact boundaries and empty skip', () {
    TopicHubGroupingPlan plan(TopicHubGroupingMode mode, List<TopicAlbum> a) =>
        buildTopicHubGroupingPlan(
          albums: a,
          totalTabAlbumCount: a.length,
          mode: mode,
          nowMs: _now,
        );
    final rt = plan(TopicHubGroupingMode.byReadTime, [
      _album('long', secs: 10800),
      _album('medium', secs: 1800),
      _album('light', secs: 1),
      _album('unread'),
    ]);
    expect(rt.sections.map((s) => s.id), [
      'rt:long',
      'rt:medium',
      'rt:light',
      'rt:unread',
    ]);
    final wc = plan(TopicHubGroupingMode.byWorkCount, [
      _album('large', works: 20),
      _album('medium', works: 5),
      _album('small', works: 2),
      _album('single'),
    ]);
    expect(wc.sections.map((s) => s.id), [
      'wc:large',
      'wc:medium',
      'wc:small',
      'wc:single',
    ]);
    final ra = plan(TopicHubGroupingMode.byRecentActivity, [
      _album('week', secs: 1, lastMs: _now - 7 * _day),
      _album('month', secs: 1, lastMs: _now - 30 * _day),
      _album('earlier', secs: 1, lastMs: _now - 31 * _day),
      _album('none'),
    ]);
    expect(ra.sections.map((s) => s.id), [
      'ra:week',
      'ra:month',
      'ra:earlier',
      'ra:none',
    ]);
    final only = plan(TopicHubGroupingMode.byWorkCount, [_album('one')]);
    expect(only.sections.map((s) => s.id), ['wc:single']);
    // Hub sort dimensions.
    final sorted = sortTopicHubAlbums(
      [_album('a', works: 2, secs: 9000), _album('b', works: 9)],
      TopicHubAlbumSort.workCount,
      nowMs: _now,
    );
    expect(sorted.first.id, 'b');
  });

  testWidgets('tune dialog persists, no-change does not save', (tester) async {
    var saves = 0;
    final repo = _repo(onSave: () => saves++);
    await _pump(tester, repo: repo);
    expect(find.byKey(const ValueKey('topic_group_tune_button')), findsOne);
    await tester.ensureVisible(
      find.byKey(const ValueKey('topic_group_tune_button')),
    );
    await tester.tap(find.byKey(const ValueKey('topic_group_tune_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_group_tune_apply')));
    await tester.pumpAndSettle();
    expect(saves, 0);
    await tester.tap(find.byKey(const ValueKey('topic_group_tune_button')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_group_priority_largeVolume')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_group_separate_featured_switch')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_group_tune_apply')));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(repo.loadScope().smartPriority, TopicSmartPriority.largeVolume);
    expect(repo.loadScope().groupFeaturedAsSeparateTier, isFalse);
    _clean(tester);
  });

  testWidgets('merged small topics and member opens album', (tester) async {
    await _pump(tester, repo: _repo());
    final merged = find.byWidgetPredicate((w) {
      final k = w.key;
      return k is ValueKey<String> && k.value.startsWith('topic_merged_group_');
    });
    await _scrollUntil(tester, merged);
    expect(merged, findsWidgets);
    await tester.ensureVisible(merged.first);
    await tester.pumpAndSettle();
    final member = find.byWidgetPredicate((w) {
      final k = w.key;
      return k is ValueKey<String> && k.value.startsWith('topic_merged_member_');
    });
    expect(member, findsWidgets);
    await tester.ensureVisible(member.first);
    await tester.pumpAndSettle();
    await tester.tap(member.first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Topic small'), findsWidgets);
    _clean(tester);
  });

  testWidgets('merge off single compact has no wide black area', (
    tester,
  ) async {
    await _pump(
      tester,
      repo: _repo(
        scope: const TopicScopeConfig(
          mergeSmallTopicsInGrouping: false,
          hubGroupingMode: TopicHubGroupingMode.byWorkCount,
        ),
      ),
    );
    final card = find.byKey(const ValueKey('topic_album_tail0'));
    await _scrollUntil(tester, card);
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    expect(card, findsOne);
    final size = tester.getSize(card);
    expect(size.width, greaterThan(300));
    expect(size.height, lessThan(130));
    _clean(tester);
  });

  testWidgets('width matrix grouped modes clean', (tester) async {
    for (final width in [200.0, 360.0, 600.0, 1100.0]) {
      for (final scaler in [1.0, 1.3]) {
        await _pump(tester, repo: _repo(), width: width, scaler: scaler);
        expect(find.byKey(const ValueKey('topic_grouped_list')), findsOne);
        _clean(tester);
      }
    }
  });

  test('translation keys in three zones', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final data = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'By reading time',
      'By work count',
      'By recent activity',
      'Smart priority',
      'High engagement',
      'Large volume',
      'Recent activity',
      'Separate featured topics',
      'Merge small topics',
      'Long read',
      'Medium read',
      'Light read',
      'Large topics',
      'Medium topics',
      'Small topics',
      'Single-work topics',
      'Last 30 days',
      'Work count',
      'Engagement',
      'Sort topics',
    ];
    for (final key in keys) {
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
      for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
        expect((data[zone] as Map).containsKey(key), isTrue, reason: key);
      }
    }
  });
}
