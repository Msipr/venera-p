import 'dart:math' as math;

import 'package:venera/foundation/launcher/launcher_config.dart';

/// Pure weighted-random engine for Core Reading (Stage 5A).
/// Zero Flutter UI / DB dependency: fully deterministic
/// under a fixed seed for unit tests.

/// Lightweight candidate input. [key] is the global dedup
/// key, conventionally `'$sourceKey@$id'`.
class HeroRandomCandidate<T> {
  const HeroRandomCandidate({
    required this.key,
    required this.sourceKey,
    this.groupName,
    this.hasProgress = false,
    this.lastReadAt,
    this.totalReadSeconds = 0,
    this.recentShownCount = 0,
    required this.payload,
  });

  final String key;
  final String sourceKey;
  final String? groupName;
  final bool hasProgress;
  final DateTime? lastReadAt;
  final int totalReadSeconds;

  /// Times shown in recent display groups.
  final int recentShownCount;
  final T payload;
}

double _progressFactor(HeroRandomCandidate c, LauncherHomeConfig config) {
  return switch (config.heroRandomProgressWeight) {
    HeroRandomProgressWeight.neutral => 1.0,
    HeroRandomProgressWeight.boostInProgress => c.hasProgress ? 1.8 : 0.8,
    HeroRandomProgressWeight.boostUnread => c.hasProgress ? 0.6 : 1.8,
  };
}

double _recencyFactor(
  HeroRandomCandidate c,
  LauncherHomeConfig config,
  DateTime now,
) {
  final last = c.lastReadAt;
  if (last == null) return 1.0;
  final days = math.max(0.0, now.difference(last).inSeconds / 86400.0);
  return switch (config.heroRandomRecencyWeight) {
    HeroRandomRecencyWeight.neutral => 1.0,
    HeroRandomRecencyWeight.preferDormant =>
      days < 3
          ? 0.15
          : days < 14
          ? 0.8 + 0.7 * (days - 3) / 11
          : 1.5 + math.min(1.0, (days - 14) / 45),
    HeroRandomRecencyWeight.cooldownRecent =>
      days < 1
          ? 0.20
          : days < 7
          ? 0.20 + 0.80 * (days - 1) / 6
          : 1.0 + math.min(0.6, (days - 7) / 38),
    HeroRandomRecencyWeight.preferRecent => days < 7 ? 1.8 : 0.7,
  };
}

double _durationFactor(HeroRandomCandidate c, LauncherHomeConfig config) {
  final sec = math.max(0, c.totalReadSeconds);
  final logTerm = math.log(1 + sec / 300.0);
  return switch (config.heroRandomDurationWeight) {
    HeroRandomDurationWeight.neutral => 1.0,
    HeroRandomDurationWeight.boostHigh => 0.7 + 0.35 * logTerm,
    HeroRandomDurationWeight.boostLow =>
      math.max(0.35, 1.6 / (1.0 + 0.45 * logTerm)),
  };
}

/// Combined weight, floored at 0.01, never NaN / <= 0.
double computeWeight(
  HeroRandomCandidate c,
  LauncherHomeConfig config, {
  required DateTime now,
  required bool applyRepeatFactor,
}) {
  var w =
      _progressFactor(c, config) *
      _recencyFactor(c, config, now) *
      _durationFactor(c, config);
  if (applyRepeatFactor && c.recentShownCount > 0) {
    final rf = config.heroRandomRepeatWeightFactor.clamp(0.1, 2.0);
    w *= math.pow(rf, math.min(c.recentShownCount, 3)).toDouble();
  }
  if (w.isNaN || w.isInfinite) return 0.01;
  return math.max(0.01, w);
}

/// Weighted sampling without replacement.
///
/// Dedups by key (first wins), applies group/source scope
/// filters, then draws [count] items (count <= 0 returns
/// the full pool in weighted order). When repeats are
/// disallowed, unshown candidates are drawn first and any
/// shortfall is filled from shown ones with the repeat
/// factor applied, so the carousel never starves. With
/// source diversity on, each pick decays the remaining
/// same-source weights by x0.55 for this batch.
List<HeroRandomCandidate<T>> selectWeightedBatch<T>(
  List<HeroRandomCandidate<T>> candidates, {
  required LauncherHomeConfig config,
  required int count,
  required int seed,
  DateTime? now,
}) {
  final effectiveNow = now ?? DateTime.now();
  final seen = <String>{};
  final pool = <HeroRandomCandidate<T>>[];
  for (final c in candidates) {
    if (!seen.add(c.key)) continue;
    if (config.heroRandomFavoriteGroups.isNotEmpty &&
        c.groupName != null &&
        !config.heroRandomFavoriteGroups.contains(c.groupName)) {
      continue;
    }
    if (config.heroRandomSourceKeys.isNotEmpty &&
        !config.heroRandomSourceKeys.contains(c.sourceKey)) {
      continue;
    }
    pool.add(c);
  }
  if (pool.isEmpty) return const [];

  final target = count <= 0 ? pool.length : math.min(count, pool.length);
  final rng = math.Random(seed);
  final result = <HeroRandomCandidate<T>>[];
  final sourceDecay = <String, double>{};

  void drawFrom(List<HeroRandomCandidate<T>> sub, int n, bool repeat) {
    final remaining = List.of(sub);
    while (result.length < target && n > 0 && remaining.isNotEmpty) {
      final weights = [
        for (final c in remaining)
          computeWeight(
                c,
                config,
                now: effectiveNow,
                applyRepeatFactor: repeat,
              ) *
              (config.heroRandomSourceDiversity
                  ? (sourceDecay[c.sourceKey] ?? 1.0)
                  : 1.0),
      ];
      final total = weights.fold<double>(0, (a, b) => a + b);
      var roll = rng.nextDouble() * total;
      var idx = remaining.length - 1;
      for (var i = 0; i < remaining.length; i++) {
        roll -= weights[i];
        if (roll <= 0) {
          idx = i;
          break;
        }
      }
      final picked = remaining.removeAt(idx);
      result.add(picked);
      n--;
      if (config.heroRandomSourceDiversity) {
        sourceDecay[picked.sourceKey] = math.max(
          1e-6,
          (sourceDecay[picked.sourceKey] ?? 1.0) * 0.55,
        );
      }
    }
  }

  if (config.heroRandomAllowRepeat) {
    drawFrom(pool, target, true);
  } else {
    final unshown = [
      for (final c in pool)
        if (c.recentShownCount <= 0) c,
    ];
    final shown = [
      for (final c in pool)
        if (c.recentShownCount > 0) c,
    ];
    drawFrom(unshown, target, false);
    if (result.length < target) {
      drawFrom(shown, target - result.length, true);
    }
  }
  return result;
}

