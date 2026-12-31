import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/event_manager.dart';
import 'package:venera/pages/events/activity_aggregator.dart';
import 'package:venera/pages/events/activity_model.dart';
import 'package:venera/pages/reader/reading_time_tracker.dart';

void main() {
  group('ReadingTimeTracker (virtual clock)', () {
    late DateTime now;
    late List<int> flushed;
    late ReadingTimeTracker tracker;

    setUp(() {
      now = DateTime(2026, 12, 26, 10);
      flushed = [];
      tracker = ReadingTimeTracker(
        onFlush: flushed.add,
        now: () => now,
        enableTimer: false,
      );
      tracker.start();
    });

    tearDown(() => tracker.dispose());

    int totalFlushed() => flushed.fold(0, (a, b) => a + b);

    void readMinutes(int minutes) {
      for (var i = 0; i < minutes; i++) {
        now = now.add(const Duration(seconds: 60));
        tracker.tick();
      }
    }

    test('25 min continuous foreground = 1500s (old >10min discard fixed)',
        () {
      readMinutes(25);
      final effective = tracker.finishSession();
      expect(effective, 1500);
      expect(totalFlushed(), 1500);
      expect(flushed.length, 25); // flushed every minute, kill-safe
    });

    test('3min + 2h paused + 2min = 300s, background counts 0', () {
      readMinutes(3);
      tracker.setForeground(false); // paused
      now = now.add(const Duration(hours: 2));
      tracker.tick(); // no-op while inactive
      tracker.setForeground(true); // resumed
      readMinutes(2);
      expect(tracker.finishSession(), 300);
      expect(totalFlushed(), 300);
    });

    test('4min + 30s inactive + 1min = 300s (no inactive loss/gain)', () {
      readMinutes(4);
      tracker.setForeground(false); // inactive (shade/control center)
      now = now.add(const Duration(seconds: 30));
      tracker.setForeground(true); // resumed without paused
      readMinutes(1);
      expect(tracker.finishSession(), 300);
      expect(totalFlushed(), 300);
    });

    test('tab hidden 10min = 0s', () {
      tracker.setTabVisible(false);
      now = now.add(const Duration(minutes: 10));
      tracker.tick();
      tracker.setTabVisible(true);
      expect(tracker.finishSession(), 0);
      expect(totalFlushed(), 0);
    });

    test('comic switch settles old identity, new starts from 0', () {
      var identity = 'srcA@comicA';
      final byComic = <String, int>{};
      final t = ReadingTimeTracker(
        onFlush: (s) => byComic[identity] = (byComic[identity] ?? 0) + s,
        now: () => now,
        enableTimer: false,
      );
      t.start();
      for (var i = 0; i < 2; i++) {
        now = now.add(const Duration(seconds: 60));
        t.tick();
      }
      now = now.add(const Duration(seconds: 30)); // unsettled tail
      final oldEffective = t.finishSession(); // switch point
      expect(oldEffective, 150);
      identity = 'srcB@comicB';
      for (var i = 0; i < 1; i++) {
        now = now.add(const Duration(seconds: 60));
        t.tick();
      }
      expect(t.finishSession(), 60);
      expect(byComic, {'srcA@comicA': 150, 'srcB@comicB': 60});
      t.dispose();
    });

    test('clock jump 3h in one tick capped at 120s, not discarded', () {
      now = now.add(const Duration(hours: 3));
      tracker.tick();
      expect(tracker.finishSession(), 120);
      expect(totalFlushed(), 120);
    });

    test('negative clock delta contributes 0', () {
      now = now.subtract(const Duration(minutes: 5));
      tracker.tick();
      expect(tracker.finishSession(), 0);
    });
  });

  group('activity aggregator effectiveSeconds', () {
    EventRecord rec(
      String id,
      int time,
      String type, {
      Map<String, dynamic>? metadata,
    }) => EventRecord(
      id: id,
      time: time,
      type: type,
      comicId: 'c1',
      sessionId: 's1',
      metadata: metadata,
    );

    test('effectiveSeconds wins over 10h wall clock', () {
      const start = 1000000;
      final activities = ActivityAggregator.resolve([
        rec('1', start, 'READING_START', metadata: {'sourceKey': 'src'}),
        rec(
          '2',
          start + 10 * 3600 * 1000,
          'READING_END',
          metadata: {'sourceKey': 'src', 'effectiveSeconds': 300},
        ),
      ]);
      final reading = activities.whereType<ReadingActivity>().single;
      expect(reading.durationMs, 300 * 1000);
    });

    test('legacy event without effectiveSeconds falls back to end-start',
        () {
      const start = 1000000;
      final activities = ActivityAggregator.resolve([
        rec('1', start, 'READING_START', metadata: {'sourceKey': 'src'}),
        rec('2', start + 600000, 'READING_END', metadata: {'sourceKey': 'src'}),
      ]);
      final reading = activities.whereType<ReadingActivity>().single;
      expect(reading.durationMs, 600000);
    });
  });
}
