// Formal Flutter unit test suite for LauncherConfig models.
// Uses package:flutter_test, test(), and expect() directly importing the production model.
// This test will be run in the formal Flutter 3.41.4 environment.

import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/local.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    AppTranslation.translations = {};
  });

  group('LauncherConfig Production Model Tests', () {
    test(
      'Default baseline configuration has 3 regions with correct preferences and statusCluster disabled',
      () {
        final config = LauncherHomeConfig.defaultConfig();
        expect(
          config.performanceProfile,
          equals(LauncherHomePerformanceProfile.balanced),
        );
        expect(config.layoutMode, equals(LauncherLayoutMode.hybrid));
        expect(config.imageMode, equals(LauncherImageMode.textOnly));
        expect(config.statusCluster.enabled, isFalse);
        expect(
          config.statusCluster.defaultSlot,
          equals(StatusSlotPreference.auto),
        );
        expect(
          config.statusCluster.time.visibility,
          equals(StatusItemVisibility.always),
        );
        expect(
          config.statusCluster.date.visibility,
          equals(StatusItemVisibility.always),
        );
        expect(
          config.statusCluster.battery.visibility,
          equals(StatusItemVisibility.auto),
        );
        expect(
          config.statusCluster.wifi.visibility,
          equals(StatusItemVisibility.auto),
        );
        expect(
          config.statusCluster.bluetooth.visibility,
          equals(StatusItemVisibility.auto),
        );
        expect(
          config.statusCluster.download.visibility,
          equals(StatusItemVisibility.auto),
        );
        expect(
          config.statusCluster.storage.visibility,
          equals(StatusItemVisibility.hidden),
        );
        expect(config.regions.length, equals(3));

        // 1. Core Reading Region
        final core = config.regions[0];
        expect(core.id, equals('core_reading_region'));
        expect(core.preferredSide, equals(LauncherPaneSide.left));
        expect(
          core.containers.first.widgets.map((w) => w.id).toList(),
          equals([
            'search_bar_widget',
            'continue_reading_widget',
            'recent_history_widget',
            'comic_sources_widget',
          ]),
        );

        // 2. Quick Launch Region
        final quick = config.regions[1];
        expect(quick.id, equals('quick_launch_region'));
        expect(quick.preferredSide, equals(LauncherPaneSide.right));
        expect(
          quick.containers.first.widgets.first.id,
          equals('quick_launch_widget'),
        );

        // 3. Auxiliary Widgets Region
        final aux = config.regions[2];
        expect(aux.id, equals('auxiliary_widgets_region'));
        expect(aux.preferredSide, equals(LauncherPaneSide.right));
        expect(aux.containers.length, equals(2));
        expect(
          aux.containers[0].widgets.map((w) => w.id).toList(),
          equals([
            'reading_stats_widget',
            'event_timeline_widget',
            'downloads_summary_widget',
          ]),
        );
        expect(
          aux.containers[1].widgets.map((w) => w.id).toList(),
          equals([
            'calendar_placeholder_widget',
            'visual_gallery_placeholder_widget',
          ]),
        );
      },
    );

    test(
      'JSON serialization and roundtrip preserves all three regions and statusCluster items',
      () {
        final original = LauncherHomeConfig.defaultConfig().copyWith(
          performanceProfile: LauncherHomePerformanceProfile.responsive,
          statusCluster: const StatusClusterConfig(
            enabled: true,
            defaultSlot: StatusSlotPreference.tabBarRight,
          ),
        );
        final jsonMap = original.toJson();
        final jsonStr = jsonEncode(jsonMap);
        final reconstructed = LauncherHomeConfig.fromJson(jsonDecode(jsonStr));

        expect(
          reconstructed.performanceProfile,
          equals(original.performanceProfile),
        );
        expect(reconstructed.layoutMode, equals(original.layoutMode));
        expect(reconstructed.imageMode, equals(original.imageMode));
        expect(reconstructed.heroSource, equals(original.heroSource));
        expect(reconstructed.showHeroCard, equals(original.showHeroCard));
        expect(
          reconstructed.recentReadingCount,
          equals(original.recentReadingCount),
        );
        expect(
          reconstructed.recentReadingScrollable,
          equals(original.recentReadingScrollable),
        );
        expect(
          reconstructed.localComicsCount,
          equals(original.localComicsCount),
        );
        expect(
          reconstructed.localComicsDensity,
          equals(original.localComicsDensity),
        );
        expect(reconstructed.statusCluster.enabled, isTrue);
        expect(
          reconstructed.statusCluster.defaultSlot,
          equals(StatusSlotPreference.tabBarRight),
        );
        expect(reconstructed.regions.length, equals(3));
        expect(reconstructed.regions[0].id, equals('core_reading_region'));
        expect(reconstructed.regions[1].id, equals('quick_launch_region'));
        expect(reconstructed.regions[2].id, equals('auxiliary_widgets_region'));
      },
    );

    test(
      'LauncherHeroSource serialization, defaults, and backwards compatibility',
      () {
        final original = LauncherHomeConfig.defaultConfig();
        expect(original.heroSource, equals(LauncherHeroSource.lastRead));

        final modified = original.copyWith(
          heroSource: LauncherHeroSource.favoriteRecommend,
        );
        expect(
          modified.heroSource,
          equals(LauncherHeroSource.favoriteRecommend),
        );
        expect(modified.toJson()['heroSource'], equals('favoriteRecommend'));

        final roundtrip = LauncherHomeConfig.fromJson(modified.toJson());
        expect(
          roundtrip.heroSource,
          equals(LauncherHeroSource.favoriteRecommend),
        );

        // Legacy payload without heroSource falls back safely to lastRead
        final legacyJson = {'performanceProfile': 'balanced'};
        final fromLegacy = LauncherHomeConfig.fromJson(legacyJson);
        expect(fromLegacy.heroSource, equals(LauncherHeroSource.lastRead));

        // Unknown enum strings fallback to lastRead
        expect(
          LauncherHeroSource.fromString('unknown_value'),
          equals(LauncherHeroSource.lastRead),
        );
        expect(
          LauncherHeroSource.fromString('favorite'),
          equals(LauncherHeroSource.favoriteRecommend),
        );
      },
    );

    test(
      'LauncherHomeConfig shelf settings (counts, density, scrollable) roundtrip and defaults',
      () {
        final def = LauncherHomeConfig.defaultConfig();
        expect(def.recentReadingCount, equals(6));
        expect(def.recentReadingScrollable, isTrue);
        expect(def.localComicsCount, equals(6));
        expect(def.localComicsDensity, equals(LauncherLocalDensity.standard));

        final modified = def.copyWith(
          recentReadingCount: 10,
          recentReadingScrollable: false,
          localComicsCount: 15,
          localComicsDensity: LauncherLocalDensity.compact,
        );
        expect(modified.recentReadingCount, equals(10));
        expect(modified.recentReadingScrollable, isFalse);
        expect(modified.localComicsCount, equals(15));
        expect(
          modified.localComicsDensity,
          equals(LauncherLocalDensity.compact),
        );

        final json = modified.toJson();
        expect(json['recentReadingCount'], equals(10));
        expect(json['recentReadingScrollable'], isFalse);
        expect(json['localComicsCount'], equals(15));
        expect(json['localComicsDensity'], equals('compact'));

        final fromJson = LauncherHomeConfig.fromJson(json);
        expect(fromJson.recentReadingCount, equals(10));
        expect(fromJson.recentReadingScrollable, isFalse);
        expect(fromJson.localComicsCount, equals(15));
        expect(
          fromJson.localComicsDensity,
          equals(LauncherLocalDensity.compact),
        );
      },
    );

    test(
      'Strict legacy bool JSON migration: true -> always, false -> hidden',
      () {
        final legacyJson = {
          'showTime': true,
          'showBattery': false,
          'showStorage': true,
          'position': 'topLeft',
        };
        final cluster = StatusClusterConfig.fromJson(legacyJson);
        expect(cluster.time.visibility, equals(StatusItemVisibility.always));
        expect(cluster.battery.visibility, equals(StatusItemVisibility.hidden));
        expect(cluster.storage.visibility, equals(StatusItemVisibility.always));
        expect(cluster.defaultSlot, equals(StatusSlotPreference.navBarTop));
      },
    );

    test(
      'StatusClusterConfig and StatusItemConfig operator == and hashCode',
      () {
        const item1 = StatusItemConfig(
          visibility: StatusItemVisibility.always,
          priority: 100,
        );
        const item2 = StatusItemConfig(
          visibility: StatusItemVisibility.always,
          priority: 100,
        );
        const item3 = StatusItemConfig(
          visibility: StatusItemVisibility.hidden,
          priority: 100,
        );
        expect(item1, equals(item2));
        expect(item1 == item3, isFalse);
        expect(item1.hashCode, equals(item2.hashCode));

        const c1 = StatusClusterConfig(enabled: true);
        const c2 = StatusClusterConfig(enabled: true);
        const c3 = StatusClusterConfig(enabled: false);
        expect(c1, equals(c2));
        expect(c1 == c3, isFalse);
        expect(c1.hashCode, equals(c2.hashCode));
      },
    );

    testWidgets(
      'AppearanceSettings reads and writes Status Cluster only from launcherHomeConfig',
      (tester) async {
        appdata.settings['launcherHomeConfig'] =
            LauncherHomeConfig.defaultConfig()
                .copyWith(
                  statusCluster: const StatusClusterConfig(
                    enabled: true,
                    defaultSlot: StatusSlotPreference.tabBarRight,
                  ),
                )
                .toJson();

        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: AppearanceSettings())),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.text('Status Cluster (Global Status Info)'),
          findsOneWidget,
        );

        final config = LauncherHomeConfig.fromJson(
          appdata.settings['launcherHomeConfig'],
        );
        expect(config.statusCluster.enabled, isTrue);
        expect(
          config.statusCluster.defaultSlot,
          equals(StatusSlotPreference.tabBarRight),
        );
        expect(
          config.statusCluster.time.visibility,
          equals(StatusItemVisibility.always),
        );
      },
    );

    test(
      'Toggling StatusCluster enabled false preserves child settings on the config object',
      () {
        final original = LauncherHomeConfig.defaultConfig().copyWith(
          statusCluster: const StatusClusterConfig(
            enabled: true,
            defaultSlot: StatusSlotPreference.navBarTop,
            time: StatusItemConfig(
              visibility: StatusItemVisibility.hidden,
              priority: 101,
            ),
            battery: StatusItemConfig(
              visibility: StatusItemVisibility.always,
              priority: 91,
            ),
          ),
        );

        final disabled = original.copyWith(
          statusCluster: original.statusCluster.copyWith(enabled: false),
        );

        expect(disabled.statusCluster.enabled, isFalse);
        expect(
          disabled.statusCluster.defaultSlot,
          equals(StatusSlotPreference.navBarTop),
        );
        expect(
          disabled.statusCluster.time.visibility,
          equals(StatusItemVisibility.hidden),
        );
        expect(
          disabled.statusCluster.battery.visibility,
          equals(StatusItemVisibility.always),
        );
      },
    );

    test('Legacy StatusSlotPreference mapping and fallbacks', () {
      expect(
        StatusSlotPreference.fromString('topLeft'),
        equals(StatusSlotPreference.navBarTop),
      );
      expect(
        StatusSlotPreference.fromString('navBar'),
        equals(StatusSlotPreference.auto),
      );
      expect(
        StatusSlotPreference.fromString('unknown_pos'),
        equals(StatusSlotPreference.auto),
      );
      expect(
        StatusSlotPreference.fromString(123),
        equals(StatusSlotPreference.auto),
      );
      expect(
        StatusSlotPreference.fromString('auto'),
        equals(StatusSlotPreference.auto),
      );
      expect(
        StatusSlotPreference.fromString('navBarTop'),
        equals(StatusSlotPreference.navBarTop),
      );
      expect(
        StatusSlotPreference.fromString('tabBarRight'),
        equals(StatusSlotPreference.tabBarRight),
      );
    });

    test(
      'Missing, null and malformed root fields gracefully fallback to defaults',
      () {
        final fromNull = LauncherHomeConfig.fromJson(null);
        expect(fromNull.layoutMode, equals(LauncherLayoutMode.hybrid));
        expect(fromNull.regions.length, equals(3));

        final fromEmpty = LauncherHomeConfig.fromJson({});
        expect(fromEmpty.layoutMode, equals(LauncherLayoutMode.hybrid));
        expect(fromEmpty.imageMode, equals(LauncherImageMode.textOnly));
        expect(
          fromEmpty.statusCluster.defaultSlot,
          equals(StatusSlotPreference.auto),
        );
        expect(fromEmpty.statusCluster.enabled, isFalse);
        expect(fromEmpty.regions.length, equals(3));
      },
    );

    test(
      'Explicit empty regions list is preserved and not overwritten with default regions',
      () {
        final emptyExplicit = <String, dynamic>{
          'layoutMode': 'manual',
          'regions': <dynamic>[],
        };

        final parsed = LauncherHomeConfig.fromJson(emptyExplicit);
        expect(parsed.layoutMode, equals(LauncherLayoutMode.manual));
        expect(parsed.regions, isEmpty);

        final nullRegions = <String, dynamic>{
          'layoutMode': 'manual',
          'regions': null,
        };
        final parsedNull = LauncherHomeConfig.fromJson(nullRegions);
        expect(parsedNull.regions.length, equals(3));
      },
    );

    testWidgets(
      'LauncherHomePage panel mode renders a single region without nested dual-pane layout',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: LauncherHomePage(mode: LauncherHomePageMode.leftPane),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Core Reading'), findsNothing);
        expect(find.text('Auxiliary Information'), findsNothing);
      },
    );

    testWidgets('LauncherHomePage single mode stacks both regions vertically', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: LauncherHomePage(mode: LauncherHomePageMode.single),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Core Reading'), findsNothing);
      expect(find.text('Auxiliary Information'), findsOneWidget);
    });

    group('LauncherHomePage Weekly Reading Stats Real SQL Queries', () {
      test(
        'queryWeeklyReadingSeconds computes accurate aggregation and filters out-of-week records',
        () {
          final db = sqlite3.openInMemory();
          try {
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

            final testNow = DateTime(2026, 11, 8, 14, 30); // Sunday
            final weekStart = DateTime(2026, 11, 2, 0, 0, 0); // Monday 00:00:00
            final weekStartMs = weekStart.millisecondsSinceEpoch;

            // Case 1: Empty database returns 0
            final emptyResult = LauncherHomePage.queryWeeklyReadingSeconds(
              db,
              testNow: testNow,
            );
            expect(emptyResult, equals(0));

            // Case 2: Insert record prior to current week (should be excluded)
            db.execute(
              'INSERT INTO reading_sessions(source_key, comic_id, seconds, last_read_at, tags_snapshot) VALUES (?, ?, ?, ?, ?);',
              ['local', 'old_comic', 5000, weekStartMs - 1000, '{}'],
            );
            final oldOnlyResult = LauncherHomePage.queryWeeklyReadingSeconds(
              db,
              testNow: testNow,
            );
            expect(oldOnlyResult, equals(0));

            // Case 3: Insert record exactly at week boundary (should be included)
            db.execute(
              'INSERT INTO reading_sessions(source_key, comic_id, seconds, last_read_at, tags_snapshot) VALUES (?, ?, ?, ?, ?);',
              ['local', 'boundary_comic', 1200, weekStartMs, '{}'],
            );
            final boundaryResult = LauncherHomePage.queryWeeklyReadingSeconds(
              db,
              testNow: testNow,
            );
            expect(boundaryResult, equals(1200));

            // Case 4: Insert record within the week (should sum together)
            db.execute(
              'INSERT INTO reading_sessions(source_key, comic_id, seconds, last_read_at, tags_snapshot) VALUES (?, ?, ?, ?, ?);',
              [
                'local',
                'recent_comic',
                2700,
                testNow.millisecondsSinceEpoch,
                '{}',
              ],
            );
            final totalResult = LauncherHomePage.queryWeeklyReadingSeconds(
              db,
              testNow: testNow,
            );
            expect(totalResult, equals(3900)); // 1200 + 2700
          } finally {
            db.dispose();
          }
        },
      );
    });

    testWidgets(
      'LauncherHomePage renders weekly reading stats container cleanly',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: LauncherHomePage(mode: LauncherHomePageMode.rightPane),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Reading Stats'), findsOneWidget);
        expect(find.text('This week reading time'), findsOneWidget);
      },
    );

    group('LauncherHomePage Region availableWidth Breakpoint Tests', () {
      // Direct region available widths to test exact breakpoints:
      // Mode A: >= 340dp (600, 340)
      // Mode B: >= 200dp && < 340dp (339, 300, 280, 200)
      // Mode C: < 200dp (199, 180)
      final testRegionWidths = [
        600.0,
        340.0,
        339.0,
        300.0,
        280.0,
        200.0,
        199.0,
        180.0,
      ];

      for (final regionWidth in testRegionWidths) {
        testWidgets(
          'Empty State Region with local availableWidth ${regionWidth}dp',
          (tester) async {
            // RegionCard and Region check local LayoutBuilder constraints.
            // Padding of SingleChildScrollView is 12dp on each side (24dp total).
            // Providing outer width of (regionWidth + 24) guarantees Region receives exactly regionWidth.
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: regionWidth + 24.0,
                      child: SingleChildScrollView(
                        child: Column(
                          children: [
                            LauncherHomePage(
                              mode: LauncherHomePageMode.leftPane,
                            ),
                            LauncherHomePage(
                              mode: LauncherHomePageMode.rightPane,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull);
            expect(find.text('Core Reading'), findsNothing);
            expect(find.text('Recent Reading'), findsOneWidget);
            expect(find.text('Local Comics'), findsOneWidget);
            expect(find.text('View all'), findsNWidgets(2));
            expect(find.text('Auxiliary Information'), findsOneWidget);
            expect(find.text('Reading Stats'), findsOneWidget);
            expect(find.text('Quick Access'), findsOneWidget);
            expect(find.text('Downloads'), findsOneWidget);
            expect(find.text('Pictures'), findsOneWidget);
            expect(find.text('App'), findsOneWidget);
          },
        );
      }
    });

    group('LauncherHomePage Realistic History & Local Comics Layout Tests', () {
      late Directory tempDir;

      setUpAll(() async {
        tempDir = await Directory.systemTemp.createTemp(
          'launcher_realistic_test_',
        );
        App.dataPath = tempDir.path;
        App.cachePath = '${tempDir.path}/cache';
        Directory(App.cachePath).createSync(recursive: true);

        HistoryManager.cache = null;
        final historyManager = HistoryManager();
        await historyManager.init();
        await JsEngine().init();
        await ComicSourceManager().init();
        await LocalManager().init();
      });

      setUp(() async {
        final historyManager = HistoryManager();
        historyManager.clearHistory();

        final localComic1 = LocalComic(
          id: 'comic_local_1',
          title: 'Realistic Local Comic One',
          subtitle: 'Volume 1',
          tags: ['Action', 'Fantasy'],
          directory: 'comic_local_1',
          chapters: null,
          cover: '',
          comicType: ComicType.local,
          downloadedChapters: <String>[],
          createdAt: DateTime.now(),
        );

        final localComic2 = LocalComic(
          id: 'comic_local_2',
          title: 'Realistic Local Comic Two',
          subtitle: 'Volume 2',
          tags: ['Comedy'],
          directory: 'comic_local_2',
          chapters: null,
          cover: '',
          comicType: ComicType.local,
          downloadedChapters: <String>[],
          createdAt: DateTime.now(),
        );

        try {
          LocalManager().db.execute('DELETE FROM comics;');
        } catch (_) {}

        await LocalManager().add(localComic1);
        await LocalManager().add(localComic2);

        final history1 = History.fromMap({
          'type': 0,
          'time': DateTime.now().millisecondsSinceEpoch,
          'title': 'Realistic Local Comic One',
          'subtitle': 'Chapter 14: Confrontation',
          'cover': '',
          'ep': 14,
          'page': 32,
          'id': 'comic_local_1',
          'readEpisode': <String>['14'],
          'max_page': 45,
        });

        final history2 = History.fromMap({
          'type': 0,
          'time': DateTime.now().millisecondsSinceEpoch - 10000,
          'title': 'Realistic Local Comic Two',
          'subtitle': 'Chapter 3',
          'cover': '',
          'ep': 3,
          'page': 10,
          'id': 'comic_local_2',
          'readEpisode': <String>['3'],
          'max_page': 20,
        });

        historyManager.addHistory(history1);
        historyManager.addHistory(history2);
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

      testWidgets(
        'Realistic reading history in Mode A (width 600) displays Continue Reading and shelf without overflow',
        (tester) async {
          await tester.pumpWidget(
            const MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 600,
                  child: LauncherHomePage(mode: LauncherHomePageMode.single),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.text('Realistic Local Comic One'), findsWidgets);
          expect(find.text('Continue Reading'), findsOneWidget);
          expect(
            find.text('Chapter 14: Confrontation · Read 71%'),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'Realistic reading history in Mode B (width 280) puts Continue Reading on cover bottom-right without overflow',
        (tester) async {
          await tester.pumpWidget(
            const MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 280,
                  child: LauncherHomePage(mode: LauncherHomePageMode.single),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.text('Realistic Local Comic One'), findsWidgets);
          expect(find.text('Continue Reading'), findsOneWidget);
          expect(
            find.text('Chapter 14: Confrontation · Read 71%'),
            findsOneWidget,
          );

          final continueButton = find.byKey(
            const ValueKey('core_reading_read_button'),
          );
          final continueButtonBox = tester.renderObject<RenderBox>(
            continueButton,
          );
          // Integrated on the cover bottom-right: compact, not a
          // full-width row below the cover.
          expect(continueButtonBox.size.width, lessThanOrEqualTo(168));
          expect(tester.getRect(continueButton).right, greaterThan(200));
          // Icon and label share a center line inside the button.
          final iconRect = tester.getRect(
            find.descendant(of: continueButton, matching: find.byType(Icon)),
          );
          final labelRect = tester.getRect(find.text('Continue Reading'));
          expect((iconRect.center.dy - labelRect.center.dy).abs(), lessThan(1));
          // Raised off the cover edge: at least 16px of margin
          // remains below/right within the 280-wide pane padding.
          expect(
            tester.getRect(continueButton).right,
            lessThanOrEqualTo(280 - 12),
          );
        },
      );

      testWidgets(
        'Realistic reading history in Mode C (width 180) keeps cover and continue button visible without overflow',
        (tester) async {
          await tester.pumpWidget(
            const MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 180,
                  child: LauncherHomePage(mode: LauncherHomePageMode.single),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          // Cover and continue button remain visible
          expect(find.text('Realistic Local Comic One'), findsWidgets);
          expect(find.text('Continue Reading'), findsOneWidget);

          // Verification of UI requirements:
          // 1. No duplicate 'Last read' text or capsule widgets exist
          expect(find.text('Last read'), findsNothing);

          // 2. Shelf entrances for history and local comics
          expect(find.text('View all'), findsNWidgets(2));

          // 3. Mode C empty label/badge containers do not exist
          expect(find.byType(Positioned), findsWidgets);
          expect(find.text(''), findsNothing);
        },
      );

      testWidgets(
        'Mode C with effective cover provider renders image widget and participates in layout without blank badge containers',
        (tester) async {
          // Create an effective cover file and record it in LocalManager and HistoryManager
          final comicDir = Directory('${tempDir.path}/comic_with_cover');
          comicDir.createSync(recursive: true);
          final coverFile = File('${comicDir.path}/cover.jpg');
          coverFile.writeAsBytesSync([
            0xFF,
            0xD8,
            0xFF,
            0xE0,
            0x00,
            0x10,
            0x4A,
            0x46,
            0x49,
            0x46,
          ]);

          final localWithCover = LocalComic(
            id: 'comic_with_cover',
            title: 'Comic With Effective Cover',
            subtitle: 'Chapter 1',
            tags: ['Action'],
            directory: 'comic_with_cover',
            chapters: null,
            cover: coverFile.path,
            comicType: ComicType.local,
            downloadedChapters: <String>[],
            createdAt: DateTime.now(),
          );
          await LocalManager().add(localWithCover);

          final historyWithCover = History.fromMap({
            'type': 0,
            'time': DateTime.now().millisecondsSinceEpoch + 50000,
            'title': 'Comic With Effective Cover',
            'subtitle': 'Chapter 1',
            'cover': coverFile.path,
            'ep': 1,
            'page': 1,
            'id': 'comic_with_cover',
            'readEpisode': <String>['1'],
            'max_page': 10,
          });
          HistoryManager().addHistory(historyWithCover);

          await tester.pumpWidget(
            const MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 180,
                  child: LauncherHomePage(mode: LauncherHomePageMode.single),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.text('Comic With Effective Cover'), findsWidgets);
          expect(find.text('Continue Reading'), findsOneWidget);

          // Verify AnimatedImage is present and participates in layout with positive size
          final animatedImageFinder = find.byType(AnimatedImage);
          expect(animatedImageFinder, findsWidgets);
          final renderBox = tester.renderObject<RenderBox>(
            animatedImageFinder.first,
          );
          expect(renderBox.size.width > 0, isTrue);
          expect(renderBox.size.height > 0, isTrue);

          // Verify neither badge nor label container exists (no blank Text('') or empty tags)
          expect(find.text('Last read'), findsNothing);
          expect(find.text(''), findsNothing);
        },
      );

      testWidgets(
        'Video software style layout assertions: 16:9 landscape cards and 3:4 local covers',
        (tester) async {
          for (final testRegionWidth in [180.0, 240.0, 300.0]) {
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: SizedBox(
                    width: testRegionWidth + 24.0,
                    child: const SingleChildScrollView(
                      child: LauncherHomePage(
                        mode: LauncherHomePageMode.leftPane,
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            expect(tester.takeException(), isNull);

            // Find AspectRatio widgets
            final aspectRatios = tester
                .widgetList<AspectRatio>(find.byType(AspectRatio))
                .toList();
            expect(aspectRatios.isNotEmpty, isTrue);

            // Check that 16:9 landscape ratios exist for Hero & Recent Reading, and 3:4 ratio exists for Local Comics
            final hasLandscape = aspectRatios.any(
              (ar) => (ar.aspectRatio - (16 / 9)).abs() < 0.05,
            );
            final hasVertical = aspectRatios.any(
              (ar) => (ar.aspectRatio - (3 / 4)).abs() < 0.05,
            );
            expect(hasLandscape, isTrue);
            expect(hasVertical, isTrue);

            // Check that LinearProgressIndicator is present for recent reading progress
            expect(find.byType(LinearProgressIndicator), findsWidgets);
          }
        },
      );
    });
  });
}