/// One item inside a display-group record.
class HeroRandomGroupItem {
  const HeroRandomGroupItem({
    required this.id,
    required this.sourceKey,
    required this.title,
    this.cover = '',
    this.groupName,
  });

  final String id;
  final String sourceKey;
  final String title;
  final String cover;
  final String? groupName;

  String get key => '$sourceKey@$id';

  Map<String, dynamic> toJson() => {
    'id': id,
    'sourceKey': sourceKey,
    'title': title,
    'cover': cover,
    'groupName': groupName,
  };

  factory HeroRandomGroupItem.fromJson(dynamic json) {
    if (json is! Map) {
      return const HeroRandomGroupItem(id: '', sourceKey: '', title: '');
    }
    String s(dynamic v) => v is String ? v : '';
    return HeroRandomGroupItem(
      id: s(json['id']),
      sourceKey: s(json['sourceKey']),
      title: s(json['title']),
      cover: s(json['cover']),
      groupName: json['groupName'] is String ? json['groupName'] as String : null,
    );
  }
}

/// Serializable record of one generated display group
/// (Stage 5B writes these; Stage 6 lists them).
class HeroRandomGroupRecord {
  const HeroRandomGroupRecord({
    required this.id,
    required this.createdAtMs,
    required this.seed,
    this.sourceSummary = '',
    this.items = const [],
  });

  final String id;
  final int createdAtMs;
  final int seed;
  final String sourceSummary;
  final List<HeroRandomGroupItem> items;

  Map<String, dynamic> toJson() => {
    'id': id,
    'createdAtMs': createdAtMs,
    'seed': seed,
    'sourceSummary': sourceSummary,
    'items': items.map((e) => e.toJson()).toList(),
  };

  factory HeroRandomGroupRecord.fromJson(dynamic json) {
    if (json is! Map) {
      return const HeroRandomGroupRecord(id: '', createdAtMs: 0, seed: 0);
    }
    final rawItems = json['items'];
    return HeroRandomGroupRecord(
      id: json['id'] is String ? json['id'] as String : '',
      createdAtMs: json['createdAtMs'] is num
          ? (json['createdAtMs'] as num).toInt()
          : 0,
      seed: json['seed'] is num ? (json['seed'] as num).toInt() : 0,
      sourceSummary: json['sourceSummary'] is String
          ? json['sourceSummary'] as String
          : '',
      items: rawItems is List
          ? [for (final e in rawItems) HeroRandomGroupItem.fromJson(e)]
          : const [],
    );
  }
}

/// Keep at most [limit] newest records (input order is
/// newest-first; limit clamps to >= 0).
List<HeroRandomGroupRecord> trimRecords(
  List<HeroRandomGroupRecord> records,
  int limit,
) {
  if (limit <= 0) return const [];
  return records.length <= limit ? List.of(records) : records.sublist(0, limit);
}

/// Count recent showings per candidate key across records.
Map<String, int> buildRecentShownCounts(List<HeroRandomGroupRecord> records) {
  final counts = <String, int>{};
  for (final record in records) {
    for (final item in record.items) {
      counts[item.key] = (counts[item.key] ?? 0) + 1;
    }
  }
  return counts;
}

/// Settings key for the local-only display-group history
/// (sync-isolated in appdata; never leaves the device).
const heroRandomGroupHistoryPrefsKey = 'heroRandomGroupHistoryPrefs';

/// Parse stored display-group records from a raw settings
/// value. Any malformed shape degrades to an empty list;
/// records without items are dropped.
List<HeroRandomGroupRecord> parseHeroRandomGroupRecords(dynamic raw) {
  try {
    if (raw is! List) return const [];
    final out = <HeroRandomGroupRecord>[];
    for (final e in raw) {
      if (e is! Map) continue;
      final record = HeroRandomGroupRecord.fromJson(e);
      if (record.items.isNotEmpty) out.add(record);
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// Serialize [records] for settings storage, trimmed to
/// [limit] newest entries.
List<Map<String, dynamic>> heroRandomGroupRecordsToJson(
  List<HeroRandomGroupRecord> records,
  int limit,
) => [for (final r in trimRecords(records, limit)) r.toJson()];
