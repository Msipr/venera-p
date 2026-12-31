import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/launcher/hero_random_engine.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/reading_stats.dart';

HeroRandomCandidate<String> cand(
  String key, {
  String source = 'srcA',
  String? group,
  bool progress = false,
  DateTime? lastRead,
  int seconds = 0,
  int shown = 0,
}) => HeroRandomCandidate<String>(
  key: key,
  sourceKey: source,
  groupName: group,
  hasProgress: progress,
  lastReadAt: lastRead,
  totalReadSeconds: seconds,
  recentShownCount: shown,
  payload: key,
);

void main() {
  final now = DateTime(2026, 12, 26, 12);

  group('config fields (Stage 5A)', () {
    test('defaults are dormant in-progress profile', () {
      const c = LauncherHomeConfig();
      expect(c.heroRandomIncludeFavorites, isTrue);
      expect(c.heroRandomIncludeHistory, isTrue);
      expect(c.heroRandomIncludeLocal, isFalse);
      expect(c.heroRandomFavoriteGroups, isEmpty);
      expect(c.heroRandomSourceKeys, isEmpty);
      expect(c.heroRandomProgressWeight, HeroRandomProgressWeight.boostInProgress);
      expect(c.heroRandomRecencyWeight, HeroRandomRecencyWeight.preferDormant);
      expect(c.heroRandomDurationWeight, HeroRandomDurationWeight.neutral);
      expect(c.heroRandomSourceDiversity, isTrue);
      expect(c.heroRandomAllowRepeat, isFalse);
      expect(c.heroRandomRepeatWeightFactor, 0.35);
      expect(c.heroRandomHistoryLimit, 50);
    });

    test('copyWith, json roundtrip, clamp, illegal fallback', () {
      const c = LauncherHomeConfig();
      final changed = c.copyWith(
        heroRandomIncludeLocal: true,
        heroRandomFavoriteGroups: ['G1', 'G2'],
        heroRandomSourceKeys: ['srcA'],
        heroRandomProgressWeight: HeroRandomProgressWeight.boostUnread,
        heroRandomRecencyWeight: HeroRandomRecencyWeight.cooldownRecent,
        heroRandomDurationWeight: HeroRandomDurationWeight.boostHigh,
        heroRandomAllowRepeat: true,
        heroRandomRepeatWeightFactor: 99,
        heroRandomHistoryLimit: 9999,
      );
      expect(changed.heroRandomRepeatWeightFactor, 2.0);
      expect(changed.heroRandomHistoryLimit, 200);
      final back = LauncherHomeConfig.fromJson(changed.toJson());
      expect(back.heroRandomIncludeLocal, isTrue);
      expect(back.heroRandomFavoriteGroups, ['G1', 'G2']);
      expect(back.heroRandomSourceKeys, ['srcA']);
      expect(back.heroRandomProgressWeight, HeroRandomProgressWeight.boostUnread);
      expect(back.heroRandomRecencyWeight, HeroRandomRecencyWeight.cooldownRecent);
      expect(back.heroRandomDurationWeight, HeroRandomDurationWeight.boostHigh);
      expect(back.heroRandomAllowRepeat, isTrue);
      expect(back.heroRandomRepeatWeightFactor, 2.0);
      expect(back.heroRandomHistoryLimit, 200);

      final low = c.copyWith(
        heroRandomRepeatWeightFactor: 0.001,
        heroRandomHistoryLimit: 1,
      );
      expect(low.heroRandomRepeatWeightFactor, 0.1);
      expect(low.heroRandomHistoryLimit, 10);

      final illegal = LauncherHomeConfig.fromJson({
        'heroRandomProgressWeight': 'bogus',
        'heroRandomRecencyWeight': 42,
        'heroRandomDurationWeight': null,
        'heroRandomFavoriteGroups': 'notalist',
        'heroRandomSourceKeys': [1, '', 'srcB'],
        'heroRandomRepeatWeightFactor': 'x',
        'heroRandomHistoryLimit': -5,
      });
      expect(illegal.heroRandomProgressWeight,
          HeroRandomProgressWeight.boostInProgress);
      expect(illegal.heroRandomRecencyWeight,
          HeroRandomRecencyWeight.preferDormant);
      expect(illegal.heroRandomDurationWeight, HeroRandomDurationWeight.neutral);
      expect(illegal.heroRandomFavoriteGroups, isEmpty);
      expect(illegal.heroRandomSourceKeys, ['srcB']);
      expect(illegal.heroRandomRepeatWeightFactor, 0.35);
      expect(illegal.heroRandomHistoryLimit, 10);
    });
  });

  group('computeWeight', () {
    test('dormant monotonic: 45d > 10d > unread > just-read', () {
      const config = LauncherHomeConfig();
      double w(HeroRandomCandidate c) =>
          computeWeight(c, config, now: now, applyRepeatFactor: false);
      final d45 = w(cand('a',
          progress: true, lastRead: now.subtract(const Duration(days: 45))));
      final d10 = w(cand('b',
          progress: true, lastRead: now.subtract(const Duration(days: 10))));
      final unread = w(cand('c'));
      final just = w(cand('d',
          progress: true, lastRead: now.subtract(const Duration(hours: 2))));
      expect(d45, greaterThan(d10));
      expect(d10, greaterThan(unread));
      expect(unread, greaterThan(just));
      expect(just, greaterThanOrEqualTo(0.01));
    });

    test('duration boostHigh/boostLow ordering and floor', () {
      final high = LauncherHomeConfig(
        heroRandomDurationWeight: HeroRandomDurationWeight.boostHigh,
      );
      final low = LauncherHomeConfig(
        heroRandomDurationWeight: HeroRandomDurationWeight.boostLow,
      );
      final long = cand('long', seconds: 36000);
      final short = cand('short', seconds: 0);
      expect(
        computeWeight(long, high, now: now, applyRepeatFactor: false),
        greaterThan(computeWeight(short, high, now: now, applyRepeatFactor: false)),
      );
      expect(
        computeWeight(long, low, now: now, applyRepeatFactor: false),
        lessThan(computeWeight(short, low, now: now, applyRepeatFactor: false)),
      );
    });
  });

  group('selectWeightedBatch', () {
    test('allowRepeat false avoids shown, wraps when pool short', () {
      const config = LauncherHomeConfig();
      final pool = [
        for (var i = 0; i < 5; i++) cand('u$i'),
        for (var i = 0; i < 5; i++) cand('s$i', shown: 2),
      ];
      final batch = selectWeightedBatch(pool,
          config: config, count: 5, seed: 7, now: now);
      expect(batch.every((c) => c.recentShownCount == 0), isTrue);

      final short = selectWeightedBatch(pool,
          config: config, count: 8, seed: 7, now: now);
      expect(short.length, 8);
      expect(short.where((c) => c.recentShownCount > 0).length, 3);
      expect(short.map((c) => c.key).toSet().length, 8);
    });

    test('allowRepeat repeat factor Monte Carlo 0.2 vs 1.8', () {
      int shownPicks(double rf) {
        final config = LauncherHomeConfig(
          heroRandomAllowRepeat: true,
          heroRandomSourceDiversity: false,
          heroRandomProgressWeight: HeroRandomProgressWeight.neutral,
          heroRandomRecencyWeight: HeroRandomRecencyWeight.neutral,
          heroRandomRepeatWeightFactor: rf,
        );
        var picks = 0;
        for (var seed = 0; seed < 400; seed++) {
          final pool = [cand('shown', shown: 1), cand('fresh')];
          final batch = selectWeightedBatch(pool,
              config: config, count: 1, seed: seed, now: now);
          if (batch.first.key == 'shown') picks++;
        }
        return picks;
      }

      final low = shownPicks(0.2);
      final high = shownPicks(1.8);
      // Expected ~17% vs ~64% of 400.
      expect(low, lessThan(120));
      expect(high, greaterThan(200));
      expect(high, greaterThan(low * 2));
    });

    test('source diversity spreads 80/10/10 pool', () {
      List<HeroRandomCandidate<String>> pool() => [
            for (var i = 0; i < 80; i++) cand('a$i', source: 'A'),
            for (var i = 0; i < 10; i++) cand('b$i', source: 'B'),
            for (var i = 0; i < 10; i++) cand('c$i', source: 'C'),
          ];
      int minority(bool diversity) {
        final config = LauncherHomeConfig(
          heroRandomSourceDiversity: diversity,
          heroRandomProgressWeight: HeroRandomProgressWeight.neutral,
          heroRandomRecencyWeight: HeroRandomRecencyWeight.neutral,
        );
        var total = 0;
        for (var seed = 0; seed < 60; seed++) {
          final batch = selectWeightedBatch(pool(),
              config: config, count: 10, seed: seed, now: now);
          total += batch.where((c) => c.sourceKey != 'A').length;
        }
        return total;
      }

      expect(minority(true), greaterThan(minority(false)));
    });

    test('duration weighting Monte Carlo', () {
      int longPicks(HeroRandomDurationWeight mode) {
        final config = LauncherHomeConfig(
          heroRandomSourceDiversity: false,
          heroRandomProgressWeight: HeroRandomProgressWeight.neutral,
          heroRandomRecencyWeight: HeroRandomRecencyWeight.neutral,
          heroRandomDurationWeight: mode,
        );
        var picks = 0;
        for (var seed = 0; seed < 400; seed++) {
          final pool = [cand('long', seconds: 36000), cand('short')];
          final batch = selectWeightedBatch(pool,
              config: config, count: 1, seed: seed, now: now);
          if (batch.first.key == 'long') picks++;
        }
        return picks;
      }

      expect(longPicks(HeroRandomDurationWeight.boostHigh),
          greaterThan(longPicks(HeroRandomDurationWeight.boostLow)));
    });

    test('filters, dedup, empty, count 0 full', () {
      const config = LauncherHomeConfig(
        heroRandomFavoriteGroups: ['G1'],
        heroRandomSourceKeys: ['srcA'],
      );
      final pool = [
        cand('a', group: 'G1'),
        cand('a', group: 'G1'),
        cand('b', group: 'G2'),
        cand('c', source: 'srcB', group: 'G1'),
        cand('d'), // no group: group filter does not apply
      ];
      final batch = selectWeightedBatch(pool,
          config: config, count: 0, seed: 1, now: now);
      expect(batch.map((c) => c.key).toSet(), {'a', 'd'});
      expect(
        selectWeightedBatch<String>(const [],
            config: config, count: 5, seed: 1, now: now),
        isEmpty,
      );
    });
  });

  group('group records', () {
    test('serialize, trim, shown counts', () {
      final records = [
        for (var i = 0; i < 5; i++)
          HeroRandomGroupRecord(
            id: 'r$i',
            createdAtMs: 1000 + i,
            seed: i,
            sourceSummary: 'mixed',
            items: const [
              HeroRandomGroupItem(
                  id: '1', sourceKey: 'srcA', title: 'T1', cover: 'c'),
              HeroRandomGroupItem(id: '2', sourceKey: 'srcB', title: 'T2'),
            ],
          ),
      ];
      final back = HeroRandomGroupRecord.fromJson(records.first.toJson());
      expect(back.id, 'r0');
      expect(back.items.length, 2);
      expect(back.items.first.key, 'srcA@1');
      expect(trimRecords(records, 3).length, 3);
      expect(trimRecords(records, 50).length, 5);
      final counts = buildRecentShownCounts(records);
      expect(counts['srcA@1'], 5);
      expect(counts['srcB@2'], 5);
    });
  });

  test('reading seconds uninitialized returns empty map', () {
    expect(ReadingStatsManager().getAllComicReadingSeconds(), isEmpty);
  });
}
