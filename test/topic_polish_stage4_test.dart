import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

final _now = DateTime(2026, 12, 27, 12).millisecondsSinceEpoch;
const _day = 86400000;

TopicWorkItem _w(
  String key, {
  String? title,
  bool fav = false,
  bool history = false,
  bool progress = false,
  int secs = 0,
  int? lastRead,
  int? added,
  TopicReadProgress readProgress = TopicReadProgress.unread,
  int revisit = 0,
  int chunks = 0,
  int? ep,
  int? cc,
  List<String>? members,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: members ?? [key],
  title: title ?? 'Work $key',
  cover: '$key.jpg',
  author: 'Alice',
  inFavorite: fav,
  inHistory: history,
  hasProgress: progress,
  totalReadSeconds: secs,
  lastReadAtMs: lastRead,
  addedAtMs: added,
  canonicalTags: const {'campus', 'daily'},
  readProgress: readProgress,
  revisitCount: revisit,
  sessionChunks: chunks,
  historyEp: ep,
  chapterCount: cc,
  maxSourceTier: 3,
);

TopicAlbum _album(String id, TopicKind kind, {List<TopicWorkItem>? works}) =>
    TopicAlbum(
      id: id,
      title: 'Topic $id',
      kind: kind,
      works:
          works ??
          [
            _w(
              'local@1',
              fav: true,
              history: true,
              progress: true,
              secs: 3600,
              lastRead: _now - _day,
              readProgress: TopicReadProgress.reading,
              ep: 5,
              cc: 12,
            ),
            _w('local@2', fav: true, added: _now),
            _w(
              'local@3',
              history: true,
              secs: 7200,
              lastRead: _now - 40 * _day,
              readProgress: TopicReadProgress.finished,
              ep: 12,
              cc: 12,
            ),
          ],
      favoriteCount: 2,
      inProgressCount: 1,
      totalReadSeconds: 10800,
      lastActivityMs: _now - _day,
    );

TopicSnapshot _snapshot(List<TopicAlbum> custom) => (
  works: [for (final a in custom) ...a.works],
  autoAlbums: const <TopicAlbum>[],
  smartAlbums: const <TopicAlbum>[],
  customAlbums: custom,
  knownKeys: const <String>{},
  aliasLookup: const <String, String>{},
  candidates: const <TopicCandidateComic>[],
);

Map<String, dynamic> _settings(TopicScopeConfig scope) => {
  topicScopeConfigPrefsKey: scope.toJson(),
  customTopicsPrefsKey: [
    const CustomTopicDefinition(
      id: 'custom:mine',
      title: 'Mine',
      mode: CustomTopicMode.curated,
      memberKeys: ['local@1', 'local@2', 'local@3'],
    ).toJson(),
  ],
};

Future<void> _pumpAlbum(
  WidgetTester tester, {
  required TopicRepository repo,
  required TopicAlbum album,
  double width = 800,
  double scaler = 1,
}) async {
  tester.view.physicalSize = Size(width, 1600);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    MaterialApp(
      // Force a fresh State per pump so style/size/scope changes
      // actually re-seed instead of reusing the previous page.
      key: UniqueKey(),
      debugShowCheckedModeBanner: false,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scaler)),
        child: child!,
      ),
      home: TopicHubPage(
        repository: repo,
        initialSnapshot: _snapshot([album]),
        initialAlbumId: album.id,
        onOpenComic: (_) {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<String> _keys(List<TopicWorkItem> works) =>
    works.map((w) => w.workKey).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('sort matrix: smart/recent/dormant/never/revisit/progress/chapter', () {
    final reading = _w(
      'a@reading',
      history: true,
      progress: true,
      secs: 3600,
      lastRead: _now - _day,
      readProgress: TopicReadProgress.reading,
      ep: 5,
      cc: 12,
    );
    final unreadFav = _w('a@unread', fav: true, added: _now);
    expect(
      _keys(
        sortTopicAlbumWorks(
          [unreadFav, reading],
          TopicAlbumSort.smart,
          nowMs: _now,
        ),
      ).first,
      'a@reading',
    );
    expect(topicWorkSmartScore(reading, _now), lessThanOrEqualTo(100));
    final more = reading.copyWith(totalReadSeconds: 7200);
    expect(
      topicWorkSmartScore(more, _now),
      greaterThan(topicWorkSmartScore(reading, _now)),
    );
    // Recent: null sinks.
    expect(
      _keys(
        sortTopicAlbumWorks(
          [_w('a@none'), reading, unreadFav],
          TopicAlbumSort.recentRead,
          nowMs: _now,
        ),
      ).last,
      isNot('a@reading'),
    );
    expect(
      sortTopicAlbumWorks(
        [_w('a@none'), reading],
        TopicAlbumSort.recentRead,
        nowMs: _now,
      ).last.workKey,
      'a@none',
    );
    // Dormant layers: exactly 30d in, 29d out, finished layer 1,
    // never layer 3, no timestamp never dormant.
    final dormant = _w(
      'a@dormant',
      history: true,
      secs: 600,
      lastRead: _now - 30 * _day,
      readProgress: TopicReadProgress.reading,
    );
    final recent29 = _w(
      'a@recent29',
      history: true,
      secs: 600,
      lastRead: _now - 29 * _day,
      readProgress: TopicReadProgress.reading,
    );
    final finished = _w(
      'a@finished',
      history: true,
      secs: 600,
      lastRead: _now - 90 * _day,
      readProgress: TopicReadProgress.finished,
    );
    final never = _w('a@never', fav: true, added: _now);
    final noStamp = _w(
      'a@nostamp',
      history: true,
      secs: 600,
      readProgress: TopicReadProgress.reading,
    );
    expect(isTopicWorkDormant(dormant, _now), isTrue);
    expect(isTopicWorkDormant(recent29, _now), isFalse);
    expect(isTopicWorkDormant(finished, _now), isFalse);
    expect(isTopicWorkDormant(never, _now), isFalse);
    expect(isTopicWorkDormant(noStamp, _now), isFalse);
    expect(
      _keys(
        sortTopicAlbumWorks(
          [never, recent29, finished, dormant],
          TopicAlbumSort.dormant,
          nowMs: _now,
        ),
      ),
      ['a@dormant', 'a@finished', 'a@recent29', 'a@never'],
    );
    // Never-read: favorite/added do not affect the predicate.
    expect(isTopicWorkNeverRead(never), isTrue);
    expect(isTopicWorkNeverRead(reading), isFalse);
    expect(
      _keys(
        sortTopicAlbumWorks(
          [finished, reading, never],
          TopicAlbumSort.neverRead,
          nowMs: _now,
        ),
      ).first,
      'a@never',
    );
    // Revisit fallback to session chunks.
    expect(
      _keys(
        sortTopicAlbumWorks(
          [_w('a@chunk', chunks: 5), _w('a@revisit', revisit: 2)],
          TopicAlbumSort.revisit,
          nowMs: _now,
        ),
      ).first,
      'a@chunk',
    );
    expect(topicWorkRevisitSignal(_w('a@x', revisit: 2, chunks: 9)), 2);
    // Progress: known ratio first, unknown never fabricated,
    // finished sinks.
    final known = _w(
      'a@known',
      history: true,
      progress: true,
      readProgress: TopicReadProgress.reading,
      ep: 9,
      cc: 10,
    );
    final unknown = _w(
      'a@unknown',
      history: true,
      progress: true,
      readProgress: TopicReadProgress.reading,
      ep: 9,
    );
    expect(
      _keys(
        sortTopicAlbumWorks(
          [finished, unknown, known],
          TopicAlbumSort.progress,
          nowMs: _now,
        ),
      ),
      ['a@known', 'a@unknown', 'a@finished'],
    );
    expect(
      _keys(
        sortTopicAlbumWorks(
          [_w('a@none'), _w('a@big', cc: 30), _w('a@small', cc: 3)],
          TopicAlbumSort.chapterCount,
          nowMs: _now,
        ),
      ),
      ['a@big', 'a@small', 'a@none'],
    );
    // Historic three sorts unchanged.
    final hist = [
      _w('a@1', title: 'Beta', fav: true),
      _w(
        'a@2',
        title: 'Alpha',
        history: true,
        progress: true,
        secs: 3600,
        readProgress: TopicReadProgress.reading,
      ),
      _w('a@3', title: 'Gamma', secs: 7200),
    ];
    expect(
      sortTopicAlbumWorks(hist, TopicAlbumSort.recommended).first.workKey,
      'a@2',
    );
    expect(
      sortTopicAlbumWorks(hist, TopicAlbumSort.readingTime).first.workKey,
      'a@3',
    );
    expect(
      sortTopicAlbumWorks(hist, TopicAlbumSort.title).map((w) => w.title),
      ['Alpha', 'Beta', 'Gamma'],
    );
  });

  test('group matrix: conservation, duration/recency/source buckets', () {
    final works = [
      _w(
        'srcA@1',
        history: true,
        progress: true,
        secs: 3600,
        lastRead: _now,
        readProgress: TopicReadProgress.reading,
      ),
      _w('srcB@2', fav: true, added: _now),
      _w(
        'srcA@3',
        history: true,
        secs: 20000,
        lastRead: _now - 100 * _day,
        readProgress: TopicReadProgress.finished,
        members: ['srcA@3', 'srcB@3'],
      ),
      _w('plainkey'),
    ];
    for (final g in TopicAlbumGroupBy.values) {
      final groups = groupTopicAlbumWorks(works, g, nowMs: _now);
      final flat = [for (final b in groups) ...b.works];
      expect(flat.length, works.length, reason: '$g');
      expect(flat.map((w) => w.workKey).toSet().length, works.length);
    }
    // Duration boundaries.
    const bounds = [
      0,
      1,
      599,
      600,
      1799,
      1800,
      3599,
      3600,
      7199,
      7200,
      17999,
      18000,
    ];
    const expected = [
      'dur:none',
      'dur:<10m',
      'dur:<10m',
      'dur:10m-30m',
      'dur:10m-30m',
      'dur:30m-1h',
      'dur:30m-1h',
      'dur:1h-2h',
      'dur:1h-2h',
      'dur:2h-5h',
      'dur:2h-5h',
      'dur:5h+',
    ];
    for (var i = 0; i < bounds.length; i++) {
      final groups = groupTopicAlbumWorks(
        [_w('a@$i', secs: bounds[i])],
        TopicAlbumGroupBy.readDuration,
        nowMs: _now,
      );
      expect(groups.single.id, expected[i], reason: '${bounds[i]}');
    }
    // Recency calendar buckets + null/0.
    String recency(int? ms) => groupTopicAlbumWorks(
      [_w('a@r', lastRead: ms)],
      TopicAlbumGroupBy.recency,
      nowMs: _now,
    ).single.id;
    expect(recency(_now), 'recency:today');
    expect(recency(_now + _day), 'recency:today');
    expect(recency(_now - _day), 'recency:yesterday');
    expect(recency(_now - 6 * _day), 'recency:2-6d');
    expect(recency(_now - 7 * _day), 'recency:7-29d');
    expect(recency(_now - 30 * _day), 'recency:30-89d');
    expect(recency(_now - 90 * _day), 'recency:older');
    expect(recency(null), 'recency:none');
    expect(recency(0), 'recency:none');
    // Source single/multi/unknown, multi+unknown sink.
    final sourceGroups = groupTopicAlbumWorks(
      works,
      TopicAlbumGroupBy.source,
      nowMs: _now,
    );
    expect(sourceGroups.map((g) => g.id), [
      'source:srcA',
      'source:srcB',
      'source:__multi__',
      'source:__unknown__',
    ]);
  });

  test('config roundtrip, sanitize timeline, auto-adapt resolution', () {
    const scope = TopicScopeConfig(
      albumWorkCardStyle: TopicHubCardStyle.timeline,
      albumWorkGroupBy: TopicAlbumGroupBy.progress,
      albumWorkDefaultSort: TopicAlbumSort.dormant,
      albumShowCoverBadges: false,
      albumAutoAdaptByTopic: true,
    );
    final parsed = TopicScopeConfig.fromJson(scope.toJson());
    expect(parsed.albumWorkCardStyle, TopicHubCardStyle.timeline);
    expect(parsed.albumWorkGroupBy, TopicAlbumGroupBy.progress);
    expect(parsed.albumWorkDefaultSort, TopicAlbumSort.dormant);
    expect(parsed.albumShowCoverBadges, isFalse);
    expect(parsed.albumAutoAdaptByTopic, isTrue);
    final fallback = TopicScopeConfig.fromJson({
      'albumWorkGroupBy': 'nope',
      'albumWorkDefaultSort': 'nope',
    });
    expect(fallback.albumWorkGroupBy, TopicAlbumGroupBy.none);
    expect(fallback.albumWorkDefaultSort, TopicAlbumSort.recommended);
    expect(fallback.albumShowCoverBadges, isTrue);
    expect(fallback.albumAutoAdaptByTopic, isTrue);
    expect(
      sanitizeAlbumWorkCardStyle(TopicHubCardStyle.timeline),
      TopicHubCardStyle.timeline,
    );
    expect(
      sanitizeAlbumWorkCardStyle(TopicHubCardStyle.bannerStrip),
      TopicHubCardStyle.grid,
    );
    // Auto off: global verbatim.
    final off = resolveAlbumWorkViewDefaults(
      scope.copyWith(albumAutoAdaptByTopic: false),
      _album('auto:smart:recent-7d', TopicKind.smart),
    );
    expect(off.isAuto, isFalse);
    expect(off.style, TopicHubCardStyle.timeline);
    expect(off.sort, TopicAlbumSort.dormant);
    // Auto on mappings.
    final recent = resolveAlbumWorkViewDefaults(
      scope,
      _album('auto:smart:recent-7d', TopicKind.smart),
    );
    expect(recent.style, TopicHubCardStyle.timeline);
    expect(recent.sort, TopicAlbumSort.recentRead);
    expect(recent.isAuto, isTrue);
    expect(
      resolveAlbumWorkViewDefaults(
        scope,
        _album('auto:smart:frequent', TopicKind.smart),
      ).sort,
      TopicAlbumSort.revisit,
    );
    expect(
      resolveAlbumWorkViewDefaults(
        scope,
        _album('auto:smart:progress-unread', TopicKind.smart),
      ).groupBy,
      TopicAlbumGroupBy.source,
    );
    final bigTag = _album(
      'tag:campus',
      TopicKind.tag,
      works: [for (var i = 0; i < 20; i++) _w('a@$i')],
    );
    final big = resolveAlbumWorkViewDefaults(scope, bigTag);
    expect(big.sort, TopicAlbumSort.smart);
    expect(big.groupBy, TopicAlbumGroupBy.progress);
    expect(
      resolveAlbumWorkViewDefaults(
        scope,
        _album('auto:author:alice', TopicKind.author),
      ).style,
      TopicHubCardStyle.grid,
    );
  });

  testWidgets('album styles/sizes/widths zero overflow, no backdrop', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final album = _album('custom:mine', TopicKind.custom);
    for (final style in [
      TopicHubCardStyle.grid,
      TopicHubCardStyle.detailedList,
      TopicHubCardStyle.compactList,
      TopicHubCardStyle.timeline,
    ]) {
      for (final size in TopicHubCardSize.values) {
        final repo = TopicRepository(
          settings: _settings(
            TopicScopeConfig(
              albumWorkCardStyle: style,
              albumWorkCardSize: size,
            ),
          ),
          onSave: () {},
        );
        await _pumpAlbum(tester, repo: repo, album: album, width: 360);
        expect(tester.takeException(), isNull, reason: '$style $size');
        expect(find.byType(BackdropFilter), findsNothing);
        expect(
          find.byKey(const ValueKey('topic_work_local@1')),
          findsOneWidget,
        );
      }
      for (final width in [200.0, 360.0, 720.0, 1100.0]) {
        for (final scaler in [1.0, 1.3]) {
          final repo = TopicRepository(
            settings: _settings(TopicScopeConfig(albumWorkCardStyle: style)),
            onSave: () {},
          );
          await _pumpAlbum(
            tester,
            repo: repo,
            album: album,
            width: width,
            scaler: scaler,
          );
          expect(
            tester.takeException(),
            isNull,
            reason: '$style $width $scaler',
          );
          expect(find.byType(BackdropFilter), findsNothing);
        }
      }
    }
  });

  testWidgets('cover badge no overlap; compactList skips capsule', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final album = _album('custom:mine', TopicKind.custom);
    var repo = TopicRepository(
      settings: _settings(
        const TopicScopeConfig(
          albumWorkCardStyle: TopicHubCardStyle.grid,
          albumWorkCardSize: TopicHubCardSize.compact,
        ),
      ),
      onSave: () {},
    );
    await _pumpAlbum(tester, repo: repo, album: album, width: 360, scaler: 1.3);
    final badge = find.byKey(const ValueKey('topic_work_cover_badge_local@1'));
    final pin = find.byKey(const ValueKey('topic_pin_cover_local@1'));
    // T-1: pin hidden in normal browsing, shown in cover edit mode.
    expect(pin, findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('topic_cover_edit_mode_toggle')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(pin, findsOneWidget);
    expect(badge, findsOneWidget);
    expect(tester.getRect(badge).overlaps(tester.getRect(pin)), isFalse);
    expect(tester.takeException(), isNull);
    repo = TopicRepository(
      settings: _settings(
        const TopicScopeConfig(
          albumWorkCardStyle: TopicHubCardStyle.compactList,
          albumWorkCardSize: TopicHubCardSize.compact,
        ),
      ),
      onSave: () {},
    );
    await _pumpAlbum(tester, repo: repo, album: album, width: 200, scaler: 1.3);
    expect(badge, findsNothing);
    if (pin.evaluate().isEmpty) {
      await tester.tap(
        find.byKey(const ValueKey('topic_cover_edit_mode_toggle')),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
    }
    final remove = find.byKey(const ValueKey('topic_work_remove_local@1'));
    expect(pin, findsOneWidget);
    expect(remove, findsOneWidget);
    expect(tester.getRect(pin).overlaps(tester.getRect(remove)), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('honest progress bar only with known chapter count', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    const scope = TopicScopeConfig(
      albumWorkCardStyle: TopicHubCardStyle.detailedList,
    );
    var repo = TopicRepository(settings: _settings(scope), onSave: () {});
    await _pumpAlbum(
      tester,
      repo: repo,
      album: _album('custom:mine', TopicKind.custom),
      width: 360,
    );
    expect(find.byType(LinearProgressIndicator), findsWidgets);
    final unknown = _album(
      'custom:mine',
      TopicKind.custom,
      works: [
        _w(
          'local@1',
          history: true,
          progress: true,
          readProgress: TopicReadProgress.reading,
          ep: 5,
        ),
      ],
    );
    repo = TopicRepository(settings: _settings(scope), onSave: () {});
    await _pumpAlbum(tester, repo: repo, album: unknown, width: 360);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('grouping headers collapse/expand, dialog save once', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    var saves = 0;
    final repo = TopicRepository(
      settings: _settings(
        const TopicScopeConfig(albumWorkGroupBy: TopicAlbumGroupBy.progress),
      ),
      onSave: () => saves++,
    );
    final album = _album('custom:mine', TopicKind.custom);
    await _pumpAlbum(tester, repo: repo, album: album, width: 720);
    // Switch to All perspective so reading, unread, and finished groups all appear.
    await tester.tap(find.byKey(const ValueKey('topic_album_perspective_all')));
    await tester.pumpAndSettle();
    saves = 0;
    for (final id in [
      'progress:reading',
      'progress:unread',
      'progress:finished',
    ]) {
      expect(
        find.byKey(ValueKey('topic_group_header_progress_$id')),
        findsOneWidget,
        reason: id,
      );
    }
    expect(find.byKey(const ValueKey('topic_work_local@1')), findsOneWidget);
    await tester.tap(
      find.byKey(
        const ValueKey('topic_group_header_progress_progress:reading'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_work_local@1')), findsNothing);
    await tester.tap(
      find.byKey(
        const ValueKey('topic_group_header_progress_progress:reading'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_work_local@1')), findsOneWidget);
    // Layout dialog: switch to timeline, save once; repeat zero.
    await tester.tap(find.byKey(const ValueKey('topic_album_layout_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_work_style_timeline')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_work_layout_done')));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(repo.loadScope().albumWorkCardStyle, TopicHubCardStyle.timeline);
    await tester.tap(find.byKey(const ValueKey('topic_album_layout_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_work_layout_done')));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('discover portal pinned strip visible and opens album', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    TopicAlbum alb(String id, TopicKind kind, int seed) => TopicAlbum(
      id: id,
      title: 'Topic $id',
      kind: kind,
      works: [
        _w('local@$seed-a', history: true, lastRead: _now - seed * 1000),
        _w('local@$seed-b', history: true, lastRead: _now - seed * 2000),
      ],
      favoriteCount: 1,
      totalReadSeconds: 3600,
      lastActivityMs: _now,
    );
    final custom = [
      for (var i = 0; i < 3; i++) alb('custom:c$i', TopicKind.custom, i + 1),
    ];
    final tag = [
      for (var i = 0; i < 4; i++) alb('tag:t$i', TopicKind.tag, 10 + i),
    ];
    final author = [
      for (var i = 0; i < 3; i++)
        alb('auto:author:a$i', TopicKind.author, 20 + i),
    ];
    final smart = [
      alb('auto:smart:progress-reading', TopicKind.smart, 30),
      alb('auto:smart:recent-7d', TopicKind.smart, 31),
      alb('auto:smart:frequent', TopicKind.smart, 32),
    ];
    final works = <String, TopicWorkItem>{};
    for (final a in [...custom, ...tag, ...author, ...smart]) {
      for (final w in a.works) {
        works[w.workKey] = w;
      }
    }
    final snapshot = (
      works: works.values.toList(),
      autoAlbums: [...tag, ...author],
      smartAlbums: smart,
      customAlbums: custom,
      knownKeys: works.keys.toSet(),
      aliasLookup: const <String, String>{},
      candidates: const <TopicCandidateComic>[],
    );
    final repo = TopicRepository(settings: {}, onSave: () {});
    repo.saveScope(
      const TopicScopeConfig(
        pinnedTopicIds: ['custom:c0', 'custom:c1', 'tag:t0'],
      ),
    );
    tester.view.physicalSize = const Size(1100, 1600);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: TopicHubPage(
          repository: repo,
          snapshotLoader: (_) => snapshot,
          onOpenComic: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_portal_section_pinned')),
      findsOneWidget,
    );
    for (final id in ['custom:c0', 'custom:c1', 'tag:t0']) {
      expect(find.byKey(ValueKey('topic_portal_pinned_$id')), findsOneWidget);
    }
    // Hero pinned badge removed (Visual-3): pinned topics live in
    // their own section below Author.
    expect(
      find.byKey(const ValueKey('topic_portal_hero_pinned_custom:c0')),
      findsNothing,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('topic_portal_pinned_custom:c1')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_portal_pinned_custom:c1')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Topic custom:c1'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  test('translation new keys exactly three zones, no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Pinned topics',
      'Pinned',
      'Show cover badges',
      'Auto adapt by topic',
      'Group by',
      'Default sort',
      'Smart',
      'Recent read',
      'Dormant',
      'Never read',
      'Revisits',
      'Progress',
      'Chapter count',
      'No grouping',
      'By progress',
      'By reading duration',
      'By recency',
      'By source',
      'By favorite',
      'Yesterday',
      'No read date',
      'Multiple sources',
      'Unknown source',
      'Less than 10 minutes',
      '10-30 minutes',
      '30 minutes-1 hour',
      '1-2 hours',
      '2-5 hours',
      '5+ hours',
      'No reading time',
      '2-6 days ago',
      '7-29 days ago',
      '30-89 days ago',
      'Earlier',
    ];
    for (final key in keys) {
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
      for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
        expect((decoded[zone] as Map).containsKey(key), isTrue);
      }
    }
  });
}
