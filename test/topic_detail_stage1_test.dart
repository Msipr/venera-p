import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(
  int i, {
  TopicReadProgress progress = TopicReadProgress.unread,
  double? rating,
  int comments = 0,
}) => TopicWorkItem(
  workKey: 'local@$i',
  memberKeys: ['local@$i'],
  title: 'Work $i With A Long Title',
  cover: 'cover$i.jpg',
  author: 'Alice',
  inFavorite: i.isEven,
  inHistory: progress != TopicReadProgress.unread,
  hasProgress: progress == TopicReadProgress.reading,
  totalReadSeconds: progress == TopicReadProgress.unread ? 0 : 1800,
  lastReadAtMs: DateTime(2026, 12, 20).millisecondsSinceEpoch,
  canonicalTags: const {'campus', 'daily'},
  readProgress: progress,
  revisitCount: i % 3,
  historyEp: 5,
  chapterCount: 12,
  commentCount: comments,
  ratedCount: rating == null ? 0 : 1,
  userRating: rating,
);

TopicAlbum _album(String id, TopicKind kind, List<TopicWorkItem> works) =>
    TopicAlbum(
      id: id,
      title: id,
      kind: kind,
      works: works,
      favoriteCount: works.where((w) => w.inFavorite).length,
      inProgressCount: works.where((w) => w.hasProgress).length,
      totalReadSeconds: works.fold(0, (a, w) => a + w.totalReadSeconds),
    );

TopicSnapshot _snapshot(List<TopicAlbum> albums) => (
  works: [for (final a in albums) ...a.works],
  autoAlbums: const <TopicAlbum>[],
  smartAlbums: const <TopicAlbum>[],
  customAlbums: albums,
  knownKeys: const <String>{},
  aliasLookup: const <String, String>{},
  candidates: const <TopicCandidateComic>[],
);

