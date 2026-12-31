import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';

TopicWorkItem _work(String key) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: '',
);

TopicAlbum _album(
  String id, {
  TopicKind kind = TopicKind.author,
  int works = 1,
  int seconds = 0,
  bool isPinned = false,
}) => TopicAlbum(
  id: id,
  title: 'Album $id',
  kind: kind,
  works: [for (var i = 0; i < works; i++) _work('$id@$i')],
  totalReadSeconds: seconds,
  isPinned: isPinned,
);

TopicHubGroupSection _section(
  String id,
  TopicHubGroupSectionKind kind, {
  List<TopicAlbum> albums = const [],
}) => TopicHubGroupSection(id: id, kind: kind, albums: albums);

void main() {
  const now = 1700000000000;

  test('TopicScopeConfig.mixedSizeGridInGrouping default and JSON round-trip', () {
    const defaults = TopicScopeConfig();
    expect(defaults.mixedSizeGridInGrouping, isFalse);
    expect(defaults.toJson()['mixedSizeGridInGrouping'], isFalse);

    final enabled = defaults.copyWith(mixedSizeGridInGrouping: true);
    expect(enabled.mixedSizeGridInGrouping, isTrue);
    final json = enabled.toJson();
    expect(json['mixedSizeGridInGrouping'], isTrue);
    expect(
      TopicScopeConfig.fromJson(json).mixedSizeGridInGrouping,
      isTrue,
    );

    final disabled = enabled.copyWith(mixedSizeGridInGrouping: false);
    expect(disabled.mixedSizeGridInGrouping, isFalse);
    expect(
      TopicScopeConfig.fromJson(disabled.toJson()).mixedSizeGridInGrouping,
      isFalse,
    );

    // Legacy payloads missing the key default to false.
    expect(
      TopicScopeConfig.fromJson(const {}).mixedSizeGridInGrouping,
      isFalse,
    );
  });

  test('classifyTopicHubMixedTier prioritizes section weight over work count', () {
    final rtLong = _section('rt:long', TopicHubGroupSectionKind.manualBucket);
    expect(
      classifyTopicHubMixedTier(rtLong, _album('l2', works: 2, seconds: 12000)),
      TopicHubMixedRowTier.large,
    );
    expect(
      classifyTopicHubMixedTier(rtLong, _album('l1', works: 1, seconds: 12000)),
      TopicHubMixedRowTier.small,
    );
    expect(
      classifyTopicHubMixedTier(
        rtLong,
        _album('l1p', works: 1, seconds: 12000, isPinned: true),
      ),
      TopicHubMixedRowTier.large,
    );

    final rtMedium = _section('rt:medium', TopicHubGroupSectionKind.manualBucket);
    expect(
      classifyTopicHubMixedTier(rtMedium, _album('m3', works: 3, seconds: 3600)),
      TopicHubMixedRowTier.large,
    );
    expect(
      classifyTopicHubMixedTier(rtMedium, _album('m2', works: 2, seconds: 3600)),
      TopicHubMixedRowTier.small,
    );
    expect(
      classifyTopicHubMixedTier(rtMedium, _album('m1', works: 1, seconds: 3600)),
      TopicHubMixedRowTier.small,
    );
    expect(
      classifyTopicHubMixedTier(
        rtMedium,
        _album('m1p', works: 1, seconds: 3600, isPinned: true),
      ),
      TopicHubMixedRowTier.large,
    );

    for (final id in ['rt:light', 'rt:unread', 'ra:earlier', 'ra:none']) {
      final sec = _section(id, TopicHubGroupSectionKind.manualBucket);
      for (var w = 1; w <= 5; w++) {
        expect(
          classifyTopicHubMixedTier(sec, _album('${id}_$w', works: w)),
          TopicHubMixedRowTier.small,
          reason: '$id works=$w',
        );
      }
      expect(
        classifyTopicHubMixedTier(sec, _album('${id}_6', works: 6)),
        TopicHubMixedRowTier.large,
        reason: '$id works=6',
      );
      expect(
        classifyTopicHubMixedTier(
          sec,
          _album('${id}_1p', works: 1, isPinned: true),
        ),
        TopicHubMixedRowTier.large,
        reason: '$id pinned=true',
      );
    }

    // Standard and sourceCategory follow the default >=3 threshold.
    for (final kind in [
      TopicHubGroupSectionKind.standard,
      TopicHubGroupSectionKind.sourceCategory,
    ]) {
      final sec = _section('s:${kind.name}', kind);
      expect(
        classifyTopicHubMixedTier(sec, _album('s2', works: 2)),
        TopicHubMixedRowTier.small,
      );
      expect(
        classifyTopicHubMixedTier(sec, _album('s3', works: 3)),
        TopicHubMixedRowTier.large,
      );
    }
  });

  test('isTopicHubSectionEligibleForMixedGrid whitelist and exclusions', () {
    expect(
      isTopicHubSectionEligibleForMixedGrid(
        _section('tier:standard', TopicHubGroupSectionKind.standard),
      ),
      isTrue,
    );
    expect(
      isTopicHubSectionEligibleForMixedGrid(
        _section('src:a:b', TopicHubGroupSectionKind.sourceCategory),
      ),
      isTrue,
    );
    for (final id in [
      'rt:long',
      'rt:medium',
      'rt:light',
      'rt:unread',
      'wc:large',
      'wc:medium',
      'ra:week',
      'ra:month',
      'ra:earlier',
      'ra:none',
    ]) {
      expect(
        isTopicHubSectionEligibleForMixedGrid(
          _section(id, TopicHubGroupSectionKind.manualBucket),
        ),
        isTrue,
        reason: id,
      );
    }
    expect(
      isTopicHubSectionEligibleForMixedGrid(
        _section('wc:small', TopicHubGroupSectionKind.manualBucket),
      ),
      isFalse,
    );
    expect(
      isTopicHubSectionEligibleForMixedGrid(
        _section('wc:single', TopicHubGroupSectionKind.manualBucket),
      ),
      isFalse,
    );
    expect(
      isTopicHubSectionEligibleForMixedGrid(
        _section('tier:compact', TopicHubGroupSectionKind.compactShowcase),
      ),
      isFalse,
    );
    expect(
      isTopicHubSectionEligibleForMixedGrid(
        _section('tier:featured', TopicHubGroupSectionKind.featured),
      ),
      isFalse,
    );
    expect(
      isTopicHubSectionEligibleForMixedGrid(
        _section('tier:long_tail', TopicHubGroupSectionKind.longTail),
      ),
      isFalse,
    );
    expect(
      isTopicHubSectionEligibleForMixedGrid(
        _section('flat', TopicHubGroupSectionKind.flat),
      ),
      isFalse,
    );
  });

  test('computeTopicHubMixedGridColumns responsive matrix and hard bounds', () {
    const widths = [280.0, 360.0, 420.0, 600.0, 768.0, 1024.0];
    for (final width in widths) {
      final usable = math.max(120.0, width - 24.0);
      final bySize = <TopicHubCardSize, ({int largeCols, int smallCols})>{};
      for (final size in TopicHubCardSize.values) {
        final cols = computeTopicHubMixedGridColumns(width: width, size: size);
        bySize[size] = cols;
        final largeW = (usable - (cols.largeCols - 1) * 12.0) / cols.largeCols;
        final smallW = (usable - (cols.smallCols - 1) * 10.0) / cols.smallCols;
        expect(cols.largeCols, inInclusiveRange(1, 6), reason: '$width $size');
        expect(cols.smallCols, inInclusiveRange(1, 8), reason: '$width $size');
        if (width >= 320.0) {
          expect(cols.largeCols, greaterThanOrEqualTo(2), reason: '$width $size');
          expect(largeW, lessThanOrEqualTo(285.0), reason: '$width $size');
        }
        if (width >= 360.0) {
          expect(
            cols.smallCols,
            greaterThan(cols.largeCols),
            reason: '$width $size -> $cols',
          );
          expect(
            smallW,
            greaterThanOrEqualTo(104.0),
            reason: '$width $size smallW=$smallW',
          );
        }
      }
      expect(
        bySize[TopicHubCardSize.compact]!.largeCols,
        greaterThanOrEqualTo(bySize[TopicHubCardSize.standard]!.largeCols),
        reason: 'largeCols monotonic at $width',
      );
      expect(
        bySize[TopicHubCardSize.standard]!.largeCols,
        greaterThanOrEqualTo(bySize[TopicHubCardSize.large]!.largeCols),
        reason: 'largeCols monotonic at $width',
      );
      expect(
        bySize[TopicHubCardSize.compact]!.smallCols,
        greaterThanOrEqualTo(bySize[TopicHubCardSize.standard]!.smallCols),
        reason: 'smallCols monotonic at $width',
      );
      expect(
        bySize[TopicHubCardSize.standard]!.smallCols,
        greaterThanOrEqualTo(bySize[TopicHubCardSize.large]!.smallCols),
        reason: 'smallCols monotonic at $width',
      );
    }

    // Exact responsive matrix checks after ceil-based fitCols fix.
    expect(
      computeTopicHubMixedGridColumns(
        width: 360.0,
        size: TopicHubCardSize.standard,
      ),
      (largeCols: 2, smallCols: 3),
    );
    expect(
      computeTopicHubMixedGridColumns(
        width: 420.0,
        size: TopicHubCardSize.standard,
      ),
      (largeCols: 2, smallCols: 3),
    );
    expect(
      computeTopicHubMixedGridColumns(
        width: 768.0,
        size: TopicHubCardSize.compact,
      ),
      (largeCols: 4, smallCols: 6),
    );
    expect(
      computeTopicHubMixedGridColumns(
        width: 768.0,
        size: TopicHubCardSize.standard,
      ),
      (largeCols: 3, smallCols: 5),
    );
    expect(
      computeTopicHubMixedGridColumns(
        width: 768.0,
        size: TopicHubCardSize.large,
      ),
      (largeCols: 3, smallCols: 4),
    );
    expect(
      computeTopicHubMixedGridColumns(
        width: 1024.0,
        size: TopicHubCardSize.compact,
      ),
      (largeCols: 6, smallCols: 8),
    );
    expect(
      computeTopicHubMixedGridColumns(
        width: 1024.0,
        size: TopicHubCardSize.standard,
      ),
      (largeCols: 5, smallCols: 7),
    );
    expect(
      computeTopicHubMixedGridColumns(
        width: 1024.0,
        size: TopicHubCardSize.large,
      ),
      (largeCols: 4, smallCols: 6),
    );

    // Wide screens expose real column-count scaling on both tiers.
    for (final w in [768.0, 1024.0]) {
      final compact = computeTopicHubMixedGridColumns(
        width: w,
        size: TopicHubCardSize.compact,
      );
      final large = computeTopicHubMixedGridColumns(
        width: w,
        size: TopicHubCardSize.large,
      );
      expect(
        compact.largeCols,
        greaterThan(large.largeCols),
        reason: 'w=$w compact=$compact large=$large',
      );
      expect(
        compact.smallCols,
        greaterThan(large.smallCols),
        reason: 'w=$w compact=$compact large=$large',
      );
    }
  });

  test('buildTopicHubFlatRows mixed grid ordering, completeness, and zero regression', () {
    final albums = [
      // rt:long (>= 10800s)
      _album('long_l1', works: 4, seconds: 12000),
      _album('long_s1', works: 1, seconds: 11500),
      _album('long_l2', works: 2, seconds: 11000),
      // rt:medium (1800..10799s)
      _album('med_l1', works: 5, seconds: 5000),
      _album('med_s1', works: 2, seconds: 4500),
      _album('med_p1', works: 1, seconds: 4000, isPinned: true),
      _album('med_s2', works: 1, seconds: 3500),
      _album('med_l2', works: 3, seconds: 3000),
      // rt:unread (0s)
      _album('unr_l1', works: 7, seconds: 0),
      _album('unr_s1', works: 5, seconds: 0),
      _album('unr_s2', works: 3, seconds: 0),
      _album('unr_s3', works: 1, seconds: 0),
    ];

    final plan = buildTopicHubGroupingPlan(
      albums: albums,
      totalTabAlbumCount: albums.length,
      mode: TopicHubGroupingMode.byReadTime,
      nowMs: now,
    );

    // Default (disabled) keeps every batch row un-tiered and identical to legacy behavior.
    final baseline = buildTopicHubFlatRows(
      plan,
      columnsForKind: (_) => 2,
      columnsForSection: (_) => 2,
    );
    final disabled = buildTopicHubFlatRows(
      plan,
      columnsForKind: (_) => 2,
      columnsForSection: (_) => 2,
      enableMixedGrid: false,
      mixedColumnsForSection: (_) => (largeCols: 2, smallCols: 3),
    );
    expect(disabled.length, baseline.length);
    for (var i = 0; i < baseline.length; i++) {
      expect(disabled[i].runtimeType, baseline[i].runtimeType);
      if (baseline[i] is TopicHubAlbumBatchRow) {
        final b = baseline[i] as TopicHubAlbumBatchRow;
        final d = disabled[i] as TopicHubAlbumBatchRow;
        expect(d.sectionId, b.sectionId);
        expect(d.albums.map((a) => a.id), b.albums.map((a) => a.id));
        expect(d.mixedTier, isNull);
        expect(d.explicitColumns, isNull);
      }
    }

    // Enabled splits each eligible section into large rows followed by small rows.
    const fixedCols = (largeCols: 2, smallCols: 3);
    final mixed = buildTopicHubFlatRows(
      plan,
      columnsForKind: (_) => 1,
      mixedColumnsForSection: (_) => fixedCols,
      enableMixedGrid: true,
    );

    final emittedIds = <String>[];
    for (final section in plan.sections) {
      final batches = mixed
          .whereType<TopicHubAlbumBatchRow>()
          .where((r) => r.sectionId == section.id)
          .toList();
      final expectedLarge = section.albums
          .where(
            (a) =>
                classifyTopicHubMixedTier(section, a) ==
                TopicHubMixedRowTier.large,
          )
          .map((a) => a.id)
          .toList();
      final expectedSmall = section.albums
          .where(
            (a) =>
                classifyTopicHubMixedTier(section, a) ==
                TopicHubMixedRowTier.small,
          )
          .map((a) => a.id)
          .toList();

      var seenSmall = false;
      final actualLarge = <String>[];
      final actualSmall = <String>[];
      for (final row in batches) {
        if (row.mixedTier == TopicHubMixedRowTier.large) {
          expect(seenSmall, isFalse, reason: '${section.id} large after small');
          expect(row.explicitColumns, fixedCols.largeCols);
          expect(row.albums.length, lessThanOrEqualTo(fixedCols.largeCols));
          actualLarge.addAll(row.albums.map((a) => a.id));
        } else {
          seenSmall = true;
          expect(row.mixedTier, TopicHubMixedRowTier.small);
          expect(row.explicitColumns, fixedCols.smallCols);
          expect(row.albums.length, lessThanOrEqualTo(fixedCols.smallCols));
          actualSmall.addAll(row.albums.map((a) => a.id));
        }
      }
      expect(actualLarge, expectedLarge, reason: '${section.id} large order');
      expect(actualSmall, expectedSmall, reason: '${section.id} small order');
      emittedIds.addAll(actualLarge);
      emittedIds.addAll(actualSmall);
    }

    // No dropped or duplicated albums across the entire projection.
    expect(emittedIds.length, albums.length);
    expect(emittedIds.toSet(), albums.map((a) => a.id).toSet());
  });

  test('excluded sections never emit mixed tiers even when enableMixedGrid is true', () {
    final plan = TopicHubGroupingPlan(
      mode: TopicHubGroupingMode.smart,
      strategy: TopicHubGroupingStrategy.smartTiers,
      activated: true,
      totalInputAlbums: 4,
      zeroReadRatio: 0,
      sections: [
        _section(
          'tier:featured',
          TopicHubGroupSectionKind.featured,
          albums: [_album('f1', works: 12), _album('f2', works: 2)],
        ),
        _section(
          'tier:compact',
          TopicHubGroupSectionKind.compactShowcase,
          albums: [_album('c1', works: 2)],
        ),
        _section(
          'wc:small',
          TopicHubGroupSectionKind.manualBucket,
          albums: [_album('ws1', works: 2)],
        ),
        _section(
          'wc:single',
          TopicHubGroupSectionKind.manualBucket,
          albums: [_album('wg1', works: 1)],
        ),
      ],
    );
    final rows = buildTopicHubFlatRows(
      plan,
      columnsForKind: (_) => 2,
      enableMixedGrid: true,
      mixedColumnsForSection: (_) => (largeCols: 2, smallCols: 4),
    );
    for (final row in rows.whereType<TopicHubAlbumBatchRow>()) {
      expect(row.mixedTier, isNull, reason: row.sectionId);
      expect(row.explicitColumns, isNull, reason: row.sectionId);
    }
  });

  test('mixedColumnsForSection returning null falls back cleanly to regular rows', () {
    final albums = [
      _album('med_l1', works: 4, seconds: 4000),
      _album('med_s1', works: 1, seconds: 3500),
      _album('unr_l1', works: 6, seconds: 0),
      _album('unr_s1', works: 2, seconds: 0),
    ];
    final plan = buildTopicHubGroupingPlan(
      albums: albums,
      totalTabAlbumCount: albums.length,
      mode: TopicHubGroupingMode.byReadTime,
      nowMs: now,
    );
    final rows = buildTopicHubFlatRows(
      plan,
      columnsForKind: (_) => 2,
      columnsForSection: (_) => 2,
      enableMixedGrid: true,
      mixedColumnsForSection: (section) =>
          section.id == 'rt:medium' ? (largeCols: 2, smallCols: 3) : null,
    );
    final medRows = rows
        .whereType<TopicHubAlbumBatchRow>()
        .where((r) => r.sectionId == 'rt:medium')
        .toList();
    expect(medRows.any((r) => r.mixedTier == TopicHubMixedRowTier.large), isTrue);
    expect(medRows.any((r) => r.mixedTier == TopicHubMixedRowTier.small), isTrue);

    final unreadRows = rows
        .whereType<TopicHubAlbumBatchRow>()
        .where((r) => r.sectionId == 'rt:unread')
        .toList();
    expect(unreadRows.length, 1);
    expect(unreadRows.single.albums.length, 2);
    expect(unreadRows.single.mixedTier, isNull);
    expect(unreadRows.single.explicitColumns, isNull);
  });
}
