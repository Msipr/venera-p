import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(
  String key, {
  String? cover,
  int revisit = 0,
  TopicReadProgress progress = TopicReadProgress.unread,
  int seconds = 0,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: cover ?? '',
  inFavorite: true,
  canonicalTags: const {'campus'},
  revisitCount: revisit,
  readProgress: progress,
  totalReadSeconds: seconds,
);

TopicAlbum _album() => TopicAlbum(
  id: 'custom:banner',
  title: 'Banner Topic',
  kind: TopicKind.custom,
  works: [
    _work('local@1', cover: 'a.jpg', revisit: 3),
    _work(
      'local@2',
      cover: 'b.jpg',
      progress: TopicReadProgress.reading,
      seconds: 3600,
    ),
    _work('local@3'), // empty cover placeholder
  ],
  favoriteCount: 2,
  inProgressCount: 1,
  totalReadSeconds: 3600,
);

TopicSnapshot _snapshot(TopicAlbum album) => (
  works: album.works,
  autoAlbums: const [],
  smartAlbums: const <TopicAlbum>[],
  customAlbums: [album],
  knownKeys: {for (final w in album.works) ...w.memberKeys},
  aliasLookup: const {},
  candidates: const [],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('decode width buckets: all styles/sizes/viewports <= 3 keys', () {
    final widths = <double>{
      for (final w in [200.0, 360.0, 1100.0]) ...[
        // detailed / compact cover widths (capped at 46% inner)
        for (final v in [72.0, 88.0, 104.0, 48.0, 56.0, 64.0])
          v < (w - 44) * 0.46 ? v : (w - 44) * 0.46,
        // grid card widths and collage fractions
        for (final v in [106.0, 132.0, 176.0, 220.0]) ...[
          v,
          v * 0.78,
          v * 0.5,
        ],
        // banner tile width
        ((w - 44) / 3.6).clamp(64.0, 136.0),
        160.0,
        64.0,
      ],
    };
    final keys = {for (final v in widths) bucketTopicCoverDecodeWidth(v, 2)};
    expect(keys.length, lessThanOrEqualTo(3));
    expect(keys, {128, 256, 448});
    expect(bucketTopicCoverDecodeWidth(64, 2), 128);
    expect(bucketTopicCoverDecodeWidth(48, 1), 64);
    expect(bucketTopicCoverDecodeWidth(500, 4), 800);
  });

  test('bannerStrip scope JSON round-trip and unknown fallback', () {
    const scope = TopicScopeConfig(hubCardStyle: TopicHubCardStyle.bannerStrip);
    expect(
      TopicScopeConfig.fromJson(scope.toJson()).hubCardStyle,
      TopicHubCardStyle.bannerStrip,
    );
    expect(
      TopicScopeConfig.fromJson({
        'hubCardStyle': 'futureStyle',
      }).hubCardStyle,
      TopicHubCardStyle.detailedList,
    );
  });

  test('overlay badges use only real signals', () {
    expect(formatTopicWorkOverlayBadge(_work('local@1', revisit: 3)), '3×');
    expect(
      formatTopicWorkOverlayBadge(
        _work('local@1', progress: TopicReadProgress.finished),
      ),
      'Finished',
    );
    expect(formatTopicWorkOverlayBadge(_work('local@1')), isNull);
    expect(formatTopicAlbumOverlayBadge(_album()), '1/3');
  });

  testWidgets('layout dialog saves once on close, zero on repeat tap', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(360, 1000);
    tester.view.devicePixelRatio = 1;
    var saves = 0;
    var loads = 0;
    final repo = TopicRepository(settings: {}, onSave: () => saves++);
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          snapshotLoader: (_) {
            loads++;
            return _snapshot(_album());
          },
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_layout_menu')));
    await tester.pumpAndSettle();
    // 5 switches including 1 repeat of the current selection.
    for (final key in [
      'topic_style_compact',
      'topic_size_large',
      'topic_style_grid',
      'topic_style_grid', // repeat: zero action
      'topic_style_banner',
      'topic_size_compact',
    ]) {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pump();
      expect(saves, 0, reason: 'no save while dialog open: $key');
    }
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(loads, 1);
    expect(repo.loadScope().hubCardStyle, TopicHubCardStyle.bannerStrip);

    // Reopen, tap only the already-selected style, close: zero saves.
    await tester.tap(find.byKey(const ValueKey('topic_layout_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_style_banner')));
    await tester.pump();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(loads, 1);
  });

  testWidgets('bannerStrip matrix zero overflow, cover direct-open', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    for (final width in [200.0, 360.0, 1100.0]) {
      for (final scaler in [1.0, 1.3]) {
        final repo = TopicRepository(settings: {}, onSave: () {});
        repo.saveScope(
          const TopicScopeConfig(hubCardStyle: TopicHubCardStyle.bannerStrip),
        );
        String? opened;
        tester.view.physicalSize = Size(width, 1000);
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
              repository: repo,
              snapshotLoader: (_) => _snapshot(_album()),
              onOpenComic: (key) => opened = key,
            ),
          ),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('topic_album_custom:banner')),
          findsOneWidget,
          reason: '$width $scaler',
        );
        expect(tester.takeException(), isNull, reason: '$width $scaler');
        final cover = find.byKey(
          const ValueKey('topic_album_cover_custom:banner_local@1'),
        );
        expect(cover, findsOneWidget, reason: '$width $scaler');
        await tester.tap(cover);
        await tester.pump();
        expect(opened, 'local@1', reason: '$width $scaler');
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }
    // Header tap enters the album page.
    final repo = TopicRepository(settings: {}, onSave: () {});
    repo.saveScope(
      const TopicScopeConfig(hubCardStyle: TopicHubCardStyle.bannerStrip),
    );
    tester.view.physicalSize = const Size(360, 1000);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          snapshotLoader: (_) => _snapshot(_album()),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Banner Topic'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_work_local@1')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('bannerStrip tile width follows hubCardSize', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(360, 1000);
    tester.view.devicePixelRatio = 1;
    // Card width 360 - 24 list padding = 336; inner = 336 - 20 = 316.
    const inner = 316.0;
    final expected = <TopicHubCardSize, double>{
      TopicHubCardSize.compact: (inner / 4.6).clamp(56.0, 104.0),
      // standard must stay pixel-identical to the pre-fix formula.
      TopicHubCardSize.standard: (inner / 3.6).clamp(64.0, 136.0),
      TopicHubCardSize.large: (inner / 2.6).clamp(80.0, 176.0),
    };
    final measured = <TopicHubCardSize, double>{};
    for (final size in TopicHubCardSize.values) {
      final repo = TopicRepository(settings: {}, onSave: () {});
      repo.saveScope(
        TopicScopeConfig(
          hubCardStyle: TopicHubCardStyle.bannerStrip,
          hubCardSize: size,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: TopicHubPage(
            repository: repo,
            snapshotLoader: (_) => _snapshot(_album()),
          ),
        ),
      );
      await tester.pump();
      final cover = find.byKey(
        const ValueKey('topic_album_cover_custom:banner_local@1'),
      );
      expect(cover, findsOneWidget, reason: '$size');
      measured[size] = tester.getSize(cover).width;
      expect(measured[size], closeTo(expected[size]!, 0.01), reason: '$size');
      expect(tester.takeException(), isNull, reason: '$size');
      await tester.pumpWidget(const SizedBox.shrink());
    }
    expect(
      measured[TopicHubCardSize.compact]! <
          measured[TopicHubCardSize.standard]!,
      isTrue,
    );
    expect(
      measured[TopicHubCardSize.standard]! <
          measured[TopicHubCardSize.large]!,
      isTrue,
    );
    // New tile widths still land in the 3 decode buckets at dpr 2.
    final keys = <int>{
      for (final w in [200.0, 360.0, 1100.0])
        for (final v in [
          ((w - 44) / 4.6).clamp(56.0, 104.0),
          ((w - 44) / 3.6).clamp(64.0, 136.0),
          ((w - 44) / 2.6).clamp(80.0, 176.0),
        ])
          bucketTopicCoverDecodeWidth(v, 2),
    };
    expect(keys.length, lessThanOrEqualTo(3));
    expect(keys, {128, 256, 448});
  });

  test('translation Banner strip in three zones, no backdrop blur', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[zone] as Map<String, dynamic>;
      expect(map['Banner strip'], isNotNull, reason: zone);
      expect(
        RegExp(r'"Banner strip"\s*:').allMatches(raw).length,
        3,
        reason: 'exactly one per zone',
      );
    }
    final hub = File('lib/pages/topic_hub_page.dart').readAsStringSync();
    expect(hub.contains('Backdrop' 'Filter'), isFalse);
    expect(hub.contains('gaplessPlayback: true'), isTrue);
  });
}
