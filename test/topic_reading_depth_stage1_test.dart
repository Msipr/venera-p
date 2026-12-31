import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';

void main() {
  const day = 86400000;
  final nowMs = DateTime(2026, 6, 15, 12, 0).millisecondsSinceEpoch;

  TopicWorkItem work(
    String key, {
    bool inFavorite = false,
    bool inHistory = false,
    bool hasProgress = false,
    int totalReadSeconds = 0,
    int? lastReadAtMs,
    TopicReadProgress readProgress = TopicReadProgress.unread,
    int revisitCount = 0,
    int sessionChunks = 0,
    int? historyEp,
    int? historyPage,
    int? historyMaxPage,
    double? userRating,
    int commentCount = 0,
  }) => TopicWorkItem(
    workKey: key,
    memberKeys: [key],
    title: key,
    inFavorite: inFavorite,
    inHistory: inHistory,
    hasProgress: hasProgress,
    totalReadSeconds: totalReadSeconds,
    lastReadAtMs: lastReadAtMs,
    readProgress: readProgress,
    revisitCount: revisitCount,
    sessionChunks: sessionChunks,
    historyEp: historyEp,
    historyPage: historyPage,
    historyMaxPage: historyMaxPage,
    userRating: userRating,
    commentCount: commentCount,
  );

  group('Phase 14-1 timestamp backfill helpers', () {
    test('normalizeTopicReadTimestampMs filters non-positive and future skew', () {
      expect(normalizeTopicReadTimestampMs(null, nowMs: nowMs), isNull);
      expect(normalizeTopicReadTimestampMs(0, nowMs: nowMs), isNull);
      expect(normalizeTopicReadTimestampMs(-100, nowMs: nowMs), isNull);
      expect(normalizeTopicReadTimestampMs('bad', nowMs: nowMs), isNull);
      expect(normalizeTopicReadTimestampMs(nowMs + 60001, nowMs: nowMs), isNull);
      expect(normalizeTopicReadTimestampMs(nowMs + 60000, nowMs: nowMs), nowMs + 60000);
      expect(normalizeTopicReadTimestampMs(nowMs - day, nowMs: nowMs), nowMs - day);
    });

    test('readReadingStatsFromLocalDb and readSessionMaxLastReadAtFromLocalDb pick max valid ms', () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      db.execute('''
        CREATE TABLE reading_stats (
          source_key TEXT NOT NULL,
          comic_id TEXT NOT NULL,
          total_seconds INTEGER NOT NULL,
          last_read_at INTEGER,
          PRIMARY KEY (source_key, comic_id)
        );
      ''');
      db.execute('''
        CREATE TABLE reading_sessions (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          source_key TEXT NOT NULL,
          comic_id TEXT NOT NULL,
          seconds INTEGER NOT NULL,
          last_read_at INTEGER,
          tags_snapshot TEXT
        );
      ''');

      final t1 = nowMs - 10 * day;
      final t2 = nowMs - 2 * day;
      final tFuture = nowMs + 10 * day;

      db.execute(
        'INSERT INTO reading_stats VALUES (?, ?, ?, ?)',
        ['eh', '100', 420, t1],
      );
      db.execute(
        'INSERT INTO reading_stats VALUES (?, ?, ?, ?)',
        ['eh', '101', 90, 0],
      );
      db.execute(
        'INSERT INTO reading_stats VALUES (?, ?, ?, ?)',
        ['eh', '102', 300, tFuture],
      );

      db.execute(
        'INSERT INTO reading_sessions(source_key, comic_id, seconds, last_read_at) VALUES (?, ?, ?, ?)',
        ['eh', '100', 120, t2],
      );
      db.execute(
        'INSERT INTO reading_sessions(source_key, comic_id, seconds, last_read_at) VALUES (?, ?, ?, ?)',
        ['eh', '100', 60, tFuture],
      );
      db.execute(
        'INSERT INTO reading_sessions(source_key, comic_id, seconds, last_read_at) VALUES (?, ?, ?, ?)',
        ['eh', '101', 90, -5],
      );

      final stats = readReadingStatsFromLocalDb(db, nowMs: nowMs);
      expect(stats.totalSecondsByKey['eh@100'], 420);
      expect(stats.lastReadAtByKey['eh@100'], t1);
      expect(stats.totalSecondsByKey['eh@101'], 90);
      expect(stats.lastReadAtByKey.containsKey('eh@101'), isFalse);
      expect(stats.lastReadAtByKey.containsKey('eh@102'), isFalse);

      final sessions = readSessionMaxLastReadAtFromLocalDb(db, nowMs: nowMs);
      expect(sessions['eh@100'], t2);
      expect(sessions.containsKey('eh@101'), isFalse);

      // Combined max across history / stats / sessions
      final historyAt = nowMs - 5 * day;
      final combined = [
        normalizeTopicReadTimestampMs(historyAt, nowMs: nowMs),
        stats.lastReadAtByKey['eh@100'],
        sessions['eh@100'],
      ].whereType<int>().reduce((a, b) => a > b ? a : b);
      expect(combined, t2);
    });
  });

  group('Phase 14-1 topicWorkDepth boundary matrix', () {
    test('classifies unread, finished, skimmed, dormant and reading exclusively', () {
      final samples = <String, (TopicWorkItem, TopicWorkDepth)>{
        'unread': (work('eh@unread', inFavorite: true), TopicWorkDepth.unread),
        'finished': (
          work(
            'eh@finished',
            inHistory: true,
            hasProgress: true,
            totalReadSeconds: 30,
            lastReadAtMs: nowMs - day,
            readProgress: TopicReadProgress.finished,
          ),
          TopicWorkDepth.finished,
        ),
        'skimmed_30s_p1': (
          work(
            'eh@s1',
            inHistory: true,
            totalReadSeconds: 30,
            historyEp: 1,
            historyPage: 1,
            lastReadAtMs: nowMs - day,
            readProgress: TopicReadProgress.reading,
          ),
          TopicWorkDepth.skimmed,
        ),
        'skimmed_150s_ep1_p2': (
          work(
            'eh@s2',
            inHistory: true,
            hasProgress: true,
            totalReadSeconds: 150,
            historyEp: 1,
            historyPage: 2,
            historyMaxPage: 20,
            lastReadAtMs: nowMs - 40 * day,
            readProgress: TopicReadProgress.reading,
          ),
          TopicWorkDepth.skimmed,
        ),
        'skimmed_0s_p3': (
          work(
            'eh@s3',
            inHistory: true,
            hasProgress: true,
            totalReadSeconds: 0,
            historyEp: 1,
            historyPage: 3,
            lastReadAtMs: nowMs - day,
            readProgress: TopicReadProgress.reading,
          ),
          TopicWorkDepth.skimmed,
        ),
        'skimmed_fav': (
          work(
            'eh@s4',
            inFavorite: true,
            inHistory: true,
            totalReadSeconds: 45,
            historyEp: 1,
            historyPage: 1,
            lastReadAtMs: nowMs - day,
            readProgress: TopicReadProgress.reading,
          ),
          TopicWorkDepth.skimmed,
        ),
        // Counterexamples to skimmed:
        'reading_180s': (
          work(
            'eh@r1',
            inHistory: true,
            totalReadSeconds: 180,
            historyEp: 1,
            historyPage: 1,
            lastReadAtMs: nowMs - 2 * day,
            readProgress: TopicReadProgress.reading,
          ),
          TopicWorkDepth.reading,
        ),
        'reading_200s': (
          work(
            'eh@r2',
            inHistory: true,
            totalReadSeconds: 200,
            historyEp: 1,
            historyPage: 1,
            lastReadAtMs: nowMs - 2 * day,
            readProgress: TopicReadProgress.reading,
          ),
          TopicWorkDepth.reading,
        ),
        'reading_ep2': (
          work(
            'eh@r3',
            inHistory: true,
            hasProgress: true,
            totalReadSeconds: 60,
            historyEp: 2,
            historyPage: 1,
            lastReadAtMs: nowMs - 2 * day,
            readProgress: TopicReadProgress.reading,
          ),
          TopicWorkDepth.reading,
        ),
        'reading_revisit2': (
          work(
            'eh@r4',
            inHistory: true,
            totalReadSeconds: 60,
            historyEp: 1,
            historyPage: 1,
            revisitCount: 2,
            lastReadAtMs: nowMs - 2 * day,
            readProgress: TopicReadProgress.reading,
          ),
          TopicWorkDepth.reading,
        ),
        'reading_rated': (
          work(
            'eh@r5',
            inHistory: true,
            totalReadSeconds: 60,
            historyEp: 1,
            historyPage: 1,
            userRating: 4.0,
            lastReadAtMs: nowMs - 2 * day,
            readProgress: TopicReadProgress.reading,
          ),
          TopicWorkDepth.reading,
        ),
        'reading_commented': (
          work(
            'eh@r6',
            inHistory: true,
            totalReadSeconds: 60,
            historyEp: 1,
            historyPage: 1,
            commentCount: 1,
            lastReadAtMs: nowMs - 2 * day,
            readProgress: TopicReadProgress.reading,
          ),
          TopicWorkDepth.reading,
        ),
        'reading_last_page': (
          work(
            'eh@r7',
            inHistory: true,
            hasProgress: true,
            totalReadSeconds: 60,
            historyEp: 1,
            historyPage: 12,
            historyMaxPage: 12,
            lastReadAtMs: nowMs - 2 * day,
            readProgress: TopicReadProgress.reading,
          ),
          TopicWorkDepth.reading,
        ),
        'reading_0s_p4': (
          work(
            'eh@r8',
            inHistory: true,
            hasProgress: true,
            totalReadSeconds: 0,
            historyEp: 1,
            historyPage: 4,
            lastReadAtMs: nowMs - 2 * day,
            readProgress: TopicReadProgress.reading,
          ),
          TopicWorkDepth.reading,
        ),
        'dormant_30d': (
          work(
            'eh@d1',
            inHistory: true,
            totalReadSeconds: 600,
            lastReadAtMs: nowMs - 30 * day,
            readProgress: TopicReadProgress.reading,
          ),
          TopicWorkDepth.dormant,
        ),
        'dormant_no_ts': (
          work(
            'eh@d2',
            totalReadSeconds: 600,
            lastReadAtMs: null,
            readProgress: TopicReadProgress.reading,
          ),
          TopicWorkDepth.dormant,
        ),
      };

      samples.forEach((label, pair) {
        expect(
          topicWorkDepth(pair.$1, nowMs),
          pair.$2,
          reason: 'mismatch for case $label',
        );
      });

      final counts = countTopicWorkDepths(
        samples.values.map((e) => e.$1),
        nowMs,
      );
      expect(counts.unread, 1);
      expect(counts.finished, 1);
      expect(counts.skimmed, 4);
      expect(counts.dormant, 2);
      expect(counts.reading, 8);
      expect(counts.total, samples.length);
    });
  });

  group('Phase 14-1 single in-progress definition & recency:unknown', () {
    test('smart reading album inProgressCount equals buildTopicAlbumStats.reading', () {
      final works = [
        work(
          'eh@1',
          inHistory: true,
          hasProgress: true,
          totalReadSeconds: 300,
          lastReadAtMs: nowMs - day,
          readProgress: TopicReadProgress.reading,
        ),
        // In history at ep 1, page 1 -> hasProgress == false, but reading == true
        work(
          'eh@2',
          inHistory: true,
          hasProgress: false,
          totalReadSeconds: 20,
          lastReadAtMs: nowMs - 2 * day,
          readProgress: TopicReadProgress.reading,
        ),
        // Has reading seconds, missing lastReadAtMs
        work(
          'eh@3',
          totalReadSeconds: 180,
          lastReadAtMs: null,
          readProgress: TopicReadProgress.reading,
        ),
        // Strictly unread
        work('eh@4', inFavorite: true, readProgress: TopicReadProgress.unread),
      ];
      final albums = buildSmartTopics(
        works,
        scope: const TopicScopeConfig(),
        nowMs: nowMs,
      );
      final readingAlbum = albums.firstWhere(
        (a) => a.id == 'auto:smart:progress-reading',
      );
      final stats = buildTopicAlbumStats(readingAlbum.works);
      expect(readingAlbum.inProgressCount, 3);
      expect(readingAlbum.inProgressCount, stats.reading);

      final adaptive = buildTopicAlbumAdaptiveStats(readingAlbum, nowMs: nowMs);
      final ids = adaptive.recencyDistribution.map((e) => e.bucketId).toList();
      expect(ids, contains('recency:unknown'));
      expect(ids, isNot(contains('recency:unread')));
      expect(
        adaptive.recencyDistribution
            .firstWhere((e) => e.bucketId == 'recency:unknown')
            .count,
        1,
      );

      final mixedAlbum = TopicAlbum(
        id: 'custom:mixed',
        title: 'Mixed',
        kind: TopicKind.custom,
        works: works,
      );
      final mixedAdaptive = buildTopicAlbumAdaptiveStats(
        mixedAlbum,
        nowMs: nowMs,
      );
      expect(
        mixedAdaptive.recencyDistribution
            .firstWhere((e) => e.bucketId == 'recency:unknown')
            .count,
        1,
      );
      expect(
        mixedAdaptive.recencyDistribution
            .firstWhere((e) => e.bucketId == 'recency:unread')
            .count,
        1,
      );
    });
  });

  group('Phase 14-1 hub album sort extension & persistence', () {
    test('leastRead and recentActivity sorting respect pins and tiebreaks', () {
      final a = TopicAlbum(
        id: 'a',
        title: 'A',
        kind: TopicKind.tag,
        works: [
          work('eh@a1', totalReadSeconds: 0),
          work('eh@a2', totalReadSeconds: 0),
        ],
        totalReadSeconds: 0,
        lastActivityMs: nowMs - 20 * day,
      );
      final b = TopicAlbum(
        id: 'b',
        title: 'B',
        kind: TopicKind.tag,
        works: [work('eh@b1', totalReadSeconds: 0)],
        totalReadSeconds: 0,
        lastActivityMs: nowMs - day,
      );
      final c = TopicAlbum(
        id: 'c',
        title: 'C',
        kind: TopicKind.tag,
        works: [
          work(
            'eh@c1',
            inHistory: true,
            totalReadSeconds: 900,
            lastReadAtMs: nowMs - 3 * day,
            readProgress: TopicReadProgress.reading,
          ),
        ],
        totalReadSeconds: 900,
        lastActivityMs: nowMs - 3 * day,
        isPinned: true,
      );

      final least = sortTopicHubAlbums(
        [a, b, c],
        TopicHubAlbumSort.leastRead,
        nowMs: nowMs,
      );
      expect(least.map((e) => e.id).toList(), ['c', 'a', 'b']);

      final recent = sortTopicHubAlbums(
        [a, b, c],
        TopicHubAlbumSort.recentActivity,
        nowMs: nowMs,
      );
      expect(recent.map((e) => e.id).toList(), ['c', 'b', 'a']);
    });

    test('TopicScopeConfig.hubAlbumSortByNav roundtrips and ignores invalid values', () {
      const cfg = TopicScopeConfig(
        hubAlbumSortByNav: {
          'nav:tag': TopicHubAlbumSort.leastRead,
          'nav:author': TopicHubAlbumSort.recentActivity,
        },
      );
      final encoded = cfg.toJson();
      final decoded = TopicScopeConfig.fromJson(encoded);
      expect(
        resolveTopicHubAlbumSort(decoded, 'nav:tag'),
        TopicHubAlbumSort.leastRead,
      );
      expect(
        resolveTopicHubAlbumSort(decoded, 'nav:author'),
        TopicHubAlbumSort.recentActivity,
      );
      expect(
        resolveTopicHubAlbumSort(decoded, 'nav:custom'),
        TopicHubAlbumSort.recommended,
      );

      final legacy = TopicScopeConfig.fromJson(const {});
      expect(legacy.hubAlbumSortByNav, isEmpty);

      final corrupt = parseTopicHubAlbumSortMap({
        '': 'leastRead',
        'nav:tag': 'doesNotExist',
        'nav:custom': 'workCount',
      });
      expect(corrupt, {'nav:custom': TopicHubAlbumSort.workCount});
      expect(
        TopicHubAlbumSort.fromString('invalid'),
        TopicHubAlbumSort.recommended,
      );
    });
  });

  group('Phase 14-1 translation keys', () {
    test('new keys exist once in each locale without duplicating Recent activity', () {
      final raw = File('assets/translation.json').readAsStringSync();
      final data = jsonDecode(raw) as Map<String, dynamic>;
      const requiredKeys = [
        'Time unknown',
        'Added in 30 days',
        'Least read first',
        'Recent activity',
      ];
      for (final locale in ['zh_CN', 'zh_TW', 'en_US']) {
        final map = data[locale] as Map<String, dynamic>;
        for (final key in requiredKeys) {
          expect(map.containsKey(key), isTrue, reason: '$locale missing $key');
        }
      }
      for (final key in requiredKeys) {
        final occurrences = RegExp('"${RegExp.escape(key)}"\\s*:')
            .allMatches(raw)
            .length;
        expect(occurrences, 3, reason: '$key expected exactly 3 occurrences');
      }
    });
  });
}
