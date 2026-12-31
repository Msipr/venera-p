import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';

TopicWorkItem _work(String key, {int readSeconds = 0}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  totalReadSeconds: readSeconds,
);

TopicAlbum _album(
  String id, {
  int workCount = 2,
  int totalReadSeconds = 0,
  bool isPinned = false,
  TopicKind kind = TopicKind.tag,
}) => TopicAlbum(
  id: id,
  title: id,
  kind: kind,
  works: [
    for (var i = 0; i < workCount; i++) _work('$id@$i'),
  ],
  totalReadSeconds: totalReadSeconds,
  isPinned: isPinned,
);

TopicHubGroupSection _section(
  String id,
  TopicHubGroupSectionKind kind,
  List<TopicAlbum> albums, {
  String? sectionStyleId,
}) => TopicHubGroupSection(
  id: id,
  kind: kind,
  albums: albums,
  sectionStyleId: sectionStyleId,
);

List<String> _flattenAlbumIds(List<TopicHubFlatRow> rows) {
  final out = <String>[];
  for (final r in rows) {
    if (r is TopicHubBentoRow) {
      out.addAll(r.slots.map((s) => s.album.id));
    } else if (r is TopicHubAlbumBatchRow) {
      out.addAll(r.albums.map((a) => a.id));
    } else if (r is TopicHubChipBatchRow) {
      out.addAll(r.albums.map((a) => a.id));
    } else if (r is TopicHubMergedAlbumRow) {
      out.addAll(r.albums.map((a) => a.id));
      if (r.pairedAlbums != null) {
        out.addAll(r.pairedAlbums!.map((a) => a.id));
      }
    }
  }
  return out;
}

