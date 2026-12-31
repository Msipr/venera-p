import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/pages/history_page.dart';
import 'package:venera/pages/home_page.dart';
import 'package:venera/pages/launcher_home_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late HistoryManager historyManager;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('e_ink_video_home_test_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);
    File('${tempDir.path}/local_path').writeAsStringSync('${tempDir.path}/local_comics');
    Directory('${tempDir.path}/local_comics').createSync(recursive: true);

    HistoryManager.cache = null;
    historyManager = HistoryManager();
    await historyManager.init();
    try {
      await JsEngine().init();
    } catch (_) {}
    try {
      await ComicSourceManager().init();
    } catch (_) {}
    await LocalManager().init();
  });

  tearDownAll(() {
    try {
      LocalManager().dispose();
    } catch (_) {}
    try {
      HistoryManager.cache = null;
    } catch (_) {}
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  group('E-Ink Video Software Home & Original Home Compatibility Tests', () {
    setUp(() async {
      historyManager.clearHistory();
      try {
        LocalManager().db.execute('DELETE FROM comics;');
      } catch (_) {}

      final localComic1 = LocalComic(
        id: 'hero_manga_1',
        title: 'Test Manga Hero',
        subtitle: 'Volume 1',
        tags: ['Action', 'Fantasy'],
        directory: 'hero_manga_1',
        chapters: null,
        cover: '',
        comicType: ComicType.local,
        downloadedChapters: <String>[],
        createdAt: DateTime.now(),
      );

      final localComic2 = LocalComic(
        id: 'history_manga_2',
        title: 'Test History Item Two',
        subtitle: 'Volume 2',
        tags: ['Comedy'],
        directory: 'history_manga_2',
        chapters: null,
        cover: '',
        comicType: ComicType.local,
        downloadedChapters: <String>[],
        createdAt: DateTime.now(),
      );

      await LocalManager().add(localComic1);
      await LocalManager().add(localComic2);

      final h1 = History.fromMap({
        'type': 0,
        'time': DateTime.now().millisecondsSinceEpoch,
        'title': 'Test Manga Hero',
        'subtitle': 'Ch. 12',
        'cover': '',
        'ep': 12,
        'page': 13,
        'id': 'hero_manga_1',
        'readEpisode': <String>['12'],
        'max_page': 20,
      });

      final h2 = History.fromMap({
        'type': 0,
        'time': DateTime.now().millisecondsSinceEpoch - 5000,
        'title': 'Test History Item Two',
        'subtitle': 'Ch. 8',
        'cover': '',
        'ep': 8,
        'page': 6,
        'id': 'history_manga_2',
        'readEpisode': <String>['8'],
        'max_page': 20,
      });

      historyManager.addHistory(h1);
      historyManager.addHistory(h2);
    });

    testWidgets('Original HomePage is completely intact and untouched', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          builder: (context, child) => WindowFrame(child!),
          home: const Scaffold(
            body: HomePage(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      // Verify original HomePage structure
      expect(find.byType(HomePage), findsOneWidget);
      expect(find.byType(SmoothCustomScrollView), findsOneWidget);

      // Advance clock past DataSync 1s timer, then unmount HomePage
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });

    test('LauncherHomeConfig showHeroCard serialization and copyWith', () {
      const config = LauncherHomeConfig();
      expect(config.showHeroCard, isTrue);

      final modified = config.copyWith(showHeroCard: false);
      expect(modified.showHeroCard, isFalse);

      final json = modified.toJson();
      expect(json['showHeroCard'], isFalse);

      final restored = LauncherHomeConfig.fromJson(json);
      expect(restored.showHeroCard, isFalse);
    });

    testWidgets('E-Ink Home displays 3 distinct visual sections: Hero, Recent Reading, and Local Comics', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 500,
              child: LauncherHomePage(mode: LauncherHomePageMode.single),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);

      // 1. Hero Card checks (Title & meta are overlaid inside cover AspectRatio)
      expect(find.text('Test Manga Hero'), findsWidgets);
      expect(find.text('Continue Reading'), findsOneWidget);
      expect(find.text('Ch. 12 · Read 65%'), findsOneWidget);
      final heroCoverAspectRatio = find.ancestor(
        of: find.text('Ch. 12 · Read 65%'),
        matching: find.byType(AspectRatio),
      );
      expect(heroCoverAspectRatio, findsOneWidget);

      // 2. Recent Reading Shelf checks
      expect(find.text('Recent Reading'), findsOneWidget);
      expect(find.text('Test History Item Two'), findsWidgets);
      expect(find.text('Ch. 8 · 30%'), findsOneWidget);
      // LinearProgressIndicator is present for chapter-internal progress
      expect(find.byType(LinearProgressIndicator), findsWidgets);

      // 3. Local Comics Shelf checks
      expect(find.text('Local Comics'), findsOneWidget);

      // 4. View all buttons on headers
      expect(find.text('View all'), findsNWidgets(2));

      // Clean up async timers if any
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('Chapter-internal progress is calculated accurately: 30% for page 6/20', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 500,
              child: LauncherHomePage(mode: LauncherHomePageMode.single),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Check progress bar value on Recent Reading Shelf
      final progressBars = tester.widgetList<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      ).toList();
      expect(progressBars.isNotEmpty, isTrue);

      // Page 6 of 20 = 0.30
      expect(progressBars.any((pb) => (pb.value! - 0.30).abs() < 0.01), isTrue);

      // Clean up async timers
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('Tapping View All opens secondary page within the local Tab Navigator', (tester) async {
      final tabNavKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Navigator(
              key: tabNavKey,
              onGenerateRoute: (settings) => MaterialPageRoute(
                builder: (_) => const LauncherHomePage(mode: LauncherHomePageMode.single),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap "View all" on Recent Reading
      final viewAllButtons = find.text('View all');
      expect(viewAllButtons, findsNWidgets(2));

      await tester.tap(viewAllButtons.first);
      await tester.pumpAndSettle();

      // HistoryPage should be pushed within tabNavKey!
      expect(find.byType(HistoryPage), findsOneWidget);

      // Pop back
      tabNavKey.currentState!.pop();
      await tester.pumpAndSettle();

      expect(find.byType(HistoryPage), findsNothing);
      expect(find.byType(LauncherHomePage), findsOneWidget);

      // Clean up async image timers and unmount
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('Turning off showHeroCard in config hides the hero section cleanly', (tester) async {
      appdata.settings['launcherHomeConfig'] = const LauncherHomeConfig(
        showHeroCard: false,
      ).toJson();

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 500,
              child: LauncherHomePage(mode: LauncherHomePageMode.single),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Hero button "Continue Reading" should not be rendered
      expect(find.text('Continue Reading'), findsNothing);

      // Shelves remain rendered
      expect(find.text('Recent Reading'), findsOneWidget);
      expect(find.text('Local Comics'), findsOneWidget);

      // Reset
      appdata.settings['launcherHomeConfig'] = const LauncherHomeConfig().toJson();

      // Clean up
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('Responsive dynamic card allocation at narrow width (180dp) adjusts without overflow', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 180,
              child: LauncherHomePage(mode: LauncherHomePageMode.leftPane),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Recent Reading'), findsOneWidget);
      expect(find.text('Local Comics'), findsOneWidget);

      // Clean up
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });
  });
}
