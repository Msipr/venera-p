import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/topic_slanted_covers.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(
  int i, {
  TopicReadProgress progress = TopicReadProgress.reading,
  int seconds = 5400,
}) => TopicWorkItem(
  workKey: 'local@$i',
  memberKeys: ['local@$i'],
  title: 'Work $i With A Long Title',
  cover: 'cover$i.jpg',
  author: 'Alice',
  inFavorite: i.isEven,
  inHistory: true,
  hasProgress: progress == TopicReadProgress.reading,
  totalReadSeconds: seconds,
  lastReadAtMs: DateTime(2026, 12, 20).millisecondsSinceEpoch,
  canonicalTags: const {'campus', 'daily'},
  readProgress: progress,
  revisitCount: i % 3,
  historyEp: 5,
  chapterCount: 12,
  commentCount: i % 2,
  ratedCount: 1,
  userRating: 4.5,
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

TopicRepository _repo(TopicScopeConfig scope, {void Function()? onSave}) =>
    TopicRepository(
      settings: {topicScopeConfigPrefsKey: scope.toJson()},
      onSave: onSave ?? () {},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('overlay styles album-only, hub sanitize fallback detailedList', () {
    for (final style in [
      TopicHubCardStyle.overlayPoster,
      TopicHubCardStyle.overlayCropped,
    ]) {
      expect(sanitizeAlbumWorkCardStyle(style), style);
      expect(sanitizeHubCardStyle(style), TopicHubCardStyle.detailedList);
      final scope = TopicScopeConfig.fromJson({'hubCardStyle': style.name});
      expect(scope.hubCardStyle, TopicHubCardStyle.detailedList);
      expect(
        const TopicScopeConfig().copyWith(hubCardStyle: style).hubCardStyle,
        TopicHubCardStyle.detailedList,
      );
      expect(
        TopicHubLayoutOverride.fromJson({
          'style': style.name,
          'size': 'standard',
        })?.style,
        TopicHubCardStyle.detailedList,
      );
      // Album side keeps the overlay style end to end.
      final albumScope = TopicScopeConfig.fromJson({
        'albumWorkCardStyle': style.name,
      });
      expect(albumScope.albumWorkCardStyle, style);
      final override = TopicAlbumViewOverride(style: style);
      expect(TopicAlbumViewOverride.fromJson(override.toJson())?.style, style);
    }
    expect(
      sanitizeHubCardStyle(TopicHubCardStyle.magazineSlanted),
      TopicHubCardStyle.magazineSlanted,
    );
    final resolved = resolveTopicHubLayout(
      const TopicScopeConfig(hubCardStyle: TopicHubCardStyle.overlayPoster),
      navGroupKey: 'nav:tag',
    );
    expect(resolved.style, TopicHubCardStyle.detailedList);
  });

  test('pure geometry: short duration, columns, cropped, banner, density', () {
    expect(formatShortReadingDuration(0), '0s');
    expect(formatShortReadingDuration(-5), '0s');
    expect(formatShortReadingDuration(45), '45s');
    expect(formatShortReadingDuration(42 * 60), '42m');
    expect(formatShortReadingDuration(5400), '1.5h');
    expect(formatShortReadingDuration(7200), '2h');

    int cols(
      TopicHubCardStyle s,
      double w, [
      TopicHubCardSize size = TopicHubCardSize.standard,
    ]) => resolveAlbumWorkColumns(style: s, size: size, width: w);
    expect(cols(TopicHubCardStyle.overlayPoster, 200), 1);
    expect(cols(TopicHubCardStyle.overlayPoster, 360), 2);
    expect(cols(TopicHubCardStyle.overlayPoster, 720), 4);
    expect(cols(TopicHubCardStyle.overlayPoster, 1100), 6);
    expect(cols(TopicHubCardStyle.overlayCropped, 360), 1);
    expect(cols(TopicHubCardStyle.overlayCropped, 720), 2);
    expect(cols(TopicHubCardStyle.overlayCropped, 1100), 2);
    expect(cols(TopicHubCardStyle.compactList, 360), 1);
    expect(cols(TopicHubCardStyle.compactList, 720), 2);
    expect(cols(TopicHubCardStyle.compactList, 1100), 3);
    expect(cols(TopicHubCardStyle.timeline, 720), 2);
    expect(cols(TopicHubCardStyle.timeline, 1100), 3);
    expect(cols(TopicHubCardStyle.detailedList, 1100), 2);

    // Cropped: 4:3 narrow, 16:10 mid, capped 240 wide.
    expect(resolveOverlayCroppedHeight(176), closeTo(132, 0.01));
    expect(resolveOverlayCroppedHeight(336), closeTo(210, 0.01));
    expect(resolveOverlayCroppedHeight(532), 240);

    // Banner heights 112/136/164, narrow clamp, slices clamp 3..8.
    expect(
      resolveTopicAlbumBannerHeight(size: TopicHubCardSize.compact, width: 800),
      112,
    );
    expect(
      resolveTopicAlbumBannerHeight(
        size: TopicHubCardSize.standard,
        width: 800,
      ),
      136,
    );
    expect(
      resolveTopicAlbumBannerHeight(size: TopicHubCardSize.large, width: 800),
      164,
    );
    expect(
      resolveTopicAlbumBannerHeight(size: TopicHubCardSize.large, width: 200),
      closeTo(130, 0.01),
    );
    expect(resolveTopicAlbumBannerSliceCount(width: 336, height: 136), 3);
    expect(resolveTopicAlbumBannerSliceCount(width: 696, height: 136), 6);
    expect(resolveTopicAlbumBannerSliceCount(width: 1076, height: 136), 8);
    expect(resolveTopicAlbumBannerSliceCount(width: 100, height: 136), 3);

    // Density: chosen density always clears the 34dp button zone.
    for (final height in [110.0, 132.0, 165.0, 216.0, 240.0]) {
      for (final scaler in [1.0, 1.3]) {
        final density = resolveTopicOverlayDensity(
          cardHeight: height,
          textScaler: scaler,
        );
        if (density != TopicOverlayDensity.compact) {
          expect(
            34 + topicOverlayHeight(density, scaler) + 6,
            lessThanOrEqualTo(height),
            reason: 'h=$height s=$scaler d=$density',
          );
        }
      }
    }
    expect(
      resolveTopicOverlayDensity(cardHeight: 132, textScaler: 1.3),
      TopicOverlayDensity.compact,
    );
    expect(
      resolveTopicOverlayDensity(cardHeight: 240),
      TopicOverlayDensity.full,
    );
  });

  test('slanted maxSlicesOverride dynamic, historic tiers unchanged', () {
    final historic = resolveSlantedCoverLayout(
      width: 1100,
      height: 136,
      availableCount: 8,
    );
    expect(historic.sliceCount, 4);
    final dynamic = resolveSlantedCoverLayout(
      width: 1100,
      height: 136,
      availableCount: 8,
      maxSlicesOverride: 8,
    );
    expect(dynamic.sliceCount, 8);
    expect(dynamic.effectiveAngleDeg, greaterThan(0));
    final narrow = resolveSlantedCoverLayout(
      width: 200,
      height: 112,
      availableCount: 8,
      maxSlicesOverride: 3,
    );
    expect(narrow.sliceCount, 3);
    expect(narrow.effectiveAngleDeg, greaterThan(0));
    // Never duplicates covers, override clamped.
    expect(
      resolveSlantedCoverLayout(
        width: 1100,
        height: 136,
        availableCount: 2,
        maxSlicesOverride: 99,
      ).sliceCount,
      2,
    );
  });

  test('stats aggregation top4 read and placement auto/override', () {
    final works = [
      _work(0, seconds: 3600),
      _work(1, seconds: 7200),
      _work(2, seconds: 1800),
      _work(3, seconds: 5400),
      _work(4, seconds: 900),
      _work(5, seconds: 0, progress: TopicReadProgress.unread),
    ];
    final stats = buildTopicAlbumStats(works);
    expect(stats.total, 6);
    expect(stats.topRead.map((w) => w.workKey), [
      'local@1',
      'local@3',
      'local@0',
      'local@2',
    ]);
    expect(stats.averageRating, closeTo(4.5, 0.001));

    final small = _album('custom:a', TopicKind.custom, works.take(3).toList());
    final smart = _album('auto:smart:frequent', TopicKind.smart, works);
    final large = _album('auto:tag:x', TopicKind.tag, [
      for (var i = 0; i < 24; i++) _work(i),
    ]);
    // Auto: smart / large lead, small plain trails.
    expect(
      resolveAlbumWorkViewDefaults(
        const TopicScopeConfig(),
        smart,
      ).statsPanelPlacement,
      TopicStatsPanelPlacement.top,
    );
    expect(
      resolveAlbumWorkViewDefaults(
        const TopicScopeConfig(),
        large,
      ).statsPanelPlacement,
      TopicStatsPanelPlacement.top,
    );
    expect(
      resolveAlbumWorkViewDefaults(
        const TopicScopeConfig(albumAutoAdaptByTopic: false),
        small,
      ).statsPanelPlacement,
      TopicStatsPanelPlacement.bottom,
    );
    // Time sort leads even for a small album.
    expect(
      resolveAlbumWorkViewDefaults(
        const TopicScopeConfig(
          albumAutoAdaptByTopic: false,
          albumWorkDefaultSort: TopicAlbumSort.readingTime,
        ),
        small,
      ).statsPanelPlacement,
      TopicStatsPanelPlacement.top,
    );
    // Global placement and per-topic override win over auto.
    expect(
      resolveAlbumWorkViewDefaults(
        const TopicScopeConfig(
          albumStatsPanelPlacement: TopicStatsPanelPlacement.top,
        ),
        small,
      ).statsPanelPlacement,
      TopicStatsPanelPlacement.top,
    );
    final overridden = const TopicScopeConfig().copyWith(
      albumViewById: {
        smart.id: const TopicAlbumViewOverride(
          statsPanelPlacement: TopicStatsPanelPlacement.bottom,
        ),
      },
    );
    expect(
      resolveAlbumWorkViewDefaults(overridden, smart).statsPanelPlacement,
      TopicStatsPanelPlacement.bottom,
    );
    // JSON round-trips, unknown values fall back.
    final parsed = TopicScopeConfig.fromJson(overridden.toJson());
    expect(
      parsed.albumViewById[smart.id]?.statsPanelPlacement,
      TopicStatsPanelPlacement.bottom,
    );
    expect(
      TopicScopeConfig.fromJson({
        'albumStatsPanelPlacement': 'nope',
      }).albumStatsPanelPlacement,
      TopicStatsPanelPlacement.auto,
    );
    // Cover badge short vs long duration.
    final album = _album('custom:b', TopicKind.custom, works);
    final noEp = TopicWorkItem(
      workKey: 'local@9',
      memberKeys: const ['local@9'],
      title: 'T',
      totalReadSeconds: 5400,
      readProgress: TopicReadProgress.reading,
    );
    expect(
      formatTopicWorkCoverBadge(noEp, album: album, compact: true),
      '1.5h',
    );
    expect(formatTopicWorkCoverBadge(noEp, album: album), isNot('1.5h'));
  });

  testWidgets('overlay overlap matrix', (tester) async {
    final album = _album('custom:overlay', TopicKind.custom, [
      for (var i = 0; i < 12; i++) _work(i),
    ]);
    for (final style in [
      TopicHubCardStyle.overlayPoster,
      TopicHubCardStyle.overlayCropped,
    ]) {
      for (final size in [
        TopicHubCardSize.compact,
        TopicHubCardSize.standard,
      ]) {
        for (final width in [200.0, 360.0, 720.0, 1100.0]) {
          for (final scaler in [1.0, 1.3]) {
            final repo = _repo(
              TopicScopeConfig(
                albumAutoAdaptByTopic: false,
                albumWorkCardStyle: style,
                albumWorkCardSize: size,
              ),
            );
            await _pump(
              tester,
              repo: repo,
              albums: [album],
              albumId: album.id,
              width: width,
              scaler: scaler,
            );
            expect(
              tester.takeException(),
              isNull,
              reason: '$style $size w=$width s=$scaler',
            );
            final card = find.byKey(const ValueKey('topic_work_local@0'));
            final overlay = find.byKey(
              const ValueKey('topic_work_overlay_text_local@0'),
            );
            final pin = find.byKey(const ValueKey('topic_pin_cover_local@0'));
            if (pin.evaluate().isEmpty) {
              await tester.tap(
                find.byKey(const ValueKey('topic_cover_edit_mode_toggle')),
                warnIfMissed: false,
              );
              await tester.pumpAndSettle();
            }
            expect(card, findsOneWidget);
            expect(overlay, findsOneWidget);
            // Title sits below the gradient inset; it must clear
            // the pin button zone.
            final titleTop = tester.getTopLeft(overlay).dy + 24;
            expect(
              titleTop,
              greaterThanOrEqualTo(tester.getBottomLeft(pin).dy - 1),
              reason: '$style $size w=$width s=$scaler',
            );
            final cardSize = tester.getSize(card);
            if (style == TopicHubCardStyle.overlayPoster) {
              expect(
                cardSize.height / cardSize.width,
                closeTo(4 / 3, 0.02),
                reason: 'poster 3:4 w=$width',
              );
            } else {
              expect(
                cardSize.height,
                closeTo(resolveOverlayCroppedHeight(cardSize.width), 1),
                reason: 'cropped h w=$width',
              );
            }
            // No bottom-left cover badge on overlay cards.
            expect(
              find.byKey(const ValueKey('topic_work_cover_badge_local@0')),
              findsNothing,
            );
          }
        }
      }
    }
  });

  testWidgets('banner slices, stats chart, placement top/bottom', (
    tester,
  ) async {
    final works = [
      for (var i = 0; i < 40; i++)
        _work(
          i,
          seconds: 600 * (40 - i),
          progress: i < 10
              ? TopicReadProgress.reading
              : i < 30
              ? TopicReadProgress.finished
              : TopicReadProgress.unread,
        ),
    ];
    final album = _album('auto:tag:campus', TopicKind.tag, works);
    final repo = _repo(
      const TopicScopeConfig(
        albumShowHeaderBanner: true,
        albumShowStatsPanel: true,
        albumStatsStyle: TopicAlbumStatsStyle.compactBar,
      ),
    );
    await _pump(
      tester,
      repo: repo,
      albums: [album],
      albumId: album.id,
      width: 1100,
    );
    final banner = find.byKey(const ValueKey('topic_album_header_banner'));
    expect(banner, findsOneWidget);
    expect(tester.getSize(banner).height, closeTo(136, 1));
    expect(
      find.descendant(of: banner, matching: find.byType(TopicCoverThumb)),
      findsNWidgets(8),
    );
    expect(
      find.byKey(const ValueKey('topic_album_stats_chart')),
      findsOneWidget,
    );
    final barHeights = [
      for (var i = 0; i < 4; i++)
        tester
            .getSize(find.byKey(ValueKey('topic_album_stats_bar_local@$i')))
            .height,
    ];
    for (var i = 1; i < 4; i++) {
      expect(barHeights[i], lessThan(barHeights[i - 1]));
    }
    expect(find.text('6.7h'), findsWidgets);
    expect(tester.takeException(), isNull);

    // Placement bottom: stats trail the works; top: they lead.
    final small = _album('custom:small', TopicKind.custom, [
      for (var i = 0; i < 3; i++) _work(i),
    ]);
    for (final (placement, statsFirst) in [
      (TopicStatsPanelPlacement.bottom, false),
      (TopicStatsPanelPlacement.top, true),
    ]) {
      final r = _repo(
        TopicScopeConfig(
          albumAutoAdaptByTopic: false,
          albumShowStatsPanel: true,
          albumStatsPanelPlacement: placement,
        ),
      );
      await _pump(
        tester,
        repo: r,
        albums: [small],
        albumId: small.id,
        width: 720,
      );
      final statsDy = tester
          .getTopLeft(find.byKey(const ValueKey('topic_album_stats_panel')))
          .dy;
      final workDy = tester
          .getTopLeft(find.byKey(const ValueKey('topic_work_local@0')))
          .dy;
      expect(statsDy < workDy, statsFirst, reason: '$placement');
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('compact dense and timeline multicol', (tester) async {
    final album = _album('custom:dense', TopicKind.custom, [
      for (var i = 0; i < 9; i++) _work(i),
    ]);
    for (final style in [
      TopicHubCardStyle.compactList,
      TopicHubCardStyle.timeline,
    ]) {
      final repo = _repo(
        TopicScopeConfig(
          albumAutoAdaptByTopic: false,
          albumWorkCardStyle: style,
        ),
      );
      await _pump(
        tester,
        repo: repo,
        albums: [album],
        albumId: album.id,
        width: 1100,
      );
      final dy0 = tester
          .getTopLeft(find.byKey(const ValueKey('topic_work_local@0')))
          .dy;
      final dy2 = tester
          .getTopLeft(find.byKey(const ValueKey('topic_work_local@2')))
          .dy;
      expect(dy2, closeTo(dy0, 1), reason: '$style 3 cols at 1100');
      if (style == TopicHubCardStyle.compactList) {
        final h = tester
            .getSize(find.byKey(const ValueKey('topic_work_local@0')))
            .height;
        expect(h, lessThan(84), reason: 'dense row height $h');
      }
      await _pump(
        tester,
        repo: repo,
        albums: [album],
        albumId: album.id,
        width: 360,
      );
      final m0 = tester
          .getTopLeft(find.byKey(const ValueKey('topic_work_local@0')))
          .dy;
      final m1 = tester
          .getTopLeft(find.byKey(const ValueKey('topic_work_local@1')))
          .dy;
      expect(m1, greaterThan(m0), reason: '$style 1 col at 360');
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('live dialog preview, save exactly once', (tester) async {
    var saves = 0;
    final album = _album('custom:live', TopicKind.custom, [
      for (var i = 0; i < 6; i++) _work(i),
    ]);
    final repo = _repo(
      const TopicScopeConfig(albumAutoAdaptByTopic: false),
      onSave: () => saves++,
    );
    await _pump(
      tester,
      repo: repo,
      albums: [album],
      albumId: album.id,
      width: 720,
    );
    expect(
      find.byKey(const ValueKey('topic_work_overlay_text_local@0')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('topic_album_layout_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_work_scope_current')));
    await tester.pump();
    final posterChip = find.byKey(
      const ValueKey('topic_work_style_overlay_poster'),
    );
    await tester.ensureVisible(posterChip);
    await tester.pumpAndSettle();
    await tester.tap(posterChip);
    await tester.pump();
    // Live preview behind the dialog, nothing persisted yet.
    // Chip selection switches atomically: no double highlight.
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('topic_work_style_grid')),
          )
          .selected,
      isFalse,
    );
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const ValueKey('topic_work_style_overlay_poster')),
          )
          .selected,
      isTrue,
    );
    expect(saves, 0);
    expect(
      find.byKey(const ValueKey('topic_work_overlay_text_local@0')),
      findsOneWidget,
    );
    final placementChip = find.byKey(
      const ValueKey('topic_work_stats_placement_bottom'),
    );
    await tester.ensureVisible(placementChip);
    await tester.pumpAndSettle();
    await tester.tap(placementChip);
    await tester.pump();
    expect(saves, 0);
    await tester.tap(find.byKey(const ValueKey('topic_work_layout_done')));
    await tester.pumpAndSettle();
    expect(saves, 1);
    final override = repo.loadScope().albumViewById[album.id];
    expect(override?.style, TopicHubCardStyle.overlayPoster);
    expect(override?.statsPanelPlacement, TopicStatsPanelPlacement.bottom);
    expect(tester.takeException(), isNull);
  });

  testWidgets('duration shown once: compact and overlay styles', (
    tester,
  ) async {
    // 4h work: long form '4 小时', short form '4h' — never both.
    final album = _album('custom:dur', TopicKind.custom, [
      _work(0, seconds: 4 * 3600),
      _work(1, seconds: 12600),
    ]);
    for (final style in [
      TopicHubCardStyle.compactList,
      TopicHubCardStyle.overlayPoster,
      TopicHubCardStyle.overlayCropped,
    ]) {
      final repo = _repo(
        TopicScopeConfig(
          albumAutoAdaptByTopic: false,
          albumWorkCardStyle: style,
          albumShowHeaderBanner: false,
          albumShowStatsPanel: false,
        ),
      );
      await _pump(
        tester,
        repo: repo,
        albums: [album],
        albumId: album.id,
        width: 1100,
      );
      final card = find.byKey(const ValueKey('topic_work_local@0'));
      expect(card, findsOneWidget, reason: '$style');
      final texts = tester
          .widgetList<Text>(
            find.descendant(of: card, matching: find.byType(Text)),
          )
          .map((t) => t.data ?? '')
          .join(' | ');
      expect(texts.contains('4 小时'), isFalse, reason: '$style: $texts');
      expect('4h'.allMatches(texts).length, 1, reason: '$style: $texts');
      expect(tester.takeException(), isNull);
    }
    // Pure-function level: omit/short flags.
    final w = _work(0, seconds: 4 * 3600);
    final omitted = buildTopicWorkMetaLines(
      w,
      album: album,
      mode: TopicWorkMetaMode.showAll,
      size: TopicHubCardSize.standard,
      omitDuration: true,
    ).join(' ');
    expect(omitted.contains('4 小时'), isFalse);
    expect(omitted.contains('4h'), isFalse);
    final short = buildTopicWorkMetaLines(
      w,
      album: album,
      mode: TopicWorkMetaMode.showAll,
      size: TopicHubCardSize.standard,
      shortDuration: true,
    ).join(' ');
    expect(short.contains('4h'), isTrue);
    expect(short.contains('4 小时'), isFalse);
  });

  test('translation keys exactly three sections', () {
    final raw = File('assets/translation.json').readAsStringSync();
    for (final key in [
      'Overlay poster',
      'Overlay cropped',
      'Stats panel placement',
      'Most read',
    ]) {
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
    }
  });
}
