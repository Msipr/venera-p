import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';

TopicWorkItem _work(
  String key, {
  int readSeconds = 0,
  int? lastReadAtMs,
  int? addedAtMs,
  bool finished = false,
  bool reading = false,
  bool inFavorite = false,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: ['src@$key'],
  totalReadSeconds: readSeconds,
  lastReadAtMs: lastReadAtMs,
  addedAtMs: addedAtMs,
  inFavorite: inFavorite,
  readProgress: finished
      ? TopicReadProgress.finished
      : (reading ? TopicReadProgress.reading : TopicReadProgress.unread),
);

TopicAlbum _album(
  String id,
  String title, {
  TopicKind kind = TopicKind.tag,
  List<TopicWorkItem>? works,
  int workCount = 1,
  int totalReadSeconds = 0,
  int? lastActivityMs,
  bool isPinned = false,
}) {
  final list =
      works ??
      [
        for (var i = 0; i < workCount; i++)
          _work(
            '$id-$i',
            readSeconds: workCount == 0 ? 0 : totalReadSeconds ~/ workCount,
            lastReadAtMs: lastActivityMs,
          ),
      ];
  return TopicAlbum(
    id: id,
    title: title,
    kind: kind,
    works: list,
    totalReadSeconds: totalReadSeconds,
    lastActivityMs: lastActivityMs,
    isPinned: isPinned,
  );
}

void _expectExactOnce(TopicHubGroupingPlan plan, List<TopicAlbum> input) {
  final ids = [for (final s in plan.sections) ...s.albums.map((a) => a.id)];
  expect(ids.length, input.length);
  expect(ids.toSet().length, ids.length);
  expect(ids.toSet(), input.map((a) => a.id).toSet());
  expect(plan.totalInputAlbums, input.length);
}

Map<String, List<String>> _sectionIds(TopicHubGroupingPlan plan) => {
  for (final s in plan.sections) s.id: [for (final a in s.albums) a.id],
};

void main() {
  group('TopicScopeConfig 14-7a fields & enum completeness', () {
    test('defaults, sanitization, copyWith reset, and JSON round-trip', () {
      const defaults = TopicScopeConfig();
      expect(defaults.hubWorkCountThresholds, isEmpty);
      expect(defaults.directoryColumns, 0);
      expect(defaults.directoryShowCovers, isTrue);
      expect(defaults.showHubGroupIndexBar, isNull);

      final configured = defaults.copyWith(
        hubWorkCountThresholds: [50, 10, 20, 10, 0, -5, 50],
        directoryColumns: 9,
        directoryShowCovers: false,
        showHubGroupIndexBar: true,
      );
      expect(configured.hubWorkCountThresholds, [10, 20, 50]);
      expect(configured.directoryColumns, 4);
      expect(configured.directoryShowCovers, isFalse);
      expect(configured.showHubGroupIndexBar, isTrue);

      final roundTripped = TopicScopeConfig.fromJson(configured.toJson());
      expect(roundTripped.hubWorkCountThresholds, [10, 20, 50]);
      expect(roundTripped.directoryColumns, 4);
      expect(roundTripped.directoryShowCovers, isFalse);
      expect(roundTripped.showHubGroupIndexBar, isTrue);

      final disabledIndexBar = roundTripped.copyWith(
        directoryColumns: -3,
        showHubGroupIndexBar: false,
      );
      expect(disabledIndexBar.directoryColumns, 0);
      expect(disabledIndexBar.showHubGroupIndexBar, isFalse);
      expect(
        TopicScopeConfig.fromJson(
          disabledIndexBar.toJson(),
        ).showHubGroupIndexBar,
        isFalse,
      );

      final resetIndexBar = disabledIndexBar.copyWith(
        showHubGroupIndexBar: null,
      );
      expect(resetIndexBar.showHubGroupIndexBar, isNull);
      expect(
        TopicScopeConfig.fromJson(resetIndexBar.toJson()).showHubGroupIndexBar,
        isNull,
      );

      final corrupt = TopicScopeConfig.fromJson({
        'hubWorkCountThresholds': [100, 'bad', 0, -1, 5, 20.0, true, 5],
        'directoryColumns': 'wide',
        'directoryShowCovers': false,
        'showHubGroupIndexBar': 'yes',
      });
      expect(corrupt.hubWorkCountThresholds, [5, 20, 100]);
      expect(corrupt.directoryColumns, 0);
      expect(corrupt.directoryShowCovers, isFalse);
      expect(corrupt.showHubGroupIndexBar, isNull);

      final clampedFromJson = TopicScopeConfig.fromJson({
        'directoryColumns': -2,
      });
      expect(clampedFromJson.directoryColumns, 0);
      expect(
        TopicScopeConfig.fromJson({'directoryColumns': 7}).directoryColumns,
        4,
      );
      expect(
        TopicScopeConfig.fromJson({'directoryColumns': 3}).directoryColumns,
        3,
      );
    });

    test('new enum values round-trip and sort lists partition all values', () {
      for (final mode in TopicHubGroupingMode.values) {
        final cfg = TopicScopeConfig(hubGroupingMode: mode);
        expect(TopicScopeConfig.fromJson(cfg.toJson()).hubGroupingMode, mode);
      }
      expect(kPrimaryTopicHubAlbumSorts.length, 4);
      expect(kSecondaryTopicHubAlbumSorts, contains(TopicHubAlbumSort.nameAsc));
      final allSorts = [
        ...kPrimaryTopicHubAlbumSorts,
        ...kSecondaryTopicHubAlbumSorts,
      ];
      expect(allSorts.toSet(), TopicHubAlbumSort.values.toSet());
      expect(allSorts.length, TopicHubAlbumSort.values.length);
    });
  });

  group('Scheme A A-Z sort key, bucket id, nameAsc & byNameAz', () {
    final nowMs = DateTime(2026, 12, 30, 12, 0).millisecondsSinceEpoch;

    test('bucket and sort key resolution handles English, digits, translated tags, and CJK', () {
      final eng = _album('auto:tag:apple', 'apple');
      final upper = _album('auto:tag:Banana', 'Banana');
      final digit = _album('auto:tag:2026', '2026');
      final translatedWithRawTitle = _album(
        'auto:tag:schoolgirl uniform',
        'schoolgirl uniform',
      );
      final translatedWithRawId = _album('auto:tag:catgirl', '猫娘');
      final pureCjk = _album(
        'custom:1',
        '原创合集',
        kind: TopicKind.custom,
      );

      expect(resolveTopicAlbumAzBucketId(eng), 'az:A');
      expect(resolveTopicAlbumAzSortKey(eng), 'apple');
      expect(resolveTopicAlbumAzBucketId(upper), 'az:B');
      expect(resolveTopicAlbumAzSortKey(upper), 'banana');
      expect(resolveTopicAlbumAzBucketId(digit), 'az:0-9');
      expect(resolveTopicAlbumAzSortKey(digit), '2026');

      expect(
        resolveTopicAlbumAzBucketId(
          translatedWithRawTitle,
          displayTitle: '校服',
        ),
        'az:S',
      );
      expect(
        resolveTopicAlbumAzSortKey(
          translatedWithRawTitle,
          displayTitle: '校服',
        ),
        'schoolgirl uniform',
      );

      expect(
        resolveTopicAlbumAzBucketId(translatedWithRawId, displayTitle: '猫娘'),
        'az:C',
      );
      expect(
        resolveTopicAlbumAzSortKey(translatedWithRawId, displayTitle: '猫娘'),
        'catgirl',
      );

      expect(resolveTopicAlbumAzBucketId(pureCjk), 'az:#');
      expect(resolveTopicAlbumAzSortKey(pureCjk), '原创合集');
    });

    test('nameAsc starts at A and does not hoist pinned albums above A', () {
      final zPinned = _album('auto:tag:zeta', 'zeta', isPinned: true);
      final a = _album('auto:tag:alpha', 'alpha');
      final sTrans = _album(
        'auto:tag:schoolgirl uniform',
        'schoolgirl uniform',
      );
      final cRawId = _album('auto:tag:catgirl', '猫娘');
      final numAlbum = _album('auto:tag:100th', '100th');
      final cjk = _album('custom:zh', '精选集', kind: TopicKind.custom);

      final displayMap = {
        sTrans.id: '校服',
        cRawId.id: '猫娘',
      };
      final sorted = sortTopicHubAlbums(
        [zPinned, cjk, numAlbum, sTrans, cRawId, a],
        TopicHubAlbumSort.nameAsc,
        nowMs: nowMs,
        titleOf: (album) => displayMap[album.id] ?? album.title,
      );
      expect(
        sorted.map((e) => e.id).toList(),
        [a.id, cRawId.id, sTrans.id, zPinned.id, numAlbum.id, cjk.id],
      );

      final dirBuckets = buildTopicHubDirectoryBuckets(
        sorted,
        sort: TopicHubAlbumSort.nameAsc,
        nowMs: nowMs,
      );
      expect(dirBuckets.map((b) => b.id).toList(), [
        'az:A',
        'az:C',
        'az:S',
        'az:Z',
        'az:0-9',
        'az:#',
      ]);
    });

    test('byNameAz satisfies exact-once, omits empty buckets, respects sort', () {
      final a2 = _album('auto:tag:apricot', 'apricot', workCount: 10);
      final a1 = _album('auto:tag:apple', 'apple', workCount: 2);
      final s = _album('auto:tag:schoolgirl uniform', 'schoolgirl uniform');
      final numAlbum = _album('auto:tag:7s', '7s');
      final zh = _album('custom:zh', '中文专题', kind: TopicKind.custom);
      final input = [zh, a2, numAlbum, s, a1];

      final defaultPlan = buildTopicHubGroupingPlan(
        albums: input,
        totalTabAlbumCount: input.length,
        mode: TopicHubGroupingMode.byNameAz,
        nowMs: nowMs,
        titleOf: (album) => album.id == s.id ? '校服' : album.title,
      );
      _expectExactOnce(defaultPlan, input);
      expect(defaultPlan.strategy, TopicHubGroupingStrategy.manualBuckets);
      expect(defaultPlan.activated, isTrue);
      expect(defaultPlan.sections.map((sec) => sec.id).toList(), [
        'az:A',
        'az:S',
        'az:0-9',
        'az:#',
      ]);
      expect(_sectionIds(defaultPlan)['az:A'], [a1.id, a2.id]);

      final workCountPlan = buildTopicHubGroupingPlan(
        albums: input,
        totalTabAlbumCount: input.length,
        mode: TopicHubGroupingMode.byNameAz,
        nowMs: nowMs,
        sort: TopicHubAlbumSort.workCount,
        titleOf: (album) => album.id == s.id ? '校服' : album.title,
      );
      _expectExactOnce(workCountPlan, input);
      expect(_sectionIds(workCountPlan)['az:A'], [a2.id, a1.id]);
    });
  });

  group('byCalendarPeriod', () {
    test('buckets local calendar weeks, current month, past 6 months, earlier, unknown', () {
      // Wednesday 2026-12-30 12:00 local time
      final nowLocal = DateTime(2026, 12, 30, 12, 0);
      final nowMs = nowLocal.millisecondsSinceEpoch;
      int ms(int y, int m, int d, [int h = 12]) =>
          DateTime(y, m, d, h).millisecondsSinceEpoch;

      final thisWeek = _album('this_week', 'TW', lastActivityMs: ms(2026, 12, 28, 0));
      final lastWeek = _album('last_week', 'LW', lastActivityMs: ms(2026, 12, 21, 0));
      final thisMonth = _album('this_month', 'TM', lastActivityMs: ms(2026, 12, 1, 0));
      final nov = _album('nov', 'Nov', lastActivityMs: ms(2026, 11, 15));
      final jun = _album('jun', 'Jun', lastActivityMs: ms(2026, 6, 1));
      final earlier = _album('earlier', 'May', lastActivityMs: ms(2026, 5, 31, 23));
      final unknown = _album('unknown', 'Unknown', lastActivityMs: 0);

      final input = [unknown, earlier, jun, nov, thisMonth, lastWeek, thisWeek];
      final plan = buildTopicHubGroupingPlan(
        albums: input,
        totalTabAlbumCount: input.length,
        mode: TopicHubGroupingMode.byCalendarPeriod,
        nowMs: nowMs,
      );
      _expectExactOnce(plan, input);
      expect(plan.sections.map((s) => s.id).toList(), [
        'cal:this_week',
        'cal:last_week',
        'cal:this_month',
        'cal:month:2026-11',
        'cal:month:2026-06',
        'cal:earlier',
        'cal:unknown',
      ]);
    });

    test('omits cal:this_month when covered by week buckets and respects recentlyAdded', () {
      // Wednesday 2026-12-02 12:00 local time
      final nowMs = DateTime(2026, 12, 2, 12, 0).millisecondsSinceEpoch;
      int ms(int y, int m, int d) => DateTime(y, m, d, 12).millisecondsSinceEpoch;

      final a = _album(
        'a',
        'A',
        works: [
          _work('w1', lastReadAtMs: ms(2026, 11, 10), addedAtMs: ms(2026, 11, 30)),
        ],
        lastActivityMs: ms(2026, 11, 10),
      );
      final b = _album(
        'b',
        'B',
        works: [
          _work('w2', lastReadAtMs: ms(2026, 12, 1), addedAtMs: ms(2026, 11, 25)),
        ],
        lastActivityMs: ms(2026, 12, 1),
      );
      final c = _album(
        'c',
        'C',
        works: [
          _work('w3', lastReadAtMs: ms(2026, 12, 1), addedAtMs: ms(2026, 11, 20)),
        ],
        lastActivityMs: ms(2026, 12, 1),
      );

      final addedPlan = buildTopicHubGroupingPlan(
        albums: [a, b, c],
        totalTabAlbumCount: 3,
        mode: TopicHubGroupingMode.byCalendarPeriod,
        nowMs: nowMs,
        sort: TopicHubAlbumSort.recentlyAdded,
      );
      _expectExactOnce(addedPlan, [a, b, c]);
      expect(addedPlan.sections.map((s) => s.id).toList(), [
        'cal:this_week',
        'cal:last_week',
        'cal:month:2026-11',
      ]);
      expect(_sectionIds(addedPlan), {
        'cal:this_week': ['a'],
        'cal:last_week': ['b'],
        'cal:month:2026-11': ['c'],
      });
    });
  });

  group('byBacklog and custom byWorkCount thresholds', () {
    final nowMs = DateTime(2026, 12, 30, 12, 0).millisecondsSinceEpoch;

    test('byBacklog splits into high (>=5), low (1..4), and clear (0)', () {
      final high = _album(
        'high',
        'High',
        works: [for (var i = 0; i < 5; i++) _work('h$i')],
      );
      final low = _album(
        'low',
        'Low',
        works: [
          _work('l0'),
          _work('l1', readSeconds: 3600, finished: true),
        ],
      );
      final clear = _album(
        'clear',
        'Clear',
        works: [
          _work('c0', readSeconds: 3600, finished: true),
          _work('c1', readSeconds: 600, reading: true, lastReadAtMs: nowMs - 86400000),
        ],
      );
      final input = [clear, low, high];

      final plan = buildTopicHubGroupingPlan(
        albums: input,
        totalTabAlbumCount: input.length,
        mode: TopicHubGroupingMode.byBacklog,
        nowMs: nowMs,
      );
      _expectExactOnce(plan, input);
      expect(_sectionIds(plan), {
        'bl:high': ['high'],
        'bl:low': ['low'],
        'bl:clear': ['clear'],
      });
    });

    test('byWorkCount keeps legacy ids when thresholds are empty', () {
      final input = [
        _album('w20', '20', workCount: 20),
        _album('w5', '5', workCount: 5),
        _album('w2', '2', workCount: 2),
        _album('w1', '1', workCount: 1),
      ];
      final plan = buildTopicHubGroupingPlan(
        albums: input,
        totalTabAlbumCount: input.length,
        mode: TopicHubGroupingMode.byWorkCount,
        nowMs: nowMs,
      );
      _expectExactOnce(plan, input);
      expect(plan.sections.map((s) => s.id).toList(), [
        'wc:large',
        'wc:medium',
        'wc:small',
        'wc:single',
      ]);
    });

    test('byWorkCount supports custom [10, 20, 50] boundaries and 5+ thresholds', () {
      final input = [
        _album('w0', '0', workCount: 0),
        _album('w9', '9', workCount: 9),
        _album('w10', '10', workCount: 10),
        _album('w19', '19', workCount: 19),
        _album('w20', '20', workCount: 20),
        _album('w49', '49', workCount: 49),
        _album('w50', '50', workCount: 50),
      ];
      final plan = buildTopicHubGroupingPlan(
        albums: input,
        totalTabAlbumCount: input.length,
        mode: TopicHubGroupingMode.byWorkCount,
        nowMs: nowMs,
        workCountThresholds: [50, -2, 20, 10, 0, 10],
      );
      _expectExactOnce(plan, input);
      expect(plan.sections.map((s) => s.id).toList(), [
        'wc:custom:50+',
        'wc:custom:20-49',
        'wc:custom:10-19',
        'wc:custom:0-9',
      ]);
      for (final s in plan.sections) {
        expect(s.kind, TopicHubGroupSectionKind.manualBucket);
        expect(s.id, isNot('wc:small'));
        expect(s.id, isNot('wc:single'));
      }
      expect(_sectionIds(plan)['wc:custom:50+'], ['w50']);
      expect(_sectionIds(plan)['wc:custom:20-49']!.toSet(), {'w20', 'w49'});
      expect(_sectionIds(plan)['wc:custom:10-19']!.toSet(), {'w10', 'w19'});
      expect(_sectionIds(plan)['wc:custom:0-9']!.toSet(), {'w0', 'w9'});

      final multi = [
        _album('m3', '3', workCount: 3),
        _album('m5', '5', workCount: 5),
        _album('m10', '10', workCount: 10),
        _album('m20', '20', workCount: 20),
        _album('m50', '50', workCount: 50),
        _album('m100', '100', workCount: 100),
      ];
      final multiPlan = buildTopicHubGroupingPlan(
        albums: multi,
        totalTabAlbumCount: multi.length,
        mode: TopicHubGroupingMode.byWorkCount,
        nowMs: nowMs,
        workCountThresholds: [5, 10, 20, 50, 100],
      );
      _expectExactOnce(multiPlan, multi);
      expect(multiPlan.sections.map((s) => s.id).toList(), [
        'wc:custom:100+',
        'wc:custom:50-99',
        'wc:custom:20-49',
        'wc:custom:10-19',
        'wc:custom:5-9',
        'wc:custom:0-4',
      ]);
    });
  });
}