void main() {
  group('TopicHubVisualPreset & precedence', () {
    test('defaults, enum parsing, JSON round-trip and legacy compat', () {
      const defaults = TopicScopeConfig();
      expect(defaults.hubVisualPreset, TopicHubVisualPreset.classic);
      expect(defaults.hubVisualPresetByNav, isEmpty);
      expect(defaults.toJson().containsKey('hubVisualPreset'), isFalse);
      expect(defaults.toJson().containsKey('hubVisualPresetByNav'), isFalse);

      // Legacy save without preset fields falls back cleanly.
      final legacy = TopicScopeConfig.fromJson(const {});
      expect(legacy.hubVisualPreset, TopicHubVisualPreset.classic);
      expect(legacy.hubVisualPresetByNav, isEmpty);

      // Invalid values fall back safely / get dropped.
      expect(
        TopicHubVisualPreset.fromString('unknown_value'),
        TopicHubVisualPreset.classic,
      );
      expect(
        TopicHubVisualPreset.fromString('compact'),
        TopicHubVisualPreset.classic,
      );
      expect(
        parseTopicHubVisualPresetMap({
          'nav:author': 'bento',
          'nav:tag': 'bookshelf',
          'nav:smart': 'directory',
          'nav:bad': 'compact',
          '   ': 'bento',
        }),
        {
          'nav:author': TopicHubVisualPreset.bento,
          'nav:tag': TopicHubVisualPreset.bookshelf,
          'nav:smart': TopicHubVisualPreset.directory,
        },
      );

      final custom = const TopicScopeConfig().copyWith(
        hubVisualPreset: TopicHubVisualPreset.bookshelf,
        hubVisualPresetByNav: {
          'nav:author': TopicHubVisualPreset.bento,
          'nav:tag': TopicHubVisualPreset.directory,
          '': TopicHubVisualPreset.bento,
        },
      );
      expect(custom.hubVisualPresetByNav.containsKey(''), isFalse);
      final restored = TopicScopeConfig.fromJson(custom.toJson());
      expect(restored.hubVisualPreset, TopicHubVisualPreset.bookshelf);
      expect(restored.hubVisualPresetByNav, {
        'nav:author': TopicHubVisualPreset.bento,
        'nav:tag': TopicHubVisualPreset.directory,
      });
      expect(
        resolveTopicHubVisualPreset(restored, 'nav:author'),
        TopicHubVisualPreset.bento,
      );
      expect(
        resolveTopicHubVisualPreset(restored, 'nav:tag'),
        TopicHubVisualPreset.directory,
      );
      expect(
        resolveTopicHubVisualPreset(restored, 'nav:custom'),
        TopicHubVisualPreset.bookshelf,
      );
    });

    test('preset style mapping, override precedence, and override clear', () {
      expect(
        presetRecommendedHubStyle(TopicHubVisualPreset.classic),
        isNull,
      );
      expect(presetRecommendedHubStyle(TopicHubVisualPreset.bento), isNull);
      expect(
        presetRecommendedHubStyle(TopicHubVisualPreset.bookshelf),
        TopicHubCardStyle.grid,
      );
      expect(
        presetRecommendedHubStyle(TopicHubVisualPreset.directory),
        TopicHubCardStyle.compactList,
      );

      final scope = const TopicScopeConfig().copyWith(
        hubVisualPreset: TopicHubVisualPreset.bookshelf,
        hubVisualPresetByNav: {'nav:author': TopicHubVisualPreset.directory},
        sectionStyleById: {'group:standard': TopicHubCardStyle.magazineSlanted},
      );

      // sectionStyleById wins over preset and fallback.
      expect(
        resolveTopicSectionEffectiveStyle(
          scope,
          sectionStyleId: 'group:standard',
          navGroupKey: 'nav:author',
          fallback: TopicHubCardStyle.detailedList,
        ),
        TopicHubCardStyle.magazineSlanted,
      );

      // Without section override, nav preset wins over global preset.
      expect(
        resolveTopicSectionEffectiveStyle(
          scope,
          sectionStyleId: 'group:other',
          navGroupKey: 'nav:author',
          fallback: TopicHubCardStyle.detailedList,
        ),
        TopicHubCardStyle.compactList,
      );

      // Without nav preset, global preset wins over fallback.
      expect(
        resolveTopicSectionEffectiveStyle(
          scope,
          sectionStyleId: 'group:other',
          navGroupKey: 'nav:tag',
          fallback: TopicHubCardStyle.detailedList,
        ),
        TopicHubCardStyle.grid,
      );

      // Bento/classic preset returns fallback when no section override exists.
      final bentoScope = scope.copyWith(
        hubVisualPreset: TopicHubVisualPreset.bento,
        sectionStyleById: const {},
      );
      expect(
        resolveTopicSectionEffectiveStyle(
          bentoScope,
          sectionStyleId: 'group:standard',
          navGroupKey: 'nav:tag',
          fallback: TopicHubCardStyle.detailedList,
        ),
        TopicHubCardStyle.detailedList,
      );

      // clearTopicSectionStyleOverrides removes locks so preset applies.
      final cleared = clearTopicSectionStyleOverrides(scope);
      expect(cleared.sectionStyleById, isEmpty);
      expect(
        resolveTopicSectionEffectiveStyle(
          cleared,
          sectionStyleId: 'group:standard',
          navGroupKey: 'nav:author',
          fallback: TopicHubCardStyle.detailedList,
        ),
        TopicHubCardStyle.compactList,
      );
    });
  });

  group('Bento breakpoints and eligibility', () {
    test('width and textScaleFactor breakpoints', () {
      for (final (width, scale, expected) in [
        (320.0, 1.0, null),
        (339.0, 1.0, null),
        (340.0, 1.0, TopicHubBentoLayoutKind.narrow1Plus2),
        (380.0, 1.0, TopicHubBentoLayoutKind.narrow1Plus2),
        (420.0, 1.3, TopicHubBentoLayoutKind.narrow1Plus2),
        (420.0, 1.35, null),
        (719.0, 1.0, TopicHubBentoLayoutKind.narrow1Plus2),
        (720.0, 1.0, TopicHubBentoLayoutKind.wide1Plus4),
        (1024.0, 1.3, TopicHubBentoLayoutKind.wide1Plus4),
        (1024.0, 1.35, null),
      ]) {
        expect(
          resolveTopicHubBentoLayoutKind(width: width, textScaleFactor: scale),
          expected,
          reason: 'width=$width scale=$scale',
        );
      }
    });

    test('section whitelist excludes small/single/flat/featured/compact/longTail', () {
      expect(
        isTopicHubSectionEligibleForBento(
          _section('tier:standard', TopicHubGroupSectionKind.standard, const []),
        ),
        isTrue,
      );
      expect(
        isTopicHubSectionEligibleForBento(
          _section('src:eh', TopicHubGroupSectionKind.sourceCategory, const []),
        ),
        isTrue,
      );
      expect(
        isTopicHubSectionEligibleForBento(
          _section('rt:long', TopicHubGroupSectionKind.manualBucket, const []),
        ),
        isTrue,
      );
      for (final (id, kind) in [
        ('wc:small', TopicHubGroupSectionKind.manualBucket),
        ('wc:single', TopicHubGroupSectionKind.manualBucket),
        ('flat', TopicHubGroupSectionKind.flat),
        ('tier:featured', TopicHubGroupSectionKind.featured),
        ('tier:compact', TopicHubGroupSectionKind.compactShowcase),
        ('tier:long_tail', TopicHubGroupSectionKind.longTail),
      ]) {
        expect(
          isTopicHubSectionEligibleForBento(_section(id, kind, const [])),
          isFalse,
          reason: '$id ($kind)',
        );
      }
    });
  });

  group('buildTopicHubBentoSectionRows planner', () {
    test('primary selection priority, secondary order, and cover caps', () {
      final a = _album('a', workCount: 2, totalReadSeconds: 500);
      final b = _album('b', workCount: 5, totalReadSeconds: 900);
      final c = _album('c', workCount: 1, totalReadSeconds: 100, isPinned: true);
      final section = _section(
        'tier:standard',
        TopicHubGroupSectionKind.standard,
        [a, b, c],
      );
      final rows = buildTopicHubBentoSectionRows(
        section: section,
        layoutKind: TopicHubBentoLayoutKind.narrow1Plus2,
        tailColumns: 2,
      );
      expect(rows.length, 1);
      final bento = rows.single as TopicHubBentoRow;
      expect(bento.layoutKind, TopicHubBentoLayoutKind.narrow1Plus2);
      // Pinned beats unpinned even with lower read seconds / workCount.
      expect(bento.slots.first.album.id, 'c');
      expect(bento.slots.first.role, TopicHubBentoSlotRole.primary);
      expect(bento.slots.first.recommendedMaxCovers, 1);
      // Remaining keep original order.
      expect(bento.slots.skip(1).map((s) => s.album.id).toList(), ['a', 'b']);
      expect(
        bento.slots.skip(1).every((s) => s.role == TopicHubBentoSlotRole.secondary),
        isTrue,
      );
      expect(
        bento.slots.skip(1).every((s) => s.recommendedMaxCovers == 1),
        isTrue,
      );

      // Without pins, highest readSeconds multi-work wins; test cover caps 1..4.
      for (final (wc, expectedCovers) in [(1, 1), (2, 2), (3, 3), (5, 4)]) {
        final s = _section('tier:standard', TopicHubGroupSectionKind.standard, [
          _album('p', workCount: wc, totalReadSeconds: 1000, isPinned: wc == 1),
          _album('s1', workCount: 1, totalReadSeconds: 10),
          _album('s2', workCount: 1, totalReadSeconds: 20),
        ]);
        final r = buildTopicHubBentoSectionRows(
          section: s,
          layoutKind: TopicHubBentoLayoutKind.narrow1Plus2,
          tailColumns: 2,
        ).single as TopicHubBentoRow;
        expect(
          r.slots.first.recommendedMaxCovers,
          expectedCovers,
          reason: 'workCount=$wc',
        );
      }

      // Tie-break on readSeconds desc, then workCount desc, then original order.
      final tied = _section('tier:standard', TopicHubGroupSectionKind.standard, [
        _album('x', workCount: 3, totalReadSeconds: 600),
        _album('y', workCount: 4, totalReadSeconds: 600),
        _album('z', workCount: 2, totalReadSeconds: 100),
      ]);
      final tiedRow = buildTopicHubBentoSectionRows(
        section: tied,
        layoutKind: TopicHubBentoLayoutKind.narrow1Plus2,
        tailColumns: 2,
      ).single as TopicHubBentoRow;
      expect(tiedRow.slots.first.album.id, 'y');
      expect(tiedRow.slots.skip(1).map((s) => s.album.id).toList(), ['x', 'z']);
    });

    test('all unpinned single-work chunk falls back to equal-size small grid', () {
      final albums = [
        for (var i = 0; i < 3; i++) _album('one_$i', workCount: 1),
      ];
      final rows = buildTopicHubBentoSectionRows(
        section: _section('tier:standard', TopicHubGroupSectionKind.standard, albums),
        layoutKind: TopicHubBentoLayoutKind.narrow1Plus2,
        tailColumns: 2,
      );
      expect(rows.whereType<TopicHubBentoRow>(), isEmpty);
      final batches = rows.whereType<TopicHubAlbumBatchRow>().toList();
      expect(batches.length, 2);
      expect(batches.first.mixedTier, TopicHubMixedRowTier.small);
      expect(batches.first.explicitColumns, 2);
      expect(_flattenAlbumIds(rows), ['one_0', 'one_1', 'one_2']);
    });

    test('wide 8/7/9 and narrow 5 tails avoid holes and preserve all albums', () {
      // Wide 8 = 5 + 3 (narrow1Plus2)
      final w8 = [
        for (var i = 0; i < 8; i++)
          _album('a$i', workCount: i == 0 || i == 5 ? 4 : 1, totalReadSeconds: 100 - i),
      ];
      final r8 = buildTopicHubBentoSectionRows(
        section: _section('tier:standard', TopicHubGroupSectionKind.standard, w8),
        layoutKind: TopicHubBentoLayoutKind.wide1Plus4,
        tailColumns: 3,
      );
      expect(r8.length, 2);
      expect((r8[0] as TopicHubBentoRow).layoutKind, TopicHubBentoLayoutKind.wide1Plus4);
      expect((r8[1] as TopicHubBentoRow).layoutKind, TopicHubBentoLayoutKind.narrow1Plus2);
      expect(_flattenAlbumIds(r8).toSet(), w8.map((a) => a.id).toSet());
      expect(_flattenAlbumIds(r8).length, 8);

      // Wide 7 = 5 + 2 (tail batch)
      final w7 = w8.take(7).toList();
      final r7 = buildTopicHubBentoSectionRows(
        section: _section('tier:standard', TopicHubGroupSectionKind.standard, w7),
        layoutKind: TopicHubBentoLayoutKind.wide1Plus4,
        tailColumns: 3,
      );
      expect(r7.length, 2);
      expect((r7[0] as TopicHubBentoRow).layoutKind, TopicHubBentoLayoutKind.wide1Plus4);
      final tail7 = r7[1] as TopicHubAlbumBatchRow;
      expect(tail7.mixedTier, TopicHubMixedRowTier.small);
      expect(tail7.explicitColumns, 3);
      expect(tail7.albums.length, 2);
      expect(_flattenAlbumIds(r7).toSet(), w7.map((a) => a.id).toSet());

      // Wide 9 with qualified primary at index 3 of remainder (overall index 8)
      final w9 = [
        _album('a0', workCount: 3, totalReadSeconds: 100),
        for (var i = 1; i < 8; i++) _album('a$i', workCount: 1),
        _album('a8', workCount: 4, totalReadSeconds: 50),
      ];
      final r9 = buildTopicHubBentoSectionRows(
        section: _section('tier:standard', TopicHubGroupSectionKind.standard, w9),
        layoutKind: TopicHubBentoLayoutKind.wide1Plus4,
        tailColumns: 3,
      );
      expect(r9.length, 3);
      expect((r9[0] as TopicHubBentoRow).layoutKind, TopicHubBentoLayoutKind.wide1Plus4);
      expect((r9[1] as TopicHubBentoRow).layoutKind, TopicHubBentoLayoutKind.narrow1Plus2);
      expect((r9[1] as TopicHubBentoRow).slots.first.album.id, 'a8');
      expect((r9[2] as TopicHubAlbumBatchRow).albums.length, 1);
      expect(_flattenAlbumIds(r9).toSet(), w9.map((a) => a.id).toSet());

      // Narrow 5 = 3 + 2 (tail batch)
      final n5 = [
        for (var i = 0; i < 5; i++) _album('n$i', workCount: i == 0 ? 3 : 1),
      ];
      final r5 = buildTopicHubBentoSectionRows(
        section: _section('tier:standard', TopicHubGroupSectionKind.standard, n5),
        layoutKind: TopicHubBentoLayoutKind.narrow1Plus2,
        tailColumns: 2,
      );
      expect(r5.length, 2);
      expect((r5[0] as TopicHubBentoRow).layoutKind, TopicHubBentoLayoutKind.narrow1Plus2);
      expect((r5[1] as TopicHubAlbumBatchRow).albums.length, 2);
      expect(_flattenAlbumIds(r5).toSet(), n5.map((a) => a.id).toSet());
    });
  });

  group('buildTopicHubFlatRows Bento integration', () {
    test('enableBento false is unchanged; true skips ineligible & null cfg', () {
      final standard = _section(
        'tier:standard',
        TopicHubGroupSectionKind.standard,
        [for (var i = 0; i < 5; i++) _album('std_$i', workCount: 3)],
      );
      final bypassed = _section(
        'src:bypass',
        TopicHubGroupSectionKind.sourceCategory,
        [for (var i = 0; i < 3; i++) _album('byp_$i', workCount: 2)],
        sectionStyleId: 'custom_override',
      );
      final longTail = _section(
        'tier:long_tail',
        TopicHubGroupSectionKind.longTail,
        [for (var i = 0; i < 4; i++) _album('lt_$i', workCount: 1)],
      );
      final smallBucket = _section(
        'wc:small',
        TopicHubGroupSectionKind.manualBucket,
        [for (var i = 0; i < 3; i++) _album('sm_$i', workCount: 1)],
      );
      final plan = TopicHubGroupingPlan(
        mode: TopicHubGroupingMode.smart,
        strategy: TopicHubGroupingStrategy.smartTiers,
        activated: true,
        totalInputAlbums: 15,
        zeroReadRatio: 0,
        sections: [standard, bypassed, longTail, smallBucket],
      );

      final baseline = buildTopicHubFlatRows(
        plan,
        columnsForKind: (_) => 2,
        expandedSectionIds: const {'tier:long_tail'},
      );
      final disabled = buildTopicHubFlatRows(
        plan,
        columnsForKind: (_) => 2,
        expandedSectionIds: const {'tier:long_tail'},
        enableBento: false,
        bentoConfigForSection: (_) => (
          layoutKind: TopicHubBentoLayoutKind.wide1Plus4,
          tailColumns: 3,
        ),
      );
      expect(disabled.length, baseline.length);
      expect(disabled.whereType<TopicHubBentoRow>(), isEmpty);

      final bentoRows = buildTopicHubFlatRows(
        plan,
        columnsForKind: (_) => 2,
        expandedSectionIds: const {'tier:long_tail'},
        enableBento: true,
        bentoConfigForSection: (s) => s.id == 'src:bypass'
            ? null
            : (layoutKind: TopicHubBentoLayoutKind.wide1Plus4, tailColumns: 3),
      );
      final bentos = bentoRows.whereType<TopicHubBentoRow>().toList();
      expect(bentos.length, 1);
      expect(bentos.single.sectionId, 'tier:standard');
      // Bypassed section falls back to normal batch rows (2 + 1).
      final bypassBatches = bentoRows
          .whereType<TopicHubAlbumBatchRow>()
          .where((r) => r.sectionId == 'src:bypass')
          .toList();
      expect(bypassBatches.length, 2);
      // Long tail still emits chip batch row.
      expect(bentoRows.whereType<TopicHubChipBatchRow>().length, 1);
      // Small bucket stays regular batch rows.
      expect(
        bentoRows
            .whereType<TopicHubAlbumBatchRow>()
            .where((r) => r.sectionId == 'wc:small')
            .length,
        2,
      );
      expect(_flattenAlbumIds(bentoRows).length, 15);
    });
  });
}