Future<void> _pump(
  WidgetTester tester, {
  required TopicRepository repo,
  required List<TopicAlbum> albums,
  required String albumId,
  double width = 800,
  double scaler = 1,
}) async {
  tester.view.physicalSize = Size(width, 1600);
  tester.view.devicePixelRatio = 1;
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
        initialSnapshot: _snapshot(albums),
        initialAlbumId: albumId,
        onOpenComic: (_) {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('override json, sentinel, prune cap', () {
    const o = TopicAlbumViewOverride(
      style: TopicHubCardStyle.timeline,
      showHeaderBanner: false,
      updatedAtMs: 7,
    );
    expect(TopicAlbumViewOverride.fromJson(o.toJson()), o);
    final bad = TopicAlbumViewOverride.fromJson({
      'style': 'nope',
      'size': 'large',
      'sort': 'bogus',
      'showStatsPanel': true,
    })!;
    expect(bad.style, isNull);
    expect(bad.size, TopicHubCardSize.large);
    expect(bad.sort, isNull);
    expect(bad.showStatsPanel, isTrue);
    expect(o.copyWith(style: null).style, isNull);
    expect(o.copyWith().style, TopicHubCardStyle.timeline);
    final map = {
      for (var i = 0; i < 205; i++)
        'a$i': TopicAlbumViewOverride(
          style: TopicHubCardStyle.grid,
          updatedAtMs: i,
        ),
      'empty': const TopicAlbumViewOverride(updatedAtMs: 999),
    };
    final pruned = pruneAlbumViewOverrides(map);
    expect(pruned.length, 200);
    expect(pruned.containsKey('a0'), isFalse);
    expect(pruned.containsKey('a204'), isTrue);
    expect(pruned.containsKey('empty'), isFalse);
  });

  test('three-layer resolve and auto default true', () {
    expect(const TopicScopeConfig().albumAutoAdaptByTopic, isTrue);
    expect(TopicScopeConfig.fromJson({}).albumAutoAdaptByTopic, isTrue);
    expect(
      TopicScopeConfig.fromJson({
        'albumAutoAdaptByTopic': false,
      }).albumAutoAdaptByTopic,
      isFalse,
    );
    final large = _album('auto:tag:x', TopicKind.tag, [
      for (var i = 0; i < 20; i++) _work(i),
    ]);
    final auto = resolveAlbumWorkViewDefaults(const TopicScopeConfig(), large);
    expect(auto.isAuto, isTrue);
    expect(auto.showHeaderBanner, isFalse);
    expect(auto.showStatsPanel, isFalse);
    expect(auto.style, TopicHubCardStyle.detailedList);
    final scope = const TopicScopeConfig().copyWith(
      albumViewById: {
        large.id: const TopicAlbumViewOverride(
          style: TopicHubCardStyle.grid,
          showHeaderBanner: false,
          showStatsPanel: false,
        ),
      },
    );
    final over = resolveAlbumWorkViewDefaults(scope, large);
    expect(over.isOverridden, isTrue);
    expect(over.style, TopicHubCardStyle.grid);
    expect(over.showHeaderBanner, isFalse);
    expect(over.showStatsPanel, isFalse);
    // Untouched fields still inherit auto.
    expect(over.sort, TopicAlbumSort.smart);
    expect(over.groupBy, TopicAlbumGroupBy.progress);
    final smart = _album('auto:smart:frequent', TopicKind.smart, [_work(1)]);
    expect(
      resolveAlbumWorkViewDefaults(
        const TopicScopeConfig(),
        smart,
      ).showHeaderBanner,
      isFalse,
    );
    // Scope json round-trip preserves override.
    final parsed = TopicScopeConfig.fromJson(scope.toJson());
    expect(parsed.albumViewById[large.id]?.style, TopicHubCardStyle.grid);
  });

  testWidgets('per-topic override isolation and reset', (tester) async {
    var saves = 0;
    final settings = <String, dynamic>{
      topicScopeConfigPrefsKey: const TopicScopeConfig().toJson(),
    };
    final repo = TopicRepository(settings: settings, onSave: () => saves++);
    final a = _album('custom:a', TopicKind.custom, [_work(1), _work(2)]);
    final b = _album('custom:b', TopicKind.custom, [_work(3), _work(4)]);
    await _pump(tester, repo: repo, albums: [a, b], albumId: a.id);
    await tester.tap(find.byKey(const ValueKey('topic_album_layout_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_work_scope_current')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_work_style_timeline')));
    final statsSwitch = find.byKey(
      const ValueKey('topic_work_show_stats_panel'),
    );
    await tester.ensureVisible(statsSwitch);
    await tester.pumpAndSettle();
    await tester.tap(statsSwitch);
    await tester.pump();
    expect(saves, 0);
    await tester.tap(find.byKey(const ValueKey('topic_work_layout_done')));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(
      repo.loadScope().albumViewById[a.id]?.style,
      TopicHubCardStyle.timeline,
    );
    expect(repo.loadScope().albumViewById[a.id]?.showStatsPanel, isTrue);
    expect(repo.loadScope().albumWorkCardStyle, TopicHubCardStyle.grid);
    expect(
      find.byKey(const ValueKey('topic_album_stats_panel')),
      findsOneWidget,
    );

    // Topic B untouched.
    await _pump(tester, repo: repo, albums: [a, b], albumId: b.id);
    expect(find.byKey(const ValueKey('topic_album_stats_panel')), findsNothing);
    expect(repo.loadScope().albumViewById.containsKey(b.id), isFalse);

    // Reset A.
    await _pump(tester, repo: repo, albums: [a, b], albumId: a.id);
    await tester.tap(find.byKey(const ValueKey('topic_album_layout_menu')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_work_override_reset')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('topic_work_override_reset')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_work_layout_done')));
    await tester.pumpAndSettle();
    expect(repo.loadScope().albumViewById.containsKey(a.id), isFalse);
    expect(find.byKey(const ValueKey('topic_album_stats_panel')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('large album auto banner and real stats, matrix', (tester) async {
    final works = [
      for (var i = 0; i < 40; i++)
        _work(
          i,
          progress: i < 10
              ? TopicReadProgress.reading
              : i < 30
              ? TopicReadProgress.finished
              : TopicReadProgress.unread,
          rating: i < 4 ? 4.5 : null,
          comments: i < 2 ? 3 : 0,
        ),
    ];
    final album = _album('auto:tag:campus', TopicKind.tag, works);
    final settings = <String, dynamic>{
      topicScopeConfigPrefsKey: const TopicScopeConfig(
        albumShowHeaderBanner: true,
        albumShowStatsPanel: true,
      ).toJson(),
    };
    final repo = TopicRepository(settings: settings, onSave: () {});
    for (final width in [200.0, 360.0, 720.0, 1100.0]) {
      for (final scaler in [1.0, 1.3]) {
        await _pump(
          tester,
          repo: repo,
          albums: [album],
          albumId: album.id,
          width: width,
          scaler: scaler,
        );
        expect(
          find.byKey(const ValueKey('topic_album_header_banner')),
          findsOneWidget,
          reason: 'w=$width s=$scaler',
        );
        expect(
          find.byKey(const ValueKey('topic_album_stats_panel')),
          findsOneWidget,
        );
        expect(find.byType(BackdropFilter), findsNothing);
        expect(tester.takeException(), isNull, reason: 'w=$width s=$scaler');
      }
    }
    await _pump(
      tester,
      repo: repo,
      albums: [album],
      albumId: album.id,
      width: 1100,
    );
    expect(find.textContaining('40 works'), findsWidgets);
    expect(find.textContaining('★4.5'), findsWidgets);
    expect(find.textContaining('6 comments'), findsWidgets);
    expect(find.text(formatTopicAlbumStats(album)), findsNothing);
    final banner = find.byKey(const ValueKey('topic_album_header_banner'));
    final before = tester.getTopLeft(banner).dy;
    await tester.drag(find.byType(ListView).first, const Offset(0, -500));
    await tester.pumpAndSettle();
    // Scrolled away or moved up with the list.
    if (banner.evaluate().isNotEmpty) {
      expect(tester.getTopLeft(banner).dy, lessThan(before));
    }
    expect(tester.takeException(), isNull);
  });

  test('translation keys exactly three sections', () {
    final raw = File('assets/translation.json').readAsStringSync();
    for (final key in [
      'This topic',
      'Overridden for this topic',
      'Auto-adapted for this topic',
      'Using global defaults',
      'Show header banner',
      'Show stats panel',
      'Topic statistics',
    ]) {
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
    }
  });
}
