import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/tab_overview.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/tab_idle.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/utils/translations.dart';

const now = 10000000000;
TabItem t(String id, {int? last, String? group}) => TabItem(
      id: id,
      title: 'Title $id',
      intent: TabIntent(type: 'search', title: 'Title $id'),
      lastActivatedAt: last,
      groupId: group,
    );
int idleAt() => now - idleTabThresholdMs;

Future<void> pumpOverview(WidgetTester tester, TabPaneController c,
    {TabPaneController? c2}) async {
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Row(children: [
        Expanded(
            child: TabOverviewOverlay(controller: c, nowMsProvider: () => now)),
        if (c2 != null)
          Expanded(
              child:
                  TabOverviewOverlay(controller: c2, nowMsProvider: () => now)),
      ]),
    ),
  ));
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    AppTranslation.translations = {};
    App.dataPath = '${Directory.systemTemp.path}/venera_idle_tests';
    App.cachePath = '${Directory.systemTemp.path}/venera_idle_cache';
    Directory(App.dataPath).createSync(recursive: true);
    Directory(App.cachePath).createSync(recursive: true);
  });
  setUp(() => TabPaneController.nowMsProvider = () => now);
  tearDown(() => TabPaneController.nowMsProvider =
      () => DateTime.now().millisecondsSinceEpoch);

  test('threshold boundary, home and null excluded', () {
    expect(isIdleTab(t('a', last: idleAt() + 1), nowMs: now), isFalse);
    expect(isIdleTab(t('a', last: idleAt()), nowMs: now), isTrue);
    expect(isIdleTab(t('left_home', last: 1), nowMs: now), isFalse);
    expect(isIdleTab(t('a'), nowMs: now), isFalse);
  });

  test('add/insert same-id new instance marks existing tab', () {
    final c = TabPaneController(name: 'l', initialTabs: [t('a', last: 1), t('b', last: 2)]);
    c.activeIndex = 1;
    c.addTab(t('a', last: 3));
    expect(c.tabs[0].lastActivatedAt, now);
    c.activeIndex = 1;
    c.insertTab(0, t('a', last: 4));
    expect(c.tabs[0].lastActivatedAt, now);
    expect(c.tabs.length, 2);
  });

  testWidgets('zero idle entry resident, same row equal height 50/50, '
      'click enters empty state with threshold and return', (tester) async {
    final c = TabPaneController(
        name: 'l', initialTabs: [t('a', last: now), t('b')]);
    await pumpOverview(tester, c);
    final entry = find.byKey(const ValueKey('overview_idle_entry'));
    final search = find.byKey(const ValueKey('overview_search_field'));
    expect(entry, findsOneWidget);
    expect(find.text('Idle tabs'), findsOneWidget);
    expect(find.text('Not opened for over 3 days'), findsOneWidget);
    expect(
        tester.widget<Text>(find.descendant(
                of: find.byKey(const ValueKey('overview_idle_badge')),
                matching: find.byType(Text)))
            .data,
        '0');
    // Same row, equal height in 44-48, each 50% of (1600-32-8).
    expect(tester.getTopLeft(entry).dy, tester.getTopLeft(search).dy);
    expect(tester.getSize(entry).height, inInclusiveRange(44, 48));
    expect(tester.getSize(search).height, tester.getSize(entry).height);
    expect(tester.getSize(entry).width, closeTo(780, 0.5));
    expect(tester.getSize(search).width, closeTo(780, 0.5));
    expect(tester.getTopLeft(entry).dx - tester.getTopRight(search).dx,
        closeTo(8, 0.5));
    await tester.tap(entry);
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_idle_empty')), findsOneWidget);
    expect(find.text('No idle tabs'), findsOneWidget);
    expect(find.byKey(const ValueKey('overview_idle_empty_threshold')),
        findsOneWidget);
    expect(find.textContaining('Idle tab threshold (days): 3'),
        findsOneWidget);
    // Return via the reused idle card (back state), no extra row.
    expect(find.byKey(const ValueKey('overview_idle_back')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('overview_idle_empty_back')));
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_idle_empty')), findsNothing);
    expect(find.byKey(const ValueKey('overview_idle_entry')), findsOneWidget);
    // 1 idle: badge updates live. (Stage I-1: the active tab is
    // exempt, so activate the other tab first.)
    c.activeIndex = 1;
    c.tabs[0].lastActivatedAt = idleAt();
    c.notifyListeners();
    await tester.pump();
    expect(
        tester.widget<Text>(find.descendant(
                of: find.byKey(const ValueKey('overview_idle_badge')),
                matching: find.byType(Text)))
            .data,
        '1');
  });

  testWidgets('badge caps at 99+', (tester) async {
    final tabs = [
      t('active', last: now),
      for (var i = 0; i < 100; i++) t('idle$i', last: idleAt()),
    ];
    final c = TabPaneController(name: 'l', initialTabs: tabs);
    c.activeIndex = 0;
    await pumpOverview(tester, c);
    expect(find.text('99+'), findsOneWidget);
  });

  testWidgets(
      'search expand hides idle full width; blur with query stays; '
      'clear keeps focus; exit restores 50/50', (tester) async {
    final c = TabPaneController(
        name: 'l', initialTabs: [t('A', last: idleAt()), t('B', last: now)]);
    c.activeIndex = 1;
    await pumpOverview(tester, c);
    final search = find.byKey(const ValueKey('overview_search_field'));
    bool hasFocus() =>
        tester.widget<TextField>(search).focusNode!.hasFocus;
    await tester.tap(search);
    await tester.pump();
    expect(hasFocus(), isTrue);
    expect(find.byKey(const ValueKey('overview_idle_entry')), findsNothing);
    expect(tester.getSize(search).width, closeTo(1568, 0.5));
    expect(find.byKey(const ValueKey('overview_search_exit')),
        findsOneWidget);
    await tester.enterText(search, 'Title A');
    await tester.pump();
    // Blur with a query: stays full width, idle stays hidden.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(hasFocus(), isFalse);
    expect(find.byKey(const ValueKey('overview_idle_entry')), findsNothing);
    expect(tester.getSize(search).width, closeTo(1568, 0.5));
    // Refocus and clear: only the query is cleared, focus kept.
    await tester.tap(search);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_search_clear')));
    await tester.pump();
    expect(tester.widget<TextField>(search).controller!.text, '');
    expect(hasFocus(), isTrue);
    expect(find.byKey(const ValueKey('overview_idle_entry')), findsNothing);
    // Exit: clears + unfocuses, 50/50 restored.
    await tester.enterText(search, 'Title A');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_search_exit')));
    await tester.pump();
    expect(tester.widget<TextField>(search).controller!.text, '');
    expect(hasFocus(), isFalse);
    expect(find.byKey(const ValueKey('overview_idle_entry')), findsOneWidget);
    expect(tester.getSize(search).width, closeTo(780, 0.5));
    // Empty + blur also restores.
    await tester.tap(search);
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_idle_entry')), findsNothing);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_idle_entry')), findsOneWidget);
  });

  testWidgets('search inside idle view: exit search stays in idle view',
      (tester) async {
    final c = TabPaneController(
        name: 'l', initialTabs: [t('A', last: idleAt()), t('B', last: now)]);
    c.activeIndex = 1;
    await pumpOverview(tester, c);
    await tester.tap(find.byKey(const ValueKey('overview_idle_entry')));
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_idle_back')), findsOneWidget);
    final search = find.byKey(const ValueKey('overview_search_field'));
    await tester.tap(search);
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_idle_back')), findsNothing);
    await tester.enterText(search, 'Title B');
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_card_header_B')),
        findsNothing);
    await tester.tap(find.byKey(const ValueKey('overview_search_exit')));
    await tester.pump();
    // Still idle view: back-state card, only idle cards.
    expect(find.byKey(const ValueKey('overview_idle_back')), findsOneWidget);
    expect(find.byKey(const ValueKey('overview_card_header_A')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('overview_card_header_B')),
        findsNothing);
  });

  testWidgets('idle view search, order/group preserved, index mapping close',
      (tester) async {
    final tabs = [
      t('A', last: idleAt(), group: 'g1'),
      t('B', last: now),
      t('C', last: idleAt(), group: 'g2'),
      t('D', last: idleAt()),
    ];
    final c = TabPaneController(name: 'l', initialTabs: tabs);
    c.activeIndex = 1;
    await pumpOverview(tester, c);
    await tester.tap(find.byKey(const ValueKey('overview_idle_entry')));
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_card_header_B')), findsNothing);
    expect(c.tabs.map((e) => e.id), ['A', 'B', 'C', 'D']);
    expect(c.tabs.map((e) => e.groupId), ['g1', null, 'g2', null]);
    // search only within idle set: B matches nothing in idle view
    await tester.enterText(find.byType(TextField).first, 'Title B');
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_card_header_B')), findsNothing);
    await tester.enterText(find.byType(TextField).first, 'Title C');
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_card_header_C')), findsOneWidget);
    expect(find.byKey(const ValueKey('overview_card_header_A')), findsNothing);
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pump();
    // close C: real index 2, not filtered index 1 (which would close B)
    await tester.tap(find.byKey(const ValueKey('overview_close_C')));
    await tester.pump();
    expect(c.tabs.map((e) => e.id), ['A', 'B', 'D']);
  });

  testWidgets('click idle activates original, refreshes, exits idle view',
      (tester) async {
    final tabs = [t('A', last: idleAt()), t('B', last: now), t('C', last: idleAt())];
    final c = TabPaneController(name: 'l', initialTabs: tabs);
    c.activeIndex = 1;
    c.isOverviewOpen = true;
    await pumpOverview(tester, c);
    await tester.tap(find.byKey(const ValueKey('overview_idle_entry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_card_header_C')));
    await tester.pump();
    expect(c.activeIndex, 2);
    expect(tabs[2].lastActivatedAt, now);
    expect(find.byKey(const ValueKey('overview_idle_back')), findsNothing);
  });

  testWidgets('closing last idle keeps idle empty state with return',
      (tester) async {
    final tabs = [t('A', last: idleAt()), t('B', last: now)];
    final c = TabPaneController(name: 'l', initialTabs: tabs);
    c.activeIndex = 1;
    await pumpOverview(tester, c);
    await tester.tap(find.byKey(const ValueKey('overview_idle_entry')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('overview_close_A')));
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_idle_empty')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('overview_idle_empty_back')));
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_idle_empty')), findsNothing);
    expect(find.byKey(const ValueKey('overview_card_header_B')), findsOneWidget);
  });

  testWidgets('dual pane idle state independent', (tester) async {
    final left = TabPaneController(
        name: 'l', initialTabs: [t('A', last: idleAt()), t('B', last: now)]);
    final right = TabPaneController(
        name: 'r', initialTabs: [t('X', last: idleAt()), t('Y', last: now)]);
    await pumpOverview(tester, left, c2: right);
    expect(find.byKey(const ValueKey('overview_idle_entry')), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('overview_idle_entry')).first);
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_idle_back')), findsOneWidget);
    expect(find.byKey(const ValueKey('overview_idle_entry')), findsOneWidget);
    expect(find.byKey(const ValueKey('overview_card_header_Y')), findsOneWidget);
    right.notifyListeners();
    await tester.pump();
    expect(find.byKey(const ValueKey('overview_idle_back')), findsOneWidget);
  });
}
