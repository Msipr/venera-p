import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

const _now = 1800000000000;
const _day = 86400000;

TopicWorkItem _work(
  String key, {
  int secs = 3600,
  int? ep = 5,
  int? page = 8,
  int? chapters = 12,
  TopicReadProgress progress = TopicReadProgress.reading,
  int revisits = 0,
  int sessionChunks = 0,
  double? rating,
  int comments = 0,
  String? cover,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: cover ?? '$key.jpg',
  author: 'Alice',
  inFavorite: true,
  inHistory: true,
  hasProgress: true,
  totalReadSeconds: secs,
  lastReadAtMs: _now - _day,
  canonicalTags: const {'campus', 'daily'},
  readProgress: progress,
  revisitCount: revisits,
  historyEp: ep,
  historyPage: page,
  historyMaxPage: 20,
  chapterCount: chapters,
  sessionChunks: sessionChunks,
  commentCount: comments,
  ratedCount: rating == null ? 0 : 1,
  userRating: rating,
);

TopicAlbum _album(String id, String title, TopicKind kind, int seed) =>
    TopicAlbum(
      id: id,
      title: title,
      kind: kind,
      works: [for (var i = 0; i < 6; i++) _work('local@$seed-$i')],
      favoriteCount: 6,
      inProgressCount: 6,
      totalReadSeconds: 21600,
      lastActivityMs: _now - _day,
    );

TopicSnapshot _snapshot() {
  final custom = [
    for (var i = 0; i < 5; i++)
      _album('custom:c$i', 'Custom $i', TopicKind.custom, i),
  ];
  final tag = [
    for (var i = 0; i < 5; i++)
      _album('tag:t$i', 'Tag Topic $i', TopicKind.tag, 10 + i),
  ];
  final author = [
    for (var i = 0; i < 4; i++)
      _album('auto:author:a$i', 'Author $i', TopicKind.author, 20 + i),
  ];
  final smart = [
    _album('auto:smart:progress-reading', 'In progress', TopicKind.smart, 30),
    _album('auto:smart:progress-finished', 'Finished', TopicKind.smart, 31),
    _album('auto:smart:progress-unread', 'Unread', TopicKind.smart, 32),
    _album('auto:smart:recent-7d', 'Last 7 days', TopicKind.smart, 33),
    _album('auto:smart:last-week', 'Last week', TopicKind.smart, 34),
    _album('auto:smart:frequent', 'Frequently revisited', TopicKind.smart, 35),
    _album('auto:smart:high-rated', 'High rated', TopicKind.smart, 36),
    _album(
      'auto:smart:recent-commented',
      'Recently commented',
      TopicKind.smart,
      37,
    ),
    _album('auto:smart:most-commented', 'Most commented', TopicKind.smart, 38),
    _album('auto:smart:month-2027-01', '2027-01', TopicKind.smart, 39),
  ];
  final works = <String, TopicWorkItem>{};
  for (final a in [...custom, ...tag, ...author, ...smart]) {
    for (final w in a.works) {
      works[w.workKey] = w;
    }
  }
  return (
    works: works.values.toList(),
    autoAlbums: [...tag, ...author],
    smartAlbums: smart,
    customAlbums: custom,
    knownKeys: works.keys.toSet(),
    aliasLookup: const {},
    candidates: const [],
  );
}

Future<void> _pump(
  WidgetTester tester, {
  required TopicRepository repo,
  double width = 1100,
  double height = 1600,
  double scaler = 1,
  String? navKey,
  TopicSnapshot? snapshot,
  String? initialAlbumId,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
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
        initialSnapshot: snapshot ?? _snapshot(),
        initialAlbumId: initialAlbumId,
        onOpenComic: (_) {},
        discoverySeedOverride: 424242,
        daily7dOverride: const [
          (dateLabel: '2027-01-09', seconds: 600, workCount: 1),
          (dateLabel: '2027-01-10', seconds: 1200, workCount: 2),
          (dateLabel: '2027-01-11', seconds: 0, workCount: 0),
          (dateLabel: '2027-01-12', seconds: 3600, workCount: 3),
          (dateLabel: '2027-01-13', seconds: 1800, workCount: 2),
          (dateLabel: '2027-01-14', seconds: 900, workCount: 1),
          (dateLabel: '2027-01-15', seconds: 5400, workCount: 4),
        ],
        smartPeriodSecondsOverride: const {
          'auto:smart:recent-7d': 13500,
          'auto:smart:last-week': 7200,
          'auto:smart:month-2027-01': 36000,
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (navKey != null) {
    await tester.ensureVisible(find.byKey(ValueKey(navKey)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(navKey)));
    await tester.pumpAndSettle();
  }
}

void _expectNoDuplicateKeys(WidgetTester tester, Finder scope) {
  final keys = <String>[];
  for (final element
      in find
          .descendant(of: scope, matching: find.byWidgetPredicate((_) => true))
          .evaluate()) {
    final key = element.widget.key;
    if (key is ValueKey<String>) keys.add(key.value);
  }
  expect(keys.toSet().length, keys.length, reason: 'duplicate keys: $keys');
  final blurName =
      'Backdrop'
      'Filter';
  expect(
    find.byWidgetPredicate((w) => w.runtimeType.toString() == blurName),
    findsNothing,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('sectionStyleById json, unknown dropped, overlay sanitized', () {
    const scope = TopicScopeConfig(
      sectionStyleById: {
        'discover:hot': TopicHubCardStyle.verticalSliceStrip,
        'smart:picks': TopicHubCardStyle.asymmetricMosaic,
      },
    );
    final parsed = TopicScopeConfig.fromJson(scope.toJson());
    expect(parsed.sectionStyleById, scope.sectionStyleById);
    expect(scope.copyWith().sectionStyleById, scope.sectionStyleById);

    final dirty = TopicScopeConfig.fromJson({
      'sectionStyleById': {
        'discover:hot': 'overlayPoster',
        'smart:picks': 'nope',
        '': 'grid',
        '  ': 'grid',
        'discover:gallery': 'bannerStrip',
      },
    });
    expect(dirty.sectionStyleById, {
      'discover:hot': TopicHubCardStyle.detailedList,
      'discover:gallery': TopicHubCardStyle.bannerStrip,
    });
    // copyWith / toJson also sanitize and drop empty keys.
    final copied = const TopicScopeConfig().copyWith(
      sectionStyleById: const {
        'x': TopicHubCardStyle.overlayCropped,
        '': TopicHubCardStyle.grid,
      },
    );
    expect(copied.sectionStyleById, {'x': TopicHubCardStyle.detailedList});
    expect(copied.toJson()['sectionStyleById'], {'x': 'detailedList'});
  });

  test('denoise defaults, explicit false, override three-layer', () {
    expect(const TopicScopeConfig().albumDenoiseShallowProgress, isTrue);
    expect(TopicScopeConfig.fromJson({}).albumDenoiseShallowProgress, isTrue);
    expect(
      TopicScopeConfig.fromJson({
        'albumDenoiseShallowProgress': false,
      }).albumDenoiseShallowProgress,
      isFalse,
    );
    final album = _album('custom:x', 'X', TopicKind.custom, 99);
    expect(
      resolveAlbumWorkViewDefaults(
        const TopicScopeConfig(),
        album,
      ).denoiseShallowProgress,
      isTrue,
    );
    final scope = const TopicScopeConfig(albumDenoiseShallowProgress: false)
        .copyWith(
          albumViewById: const {
            'custom:x': TopicAlbumViewOverride(denoiseShallowProgress: true),
          },
        );
    expect(
      resolveAlbumWorkViewDefaults(scope, album).denoiseShallowProgress,
      isTrue,
    );
    // Override json / sentinel / empty.
    const o = TopicAlbumViewOverride(denoiseShallowProgress: false);
    expect(o.isEmpty, isFalse);
    expect(TopicAlbumViewOverride.fromJson(o.toJson()), o);
    expect(o.copyWith(denoiseShallowProgress: null).isEmpty, isTrue);
    expect(o.copyWith().denoiseShallowProgress, isFalse);
    final roundTrip = TopicScopeConfig.fromJson(scope.toJson());
    expect(roundTrip.albumViewById['custom:x']?.denoiseShallowProgress, isTrue);
    expect(roundTrip.albumDenoiseShallowProgress, isFalse);
  });

  test('isShallowReadWork boundaries', () {
    TopicWorkItem w({
      int secs = 25,
      int? ep = 1,
      int? page = 1,
      int? chapters = 12,
      TopicReadProgress progress = TopicReadProgress.reading,
      int revisits = 0,
      int chunks = 0,
      double? rating,
      int comments = 0,
    }) => _work(
      's@x',
      secs: secs,
      ep: ep,
      page: page,
      chapters: chapters,
      progress: progress,
      revisits: revisits,
      sessionChunks: chunks,
      rating: rating,
      comments: comments,
    );
    expect(isShallowReadWork(w()), isTrue);
    expect(isShallowReadWork(w(ep: null, page: null, chapters: null)), isTrue);
    expect(isShallowReadWork(w(secs: 59)), isTrue);
    expect(isShallowReadWork(w(secs: 60)), isFalse);
    expect(isShallowReadWork(w(secs: 0)), isFalse);
    expect(isShallowReadWork(w(ep: 2)), isFalse);
    expect(isShallowReadWork(w(page: 2)), isFalse);
    expect(isShallowReadWork(w(chapters: 1)), isFalse);
    expect(isShallowReadWork(w(progress: TopicReadProgress.finished)), isFalse);
    expect(isShallowReadWork(w(rating: 4)), isFalse);
    expect(isShallowReadWork(w(comments: 1)), isFalse);
    expect(isShallowReadWork(w(revisits: 2)), isFalse);
    expect(isShallowReadWork(w(chunks: 2)), isFalse);
  });

  test('option A pure functions keep exact duration, hide Ep only', () {
    final album = _album('custom:x', 'X', TopicKind.custom, 98);
    final shallow = _work('s@1', secs: 25, ep: 1, page: 1, chapters: 12);
    // Default (denoise off) unchanged.
    expect(
      formatTopicWorkCoverBadge(shallow, album: album, compact: true),
      'Ep 1/12',
    );
    expect(
      buildTopicWorkMetaLines(
        shallow,
        album: album,
        mode: TopicWorkMetaMode.showAll,
        size: TopicHubCardSize.standard,
      ).join(' · '),
      contains('Ep 1/12'),
    );
    // Denoise on: badge falls back to short duration, meta keeps
    // the exact-to-second duration, neither shows Ep 1/12.
    expect(
      formatTopicWorkCoverBadge(
        shallow,
        album: album,
        compact: true,
        denoiseShallow: true,
      ),
      '25s',
    );
    expect(
      formatTopicWorkCoverBadge(shallow, album: album, denoiseShallow: true),
      '25 秒',
    );
    final lines = buildTopicWorkMetaLines(
      shallow,
      album: album,
      mode: TopicWorkMetaMode.showAll,
      size: TopicHubCardSize.standard,
      denoiseShallow: true,
    ).join(' · ');
    expect(lines, isNot(contains('Ep 1/12')));
    expect(lines, contains('25 秒'));
    // Deep work unaffected.
    final deep = _work('s@2', secs: 1800, ep: 5, page: 8, chapters: 12);
    expect(
      formatTopicWorkCoverBadge(deep, album: album, denoiseShallow: true),
      'Ep 5/12',
    );
  });

  testWidgets('album denoise widget + dialog toggle restores, one save', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    var saves = 0;
    const scope = TopicScopeConfig(
      albumWorkCardStyle: TopicHubCardStyle.detailedList,
      albumAutoAdaptByTopic: false,
    );
    final repo = TopicRepository(
      settings: {topicScopeConfigPrefsKey: scope.toJson()},
      onSave: () => saves++,
    );
    final shallow = _work(
      's@shallow',
      secs: 25,
      ep: 1,
      page: 1,
      chapters: 12,
      cover: '',
    );
    final deep = _work(
      's@deep',
      secs: 1800,
      ep: 5,
      page: 8,
      chapters: 12,
      cover: '',
    );
    final album = TopicAlbum(
      id: 'custom:denoise',
      title: 'Denoise',
      kind: TopicKind.custom,
      works: [shallow, deep],
      favoriteCount: 2,
      inProgressCount: 2,
      totalReadSeconds: 1825,
    );
    final snapshot = (
      works: [shallow, deep],
      autoAlbums: const <TopicAlbum>[],
      smartAlbums: const <TopicAlbum>[],
      customAlbums: [album],
      knownKeys: const {'s@shallow', 's@deep'},
      aliasLookup: const <String, String>{},
      candidates: const <TopicCandidateComic>[],
    );
    await _pump(
      tester,
      repo: repo,
      snapshot: snapshot,
      initialAlbumId: album.id,
      width: 800,
    );
    // Switch to All perspective so the 25s shallow work is shown alongside deep.
    await tester.tap(find.byKey(const ValueKey('topic_album_perspective_all')));
    await tester.pumpAndSettle();
    saves = 0;
    expect(find.textContaining('Ep 1/12'), findsNothing);
    expect(find.textContaining('25 秒'), findsWidgets);
    expect(find.textContaining('Ep 5/12'), findsWidgets);
    // Only the deep work shows the thin progress bar.
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const ValueKey('topic_album_layout_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_work_scope_current')));
    await tester.pump();
    final toggle = find.byKey(const ValueKey('topic_work_denoise_shallow'));
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    // Live preview restores shallow progress before any save.
    expect(saves, 0);
    expect(find.textContaining('Ep 1/12'), findsWidgets);
    expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('topic_work_layout_done')));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(
      repo.loadScope().albumViewById[album.id]?.denoiseShallowProgress,
      isFalse,
    );
    expect(repo.loadScope().albumDenoiseShallowProgress, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('portal hot section style sheet, write counts, restore', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    var saves = 0;
    final repo = TopicRepository(
      settings: {topicScopeConfigPrefsKey: const TopicScopeConfig().toJson()},
      onSave: () => saves++,
    );
    await _pump(tester, repo: repo, width: 400, height: 320, scaler: 1.3);
    final button = find.byKey(
      const ValueKey('topic_section_style_discover:hot'),
    );
    await tester.scrollUntilVisible(
      button,
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('topic_discover_portal')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_section_style_sheet')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    final option = find.byKey(
      const ValueKey('topic_section_style_opt_verticalSliceStrip'),
    );
    await tester.ensureVisible(option);
    await tester.pumpAndSettle();
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(
      repo.loadScope().sectionStyleById['discover:hot'],
      TopicHubCardStyle.verticalSliceStrip,
    );
    expect(
      repo.loadScope().hubCardStyle,
      const TopicScopeConfig().hubCardStyle,
    );
    expect(tester.takeException(), isNull);

    // Re-selecting the same style writes nothing.
    await tester.scrollUntilVisible(
      button,
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('topic_discover_portal')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.ensureVisible(option);
    await tester.pumpAndSettle();
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(saves, 1);

    // Follow default clears the key with exactly one more save.
    await tester.scrollUntilVisible(
      button,
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('topic_discover_portal')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_section_style_opt_default')),
    );
    await tester.pumpAndSettle();
    expect(saves, 2);
    expect(repo.loadScope().sectionStyleById, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('smart dimensions/picks section styles across widths', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    for (final width in [200.0, 360.0, 600.0, 1100.0]) {
      for (final scaler in [1.0, 1.3]) {
        final dashRepo = TopicRepository(
          settings: {
            topicScopeConfigPrefsKey: const TopicScopeConfig(
              smartViewMode: TopicSmartViewMode.dashboard,
              sectionStyleById: {
                'smart:dimensions': TopicHubCardStyle.magazineSlanted,
              },
            ).toJson(),
          },
          onSave: () {},
        );
        await _pump(
          tester,
          repo: dashRepo,
          width: width,
          scaler: scaler,
          navKey: 'topic_nav_smart',
        );
        final dimensions = find.byKey(
          const ValueKey('topic_smart_dashboard_dimensions'),
        );
        await tester.ensureVisible(dimensions);
        await tester.pumpAndSettle();
        expect(dimensions, findsOneWidget);
        expect(
          find.byKey(const ValueKey('topic_section_style_smart:dimensions')),
          findsOneWidget,
        );
        _expectNoDuplicateKeys(tester, dimensions);
        expect(tester.takeException(), isNull);

        final pickRepo = TopicRepository(
          settings: {
            topicScopeConfigPrefsKey: const TopicScopeConfig(
              smartViewMode: TopicSmartViewMode.workbench,
              sectionStyleById: {
                'smart:picks': TopicHubCardStyle.asymmetricMosaic,
              },
            ).toJson(),
          },
          onSave: () {},
        );
        await _pump(
          tester,
          repo: pickRepo,
          width: width,
          scaler: scaler,
          navKey: 'topic_nav_smart',
        );
        final picks = find.byKey(const ValueKey('topic_smart_picks'));
        await tester.ensureVisible(picks);
        await tester.pumpAndSettle();
        expect(picks, findsOneWidget);
        expect(
          find.byKey(const ValueKey('topic_section_style_smart:picks')),
          findsOneWidget,
        );
        _expectNoDuplicateKeys(tester, picks);
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('coverTrack badge denoise + global scope persistence', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    var saves = 0;
    const scope = TopicScopeConfig(
      albumWorkCardStyle: TopicHubCardStyle.detailedList,
      albumAutoAdaptByTopic: false,
      albumShowHeaderBanner: true,
      albumHeaderStyle: TopicAlbumHeaderStyle.coverTrack,
    );
    final repo = TopicRepository(
      settings: {topicScopeConfigPrefsKey: scope.toJson()},
      onSave: () => saves++,
    );
    final shallow = _work(
      's@shallow',
      secs: 25,
      ep: 1,
      page: 1,
      chapters: 12,
      cover: '',
    );
    final deep = _work(
      's@deep',
      secs: 1800,
      ep: 5,
      page: 8,
      chapters: 12,
      cover: '',
    );
    final album = TopicAlbum(
      id: 'custom:denoise',
      title: 'Denoise',
      kind: TopicKind.custom,
      works: [shallow, deep],
      favoriteCount: 2,
      inProgressCount: 2,
      totalReadSeconds: 1825,
    );
    final snapshot = (
      works: [shallow, deep],
      autoAlbums: const <TopicAlbum>[],
      smartAlbums: const <TopicAlbum>[],
      customAlbums: [album],
      knownKeys: const {'s@shallow', 's@deep'},
      aliasLookup: const <String, String>{},
      candidates: const <TopicCandidateComic>[],
    );
    await _pump(
      tester,
      repo: repo,
      snapshot: snapshot,
      initialAlbumId: album.id,
      width: 800,
    );
    expect(
      find.byKey(const ValueKey('topic_album_header_track')),
      findsOneWidget,
    );
    final track = find.byKey(const ValueKey('topic_album_header_track'));
    expect(
      find.descendant(of: track, matching: find.text('25s')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: track, matching: find.text('Ep 1/12')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);

    // Global scope: turning denoise off writes the global flag only.
    await tester.tap(find.byKey(const ValueKey('topic_album_layout_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_work_scope_global')));
    await tester.pump();
    final toggle = find.byKey(const ValueKey('topic_work_denoise_shallow'));
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: track, matching: find.text('Ep 1/12')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('topic_work_layout_done')));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(repo.loadScope().albumDenoiseShallowProgress, isFalse);
    expect(
      repo.loadScope().albumViewById[album.id]?.denoiseShallowProgress,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('smart picks tall styles narrow track zero overflow', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    for (final style in [
      TopicHubCardStyle.grid,
      TopicHubCardStyle.immersiveGrid,
      TopicHubCardStyle.bannerStrip,
      TopicHubCardStyle.asymmetricMosaic,
    ]) {
      for (final width in [360.0, 600.0]) {
        for (final scaler in [1.0, 1.3]) {
          for (final size in [
            TopicHubCardSize.compact,
            TopicHubCardSize.large,
          ]) {
            final repo = TopicRepository(
              settings: {
                topicScopeConfigPrefsKey: TopicScopeConfig(
                  smartViewMode: TopicSmartViewMode.workbench,
                  hubCardSize: size,
                  sectionStyleById: {'smart:picks': style},
                ).toJson(),
              },
              onSave: () {},
            );
            await _pump(
              tester,
              repo: repo,
              width: width,
              scaler: scaler,
              navKey: 'topic_nav_smart',
            );
            final picks = find.byKey(const ValueKey('topic_smart_picks'));
            await tester.ensureVisible(picks);
            await tester.pumpAndSettle();
            expect(
              picks,
              findsOneWidget,
              reason: '$style $width $scaler $size',
            );
            await tester.drag(picks, const Offset(-240, 0));
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: '$style $width $scaler $size',
            );
          }
        }
      }
    }
  });

  testWidgets('hot asymmetric supply 5 covers then follow default', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final repo = TopicRepository(
      settings: {topicScopeConfigPrefsKey: const TopicScopeConfig().toJson()},
      onSave: () {},
    );
    await _pump(tester, repo: repo, width: 1100);
    final button = find.byKey(
      const ValueKey('topic_section_style_discover:hot'),
    );
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    final option = find.byKey(
      const ValueKey('topic_section_style_opt_asymmetricMosaic'),
    );
    await tester.ensureVisible(option);
    await tester.pumpAndSettle();
    await tester.tap(option);
    await tester.pumpAndSettle();
    final hot = find.byKey(const ValueKey('topic_portal_section_hot'));
    await tester.ensureVisible(hot);
    await tester.pumpAndSettle();
    final thumbs = find.descendant(
      of: hot,
      matching: find.byType(TopicCoverThumb),
    );
    // First hot card alone receives the full 5-cover mosaic supply.
    expect(thumbs.evaluate().length, greaterThanOrEqualTo(5));
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_section_style_opt_default')),
    );
    await tester.pumpAndSettle();
    expect(repo.loadScope().sectionStyleById, isEmpty);
    expect(tester.takeException(), isNull);
  });

  test('translation keys in all three sections exactly once each', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final key in [
      'Section style',
      'Follow default',
      'Hide trivial progress',
    ]) {
      for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
        expect(
          (decoded[section] as Map).containsKey(key),
          isTrue,
          reason: '$key missing in $section',
        );
      }
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
    }
  });
}
