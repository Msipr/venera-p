import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/quick_nav.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/main_page.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/utils/translations.dart';

Widget _buildRealWorldWindow({
  required Widget child,
  Size size = const Size(1200, 800),
  GlobalKey<NavigatorState>? contentNavKey,
}) {
  return MaterialApp(
    navigatorKey: App.rootNavigatorKey,
    home: Scaffold(
      body: SizedBox(
        width: size.width,
        height: size.height,
        child: NaviPane(
          paneItems: [
            PaneItemEntry(
              label: 'Home',
              icon: Icons.home_outlined,
              activeIcon: Icons.home,
            ),
          ],
          paneActions: const [],
          pageBuilder: (_) => Column(
            children: [
              // 60px top tab bar ensuring offset from (0,0)
              Container(
                height: 60,
                color: Colors.blueGrey.shade100,
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: const Text('Top Tab Bar (60px)'),
              ),
              Expanded(child: child),
            ],
          ),
          observer: NaviObserver(),
          navigatorKey: contentNavKey ?? App.contentNavigatorKey!,
          navPosition: 'left',
          navBehavior: 'labeled',
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final tempDir = Directory.systemTemp.createTempSync('venera_audit_test_');

  setUpAll(() async {
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async {
        return tempDir.path;
      },
    );

    await appdata.init();
    HistoryManager.cache = null;
    await HistoryManager().init();
    LocalFavoritesManager.cache = null;
    await LocalFavoritesManager().init();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();

    final testCoverPath = 'file://${File("assets/app_icon.png").absolute.path}';
    final mockSource = ComicSource(
      'Audit Test Source',
      'audit_source',
      null,
      null,
      null,
      null,
      const [],
      null,
      null,
      (cid) async => Res(ComicDetails.fromJson({
        'title': 'Audit Comic $cid',
        'sourceKey': 'audit_source',
        'comicId': cid,
        'cover': testCoverPath,
        'tags': <String, dynamic>{},
        'chapters': {
          'c1': 'Chapter 1',
          'c2': 'Chapter 2',
        },
      })),
      null,
      (cid, chapterId) async => Res(const []),
      null,
      null,
      'audit.js',
      'https://example.com',
      '1.0',
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      false,
      false,
      null,
      null,
    );
    ComicSourceManager().add(mockSource);
  });

  tearDownAll(() {
    try {
      LocalManager().dispose();
    } catch (_) {}
    HistoryManager.cache = null;
    LocalFavoritesManager.cache = null;
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  setUp(() {
    appdata.settings['quickNavEnabled'] = true;
    appdata.settings['quickNavReaderPagingEnabled'] = true;
    appdata.settings['quickNavReadKeepSidebar'] = true;
    appdata.settings['tabletDualPaneEnabled'] = true;
    appdata.settings['tabsEnabled'] = false;
    appdata.settings['eventsEnabled'] = false;
    TabletDualPaneController.activePanelReaderKeys.value = {};
    QuickNavController.instance.resetForTest();

    // Insert dummy background records so ensureDefaultCoverBackground won't attempt network downloads
    for (int i = 1; i <= 10; i++) {
      LocalManager().db.execute(
        'INSERT OR REPLACE INTO comic_backgrounds (id, comic_id, source_key, file_name, is_selected, created_at) VALUES (?, ?, ?, ?, ?, ?)',
        ['bg_$i', 'comic_history_$i', 'audit_source', 'dummy.png', 1, 100],
      );
    }
  });

  group('Task 1: Detail page vs Sidebar QuickNav Read/Continue consistency test', () {
    setUp(() {
      appdata.settings['tabletDualPaneEnabled'] = false;
    });

    testWidgets('State 1: No history -> ComicPage displays "Read", QuickNav tooltip is "Read"', (tester) async {
      final navKey = GlobalKey<NavigatorState>();
      App.contentNavigatorKey = navKey;
      App.mainNavigatorKey = navKey;

      HistoryManager().clearHistory();

      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: navKey,
          child: const PaneScope(
            pane: QuickNavPane.single,
            child: ComicPage(
              key: ValueKey('comic_page_state_1'),
              id: 'comic_history_1',
              sourceKey: 'audit_source',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // ComicPage detail button text matches 'Read'.tl ("阅读")
      expect(find.text('Read'.tl), findsWidgets);
      // QuickNav resolved label matches 'Read'.tl ("阅读")
      final res = QuickNavController.instance.resolve();
      expect(res.canReadComic, isTrue);
      expect(res.readLabel, equals('Read'.tl));

      // Sidebar Tooltip widget message matches 'Read'.tl ("阅读")
      final readTooltip = tester.widgetList<Tooltip>(find.byType(Tooltip)).firstWhere(
        (t) => t.message == 'Read'.tl || t.message == 'Continue reading'.tl,
      );
      expect(readTooltip.message, equals('Read'.tl));

      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('State 2: history.ep > 1 -> ComicPage displays "Continue", QuickNav tooltip is "Continue reading"', (tester) async {
      final navKey = GlobalKey<NavigatorState>();
      App.contentNavigatorKey = navKey;
      App.mainNavigatorKey = navKey;

      HistoryManager().clearHistory();
      HistoryManager().addHistory(
        History.fromMap({
          'type': ComicType('audit_source'.hashCode).value,
          'time': DateTime.now().millisecondsSinceEpoch,
          'title': 'Audit Comic 2',
          'subtitle': '',
          'cover': '',
          'ep': 2,
          'page': 1,
          'id': 'comic_history_2',
          'readEpisode': <dynamic>[],
        }),
      );

      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: navKey,
          child: const PaneScope(
            pane: QuickNavPane.single,
            child: ComicPage(
              key: ValueKey('comic_page_state_2'),
              id: 'comic_history_2',
              sourceKey: 'audit_source',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // ComicPage detail button text matches 'Continue'.tl ("继续")
      expect(find.text('Continue'.tl), findsWidgets);
      // QuickNav resolved label matches 'Continue reading'.tl ("继续阅读")
      final res = QuickNavController.instance.resolve();
      expect(res.canReadComic, isTrue);
      expect(res.readLabel, equals('Continue reading'.tl));

      // Sidebar Tooltip widget message matches 'Continue reading'.tl ("继续阅读")
      final readTooltip = tester.widgetList<Tooltip>(find.byType(Tooltip)).firstWhere(
        (t) => t.message == 'Read'.tl || t.message == 'Continue reading'.tl,
      );
      expect(readTooltip.message, equals('Continue reading'.tl));

      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('State 3: history.page > 1 -> ComicPage displays "Continue", QuickNav tooltip is "Continue reading"', (tester) async {
      final navKey = GlobalKey<NavigatorState>();
      App.contentNavigatorKey = navKey;
      App.mainNavigatorKey = navKey;

      HistoryManager().clearHistory();
      HistoryManager().addHistory(
        History.fromMap({
          'type': ComicType('audit_source'.hashCode).value,
          'time': DateTime.now().millisecondsSinceEpoch,
          'title': 'Audit Comic 3',
          'subtitle': '',
          'cover': '',
          'ep': 1,
          'page': 5,
          'id': 'comic_history_3',
          'readEpisode': <dynamic>[],
        }),
      );

      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: navKey,
          child: const PaneScope(
            pane: QuickNavPane.single,
            child: ComicPage(
              key: ValueKey('comic_page_state_3'),
              id: 'comic_history_3',
              sourceKey: 'audit_source',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // ComicPage detail button text matches 'Continue'.tl ("继续")
      expect(find.text('Continue'.tl), findsWidgets);
      // QuickNav resolved label matches 'Continue reading'.tl ("继续阅读")
      final res = QuickNavController.instance.resolve();
      expect(res.canReadComic, isTrue);
      expect(res.readLabel, equals('Continue reading'.tl));

      // Sidebar Tooltip widget message matches 'Continue reading'.tl ("继续阅读")
      final readTooltip = tester.widgetList<Tooltip>(find.byType(Tooltip)).firstWhere(
        (t) => t.message == 'Read'.tl || t.message == 'Continue reading'.tl,
      );
      expect(readTooltip.message, equals('Continue reading'.tl));

      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('State 4: Only tabSnapshot.ep -> ComicPage displays "Continue", QuickNav tooltip is "Continue reading"', (tester) async {
      final navKey = GlobalKey<NavigatorState>();
      App.contentNavigatorKey = navKey;
      App.mainNavigatorKey = navKey;

      HistoryManager().clearHistory();

      final tabItemWithSnapshot = TabItem(
        id: 'tab_with_snapshot',
        title: 'Snapshot Tab',
        progressSnapshot: TabProgressSnapshot(ep: 2, page: 1),
      );

      await tester.pumpWidget(
        _buildRealWorldWindow(
          contentNavKey: navKey,
          child: PaneScope(
            pane: QuickNavPane.single,
            child: TabItemScope(
              tab: tabItemWithSnapshot,
              child: const ComicPage(
                key: ValueKey('comic_page_state_4'),
                id: 'comic_history_4',
                sourceKey: 'audit_source',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // ComicPage detail button text matches 'Continue'.tl ("继续")
      expect(find.text('Continue'.tl), findsWidgets);
      // QuickNav resolved label matches 'Continue reading'.tl ("继续阅读")
      final res = QuickNavController.instance.resolve();
      expect(res.canReadComic, isTrue);
      expect(res.readLabel, equals('Continue reading'.tl));

      // Sidebar Tooltip widget message matches 'Continue reading'.tl ("继续阅读")
      final readTooltip = tester.widgetList<Tooltip>(find.byType(Tooltip)).firstWhere(
        (t) => t.message == 'Read'.tl || t.message == 'Continue reading'.tl,
      );
      expect(readTooltip.message, equals('Continue reading'.tl));

      await tester.pump(const Duration(milliseconds: 100));
    });
  });

  group('Task 3: contentNavigatorKey lifecycle test across resize and rebuild', () {
    testWidgets('Single-pane to dual-pane window resize preserves valid contentNavigatorKey', (tester) async {
      tester.view.physicalSize = const Size(500, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appdata.settings['tabletDualPaneEnabled'] = true;
      appdata.settings['tabsEnabled'] = false;

      // Step 1: Mount MainPage in single-pane mode (width 500 < changePoint 600)
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          builder: (context, child) => WindowFrame(child ?? const SizedBox()),
          home: const Scaffold(
            body: MainPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(App.contentNavigatorKey, isNotNull);
      expect(App.contentNavigatorKey!.currentState, isNotNull);
      final firstNavState = App.contentNavigatorKey!.currentState;
      // In single-pane mode, App.mainNavigatorKey points to content Navigator
      expect(App.mainNavigatorKey, equals(App.contentNavigatorKey));

      // Step 2: Resize to dual-pane (width 1200 >= changePoint 600)
      tester.view.physicalSize = const Size(1200, 800);
      await tester.pumpAndSettle();

      expect(find.byType(TabletDualPaneShell), findsOneWidget);
      expect(App.contentNavigatorKey, isNotNull);
      expect(App.contentNavigatorKey!.currentState, isNotNull);
      // Main content NavigatorState remains unchanged and alive across resize
      expect(App.contentNavigatorKey!.currentState, equals(firstNavState));
      // In dual-pane mode, App.mainNavigatorKey points to the left pane, distinct from App.contentNavigatorKey
      expect(App.mainNavigatorKey, isNot(equals(App.contentNavigatorKey)));

      // Step 3: Unmount MainPage
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));

      // App.contentNavigatorKey is cleanly nulled out upon dispose
      expect(App.contentNavigatorKey, isNull);

      // Step 4: Remount a fresh MainPage
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          builder: (context, child) => WindowFrame(child ?? const SizedBox()),
          home: const Scaffold(
            body: MainPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(App.contentNavigatorKey, isNotNull);
      expect(App.contentNavigatorKey!.currentState, isNotNull);
      // It is a newly mounted NavigatorState, with no stale reference to the destroyed one
      expect(App.contentNavigatorKey!.currentState, isNot(equals(firstNavState)));

      await tester.pump(const Duration(seconds: 2));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('Dual-pane mode initializes valid contentNavigatorKey and clears on dispose', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      appdata.settings['tabletDualPaneEnabled'] = true;
      appdata.settings['tabsEnabled'] = false;

      // Mount MainPage directly in dual-pane mode
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          builder: (context, child) => WindowFrame(child ?? const SizedBox()),
          home: const Scaffold(
            body: MainPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(TabletDualPaneShell), findsOneWidget);
      expect(App.contentNavigatorKey, isNotNull);
      expect(App.contentNavigatorKey!.currentState, isNotNull);
      expect(App.mainNavigatorKey, isNot(equals(App.contentNavigatorKey)));

      // Unmount MainPage
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));

      expect(App.contentNavigatorKey, isNull);
    });
  });
}
