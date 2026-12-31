import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/reader_end_exit.dart';

void main() {
  final t0 = DateTime(2026, 12, 31, 12);
  DateTime at(int ms) => t0.add(Duration(milliseconds: ms));

  bool attempt(
    ReaderEndExitCounter c, {
    bool atLastPage = true,
    bool hasNextChapter = false,
    bool transitioning = false,
    String identity = 'src|c1|3|20',
    required int ms,
  }) => c.registerNextAttempt(
    atLastPage: atLastPage,
    hasNextChapter: hasNextChapter,
    isTransitioning: transitioning,
    identity: identity,
    now: at(ms),
  );

  test('1. chapter-internal next does not count', () {
    final c = ReaderEndExitCounter();
    expect(attempt(c, atLastPage: false, ms: 0), isFalse);
    expect(attempt(c, atLastPage: false, ms: 200), isFalse);
    expect(attempt(c, atLastPage: false, ms: 400), isFalse);
    expect(c.count, 0);
  });

  test('2. last page with next chapter does not count (chapter switch)', () {
    final c = ReaderEndExitCounter();
    for (var i = 0; i < 3; i++) {
      expect(attempt(c, hasNextChapter: true, ms: i * 200), isFalse);
    }
    expect(c.count, 0);
  });

  test('3-5. first/second at end keep reading, third exits', () {
    final c = ReaderEndExitCounter();
    expect(attempt(c, ms: 0), isFalse);
    expect(c.count, 1);
    expect(attempt(c, ms: 200), isFalse);
    expect(c.count, 2);
    expect(attempt(c, ms: 400), isTrue);
    expect(c.count, 0, reason: 'counter resets after exit');
  });

  test('6-8. manual and gesture entries share one counter', () {
    final c = ReaderEndExitCounter();
    // Both entries dispatch to the same registerNextAttempt via
    // ReaderState.toNextPage; simulate alternating entry calls.
    bool manualNext(int ms) => attempt(c, ms: ms);
    bool gestureButtonNext(int ms) => attempt(c, ms: ms);
    expect(manualNext(0), isFalse);
    expect(gestureButtonNext(200), isFalse);
    expect(manualNext(400), isTrue);

    final c2 = ReaderEndExitCounter();
    expect(attempt(c2, ms: 0), isFalse); // gesture only
    expect(attempt(c2, ms: 200), isFalse);
    expect(attempt(c2, ms: 400), isTrue);
  });

  test('9. prev-page reset restarts counting', () {
    final c = ReaderEndExitCounter();
    attempt(c, ms: 0);
    attempt(c, ms: 200);
    c.reset(); // toPrevPage
    expect(attempt(c, ms: 400), isFalse);
    expect(attempt(c, ms: 600), isFalse);
    expect(attempt(c, ms: 800), isTrue);
  });

  test('10. successful flip/chapter change resets; identity change too', () {
    final c = ReaderEndExitCounter();
    attempt(c, ms: 0);
    attempt(c, ms: 200);
    c.reset(); // toPage/toChapter success
    expect(attempt(c, ms: 400), isFalse);
    expect(c.count, 1);
    // Different chapter/comic identity never inherits attempts.
    expect(attempt(c, identity: 'src|c1|4|20', ms: 600), isFalse);
    expect(c.count, 1);
    expect(attempt(c, identity: 'src|other|1|9', ms: 800), isFalse);
    expect(c.count, 1);
  });

  test('11. one gesture reported twice counts once; transitioning ignored',
      () {
    final c = ReaderEndExitCounter();
    expect(attempt(c, ms: 0), isFalse);
    expect(attempt(c, ms: 0), isFalse, reason: 'duplicate listener');
    expect(attempt(c, ms: 30), isFalse, reason: 'inside dedupe window');
    expect(c.count, 1);
    expect(attempt(c, transitioning: true, ms: 200), isFalse);
    expect(c.count, 1, reason: 'transition neither counts nor resets');
    expect(attempt(c, ms: 400), isFalse);
    expect(attempt(c, ms: 600), isTrue);
  });

  test('wiring: manual tap and gesture button share toNextPage dispatch',
      () {
    final reader = File('lib/pages/reader/reader.dart').readAsStringSync();
    final gesture = File('lib/pages/reader/gesture.dart').readAsStringSync();
    final images = File('lib/pages/reader/images.dart').readAsStringSync();
    // Manual tap-to-turn.
    expect(gesture, contains('performUserNavigation(() => context.reader.toNextPage())'));
    // Floating gesture button via QuickNav registration.
    expect(reader, contains('toNextPage: () {'));
    expect(reader, contains('performUserNavigation(() => toNextPage())'));
    // Single counter in the shared dispatch, existing exit navigation.
    expect(reader, contains('final ReaderEndExitCounter _endExitCounter'));
    expect(reader, contains('Navigator.of(context).maybePop()'));
    // Gallery overswipe reaches the same counter.
    expect(images, contains('reader.handleUserNextAttemptAtEnd()'));
    // Programmatic turns do not count.
    expect(reader, contains('if (_isUserNavigation)'));
  });

  testWidgets('12. third attempt pops back to the previous page',
      (tester) async {
    final c = ReaderEndExitCounter();
    var ms = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                key: const ValueKey('open_reader'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (readerContext) => Scaffold(
                      body: Center(
                        child: ElevatedButton(
                          key: const ValueKey('next'),
                          onPressed: () {
                            ms += 200;
                            if (attempt(c, ms: ms)) {
                              Navigator.of(readerContext).maybePop();
                            }
                          },
                          child: const Text('Reader last page'),
                        ),
                      ),
                    ),
                  ),
                ),
                child: const Text('Before reader'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open_reader')));
    await tester.pumpAndSettle();
    expect(find.text('Reader last page'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('next')));
    await tester.pumpAndSettle();
    expect(find.text('Reader last page'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('next')));
    await tester.pumpAndSettle();
    expect(find.text('Reader last page'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('next')));
    await tester.pumpAndSettle();
    expect(find.text('Before reader'), findsOneWidget);
  });
}
