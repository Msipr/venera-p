import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/res.dart';

class _FakeMixed extends StatefulWidget {
  const _FakeMixed(this.loader);
  final Future<Res<List<int>>> Function(int) loader;
  @override
  State<_FakeMixed> createState() => _FakeMixedState();
}

class _FakeMixedState extends MultiPageLoadingState<_FakeMixed, int> {
  @override
  Future<Res<List<int>>> loadData(int page) => widget.loader(page);
  @override
  Widget buildContent(BuildContext context, List<int> data) {
    return ListView.builder(
      itemCount: data.length,
      itemBuilder: (_, i) =>
          SizedBox(height: 100, child: Text('item ${data[i]}')),
    );
  }
}

void main() {
  group('shouldTriggerBottomPagination', () {
    bool t({
      double after = 0,
      bool loading = false,
      bool error = false,
      bool more = true,
    }) => shouldTriggerBottomPagination(
      extentAfter: after,
      viewportDimension: 600,
      isLoading: loading,
      hasError: error,
      hasMore: more,
    );
    test('near bottom triggers, far does not', () {
      expect(t(after: 500), isTrue);
      expect(t(after: 700), isFalse);
    });
    test('loading/error/no-more block (concurrency, failure backoff, end)', () {
      expect(t(loading: true), isFalse);
      expect(t(error: true), isFalse);
      expect(t(more: false), isFalse);
    });
  });

  group('shouldQuickNavFlipPage (explicit click at boundary)', () {
    bool f({
      bool paging = true,
      bool at = true,
      bool target = true,
      bool loading = false,
    }) => shouldQuickNavFlipPage(
      isPagingMode: paging,
      atBoundary: at,
      hasTargetPage: target,
      isLoading: loading,
    );
    test('paged bottom click flips regardless of scroll-boundary setting', () {
      expect(f(), isTrue);
    });
    test(
      'not at boundary / no target page / loading / continuous do not flip',
      () {
        expect(f(at: false), isFalse);
        expect(f(target: false), isFalse);
        expect(f(loading: true), isFalse);
        expect(f(paging: false), isFalse);
      },
    );
  });

  testWidgets(
    'mixed explore list auto-loads next page at bottom, stops at maxPage',
    (tester) async {
      final requested = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: _FakeMixed((page) async {
              requested.add(page);
              return Res(
                List.generate(10, (i) => (page - 1) * 10 + i),
                subData: 2,
              );
            }),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(requested, [1]);
      await tester.fling(find.byType(ListView), const Offset(0, -2000), 3000);
      await tester.pumpAndSettle();
      expect(requested, contains(2));
      await tester.fling(find.byType(ListView), const Offset(0, -2000), 3000);
      await tester.pumpAndSettle();
      expect(requested.where((p) => p == 2).length, 1);
      expect(requested, isNot(contains(3)));
    },
  );

  testWidgets('failure does not auto-retry on repeated bottom scroll', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: _FakeMixed((page) async {
            calls++;
            if (page == 1) return Res(List.generate(10, (i) => i), subData: 5);
            return const Res.error('boom');
          }),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.fling(find.byType(ListView), const Offset(0, -2000), 3000);
    await tester.pumpAndSettle();
    final afterFail = calls;
    await tester.fling(find.byType(ListView), const Offset(0, -2000), 3000);
    await tester.pumpAndSettle();
    expect(calls, afterFail);
  });

  testWidgets(
    'paged next switches page+loading immediately, failure rolls back, retry succeeds',
    (tester) async {
      appdata.settings['comicListDisplayMode'] = 'paging';
      appdata.settings['quickNavEnabled'] = false;
      final pending = Completer<Res<List<Comic>>>();
      var page2Calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ComicList(
              initialData: const {1: <Comic>[]},
              initialMaxPage: 3,
              loadPage: (page) {
                if (page == 2) {
                  page2Calls++;
                  if (page2Calls == 1) return pending.future;
                  return Future.value(const Res(<Comic>[], subData: 3));
                }
                return Future.value(const Res(<Comic>[], subData: 3));
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Page 1 / 3'), findsWidgets);
      await tester.tap(find.text('Next').first);
      await tester.pump(); // API still pending
      expect(
        find.text('Page 2 / 3'),
        findsWidgets,
        reason: 'optimistic page number before API returns',
      );
      expect(
        find.byKey(const ValueKey('comic-list-page-loading')),
        findsOneWidget,
      );
      pending.complete(const Res.error('boom'));
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Page 1 / 3'),
        findsWidgets,
        reason: 'failure rolls back',
      );
      expect(find.text('boom'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump();
      expect(
        find.text('Page 2 / 3'),
        findsWidgets,
        reason: 'retry reaches target',
      );
    },
  );

  testWidgets('paging: manual scroll never flips, explicit Next does', (
    tester,
  ) async {
    appdata.settings['comicListDisplayMode'] = 'paging';
    appdata.settings['quickNavEnabled'] = true;
    appdata.settings['quickNavPageBoundary'] = 'down';
    List<Comic> comics(int page) => [
      for (var i = 0; i < 30; i++)
        Comic('P$page-$i', '', '$page-$i', '', const [], '', 'src', null, null),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ComicList(
            initialData: {1: comics(1)},
            initialMaxPage: 3,
            loadPage: (page) async => Res(comics(page), subData: 3),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Page 1 / 3'), findsWidgets);
    // Gentle manual scroll all the way to the end: viewing the
    // last comic must not auto-turn the page.
    for (var i = 0; i < 12; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(
      find.text('Page 1 / 3'),
      findsWidgets,
      reason: 'reaching the end alone must not flip',
    );
    // Overscroll past the end also must not flip.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(
      find.text('Page 1 / 3'),
      findsWidgets,
      reason: 'manual overscroll must not flip',
    );
    // Explicit Next flips (scroll back to selector first).
    for (var i = 0; i < 12; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 600));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Page 2 / 3'), findsWidgets);
    // Empty-cover image errors are fixture noise.
    while (tester.takeException() != null) {}
    appdata.settings['quickNavPageBoundary'] = 'off';
  });
}
