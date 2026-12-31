import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(String key, String title, {int secs = 0, String? cover}) =>
    TopicWorkItem(
      workKey: key,
      memberKeys: [key],
      title: title,
      cover: cover,
      inFavorite: true,
      hasProgress: secs > 0,
      totalReadSeconds: secs,
      maxSourceTier: 3,
    );

TopicSnapshot _snapshot() {
  final albumA = TopicAlbum(
    id: 'auto:tag:campus',
    title: 'Campus',
    kind: TopicKind.tag,
    works: [
      _work(
        'srcA@1',
        'Campus One',
        secs: 3600,
        cover: '',
      ),
      _work('srcA@2', 'Campus Two'),
    ],
    favoriteCount: 2,
    totalReadSeconds: 3600,
    isPinned: true,
  );
  final albumB = TopicAlbum(
    id: 'custom:mine',
    title: 'Mine',
    kind: TopicKind.custom,
    works: [_work('srcB@3', 'Mine One'), _work('srcB@4', 'Mine Two')],
    favoriteCount: 1,
  );
  return (
    works: [...albumA.works, ...albumB.works],
    autoAlbums: [albumA],
    smartAlbums: const <TopicAlbum>[],
    customAlbums: [albumB],
    knownKeys: {'srcA@1', 'srcA@2', 'srcB@3', 'srcB@4'},
    aliasLookup: const {},
    candidates: const [],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  group('config model', () {
    test(
      'randomTopic/showTopicsShelf/heroRandomTopicId defaults+roundtrip',
      () {
        const config = LauncherHomeConfig();
        expect(config.showTopicsShelf, isTrue);
        expect(config.heroRandomTopicId, isNull);
        expect(LauncherHeroSource.randomTopic.isRandom, isTrue);
        expect(
          LauncherHeroSource.fromString('randomTopic'),
          LauncherHeroSource.randomTopic,
        );

        final changed = config.copyWith(
          heroSource: LauncherHeroSource.randomTopic,
          showTopicsShelf: false,
          heroRandomTopicId: 'auto:tag:campus',
        );
        final restored = LauncherHomeConfig.fromJson(
          jsonDecode(jsonEncode(changed.toJson())),
        );
        expect(restored.heroSource, LauncherHeroSource.randomTopic);
        expect(restored.showTopicsShelf, isFalse);
        expect(restored.heroRandomTopicId, 'auto:tag:campus');

        final cleared = changed.copyWith(clearHeroRandomTopicId: true);
        expect(cleared.heroRandomTopicId, isNull);
        // Missing/empty/wrong-type fall back safely.
        expect(LauncherHomeConfig.fromJson({}).showTopicsShelf, isTrue);
        expect(
          LauncherHomeConfig.fromJson({
            'heroRandomTopicId': '',
          }).heroRandomTopicId,
          isNull,
        );
        expect(
          LauncherHomeConfig.fromJson({
            'heroRandomTopicId': 42,
          }).heroRandomTopicId,
          isNull,
        );
      },
    );
  });

  group('resolveHeroList randomTopic', () {
    test('locked topic only, groupName is album title', () {
      final list = LauncherHomePage.resolveHeroListForTesting(
        heroSource: LauncherHeroSource.randomTopic,
        config: const LauncherHomeConfig(
          heroSource: LauncherHeroSource.randomTopic,
          heroRandomTopicId: 'custom:mine',
          heroCarouselCount: 10,
        ),
        randomSeed: 7,
        topicSnapshot: _snapshot(),
      );
      expect(list.length, 2);
      expect(list.map((e) => e.title).toSet(), {'Mine One', 'Mine Two'});
      expect(list.every((e) => e.groupName == 'Mine'), isTrue);
    });

    test('seeded pick deterministic; unknown locked id falls back', () {
      List<String> run(String? locked) =>
          LauncherHomePage.resolveHeroListForTesting(
            heroSource: LauncherHeroSource.randomTopic,
            config: LauncherHomeConfig(
              heroSource: LauncherHeroSource.randomTopic,
              heroRandomTopicId: locked,
              heroCarouselCount: 10,
            ),
            randomSeed: 42,
            topicSnapshot: _snapshot(),
          ).map((e) => e.groupName!).toSet().toList();
      expect(run(null), run(null));
      expect(run(null).length, 1);
      expect(run('no:such:topic'), run(null));
    });

    test('empty pool / null snapshot safe empty', () {
      const empty = (
        works: <TopicWorkItem>[],
        autoAlbums: <TopicAlbum>[],
        smartAlbums: const <TopicAlbum>[],
        customAlbums: <TopicAlbum>[],
        knownKeys: <String>{},
        aliasLookup: <String, String>{},
        candidates: <TopicCandidateComic>[],
      );
      expect(
        LauncherHomePage.resolveHeroListForTesting(
          heroSource: LauncherHeroSource.randomTopic,
          topicSnapshot: empty,
        ),
        isEmpty,
      );
      expect(
        LauncherHomePage.resolveHeroListForTesting(
          heroSource: LauncherHeroSource.randomTopic,
        ),
        isEmpty,
      );
    });
  });

  group('topics shelf', () {
    Future<void> pumpRegion(WidgetTester tester, bool show) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: LauncherHomePage.coreReadingForTesting(
                config: LauncherHomeConfig(
                  showTopicsShelf: show,
                  topicsShelfStyle: TopicsShelfStyle.classic,
                ),
                topicSnapshot: _snapshot(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('show/hide + tap card opens TopicHubPage', (tester) async {
      await pumpRegion(tester, true);
      expect(find.text('Topics'), findsOneWidget);
      expect(find.byKey(const ValueKey('topics_shelf_list')), findsOneWidget);
      expect(find.text('Campus'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('topics_shelf_auto:tag:campus')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TopicHubPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('shelf stats vertical lines, height 118, no dot line',
        (tester) async {
      await pumpRegion(tester, true);
      final campusCard =
          find.byKey(const ValueKey('topics_shelf_auto:tag:campus'));
      expect(
        find.descendant(of: campusCard, matching: find.text('2 works')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: campusCard, matching: find.text('2 Favorites')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: campusCard, matching: find.text('1 小时')),
        findsOneWidget,
      );
      final shelf = find.byKey(const ValueKey('topics_shelf_list'));
      expect(
        find.descendant(of: shelf, matching: find.textContaining('·')),
        findsNothing,
      );
      expect(tester.getSize(shelf).height, 118);
      expect(tester.takeException(), isNull);
    });

    testWidgets('shelf narrow 200 + textScaler 1.3 zero overflow',
        (tester) async {
      tester.view.physicalSize = const Size(200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(200, 800),
              textScaler: TextScaler.linear(1.3),
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                child: LauncherHomePage.coreReadingForTesting(
                  config: const LauncherHomeConfig(
                    showTopicsShelf: true,
                    topicsShelfStyle: TopicsShelfStyle.classic,
                  ),
                  topicSnapshot: _snapshot(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('2 works'), findsWidgets);
      final shelf = find.byKey(const ValueKey('topics_shelf_list'));
      expect(tester.getSize(shelf).height, 126);
      expect(tester.takeException(), isNull);
    });

    testWidgets('hidden when showTopicsShelf false', (tester) async {
      await pumpRegion(tester, false);
      expect(find.byKey(const ValueKey('topics_shelf_list')), findsNothing);
      expect(find.text('Topics'), findsNothing);
    });

    testWidgets('shelf cover card narrow 200 zero overflow', (tester) async {
      tester.view.physicalSize = const Size(200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: LauncherHomePage.coreReadingForTesting(
                config: const LauncherHomeConfig(
                  showTopicsShelf: true,
                  topicsShelfStyle: TopicsShelfStyle.classic,
                ),
                topicSnapshot: _snapshot(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(TopicAlbumCoverPreview), findsWidgets);
      expect(find.textContaining('0 Favorites'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('appearance wiring', () {
    testWidgets('randomTopic target selector, folder hidden, shelf switch', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      appdata.settings['launcherHomeEnabled'] = true;
      appdata.settings['launcherHomeConfig'] = const LauncherHomeConfig(
        heroSource: LauncherHeroSource.randomTopic,
      ).toJson();
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: AppearanceSettings())),
      );
      await tester.pump();
      expect(find.text('Random topic'), findsWidgets);
      expect(find.text('Target topic'), findsOneWidget);
      expect(find.text('Auto (random topic)'), findsOneWidget);
      expect(find.text('Core Reading favorite group'), findsNothing);
      expect(find.text('Show Topics shelf'), findsOneWidget);

      await tester.tap(find.text('Show Topics shelf'));
      await tester.pump();
      final saved = LauncherHomeConfig.fromJson(
        appdata.settings['launcherHomeConfig'],
      );
      expect(saved.showTopicsShelf, isFalse);
      expect(saved.heroSource, LauncherHeroSource.randomTopic);
      expect(tester.takeException(), isNull);
    });
  });

  group('translation keys', () {
    test('four sections, no duplicates', () {
      final raw = File('assets/translation.json').readAsStringSync();
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      const keys = [
        'Random topic',
        'Target topic',
        'Auto (random topic)',
        'Show Topics shelf',
        'Topics',
        'No topics yet',
      ];
      for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
        final map = decoded[section] as Map<String, dynamic>;
        for (final key in keys) {
          expect(map[key], isA<String>(), reason: '$section $key');
          expect((map[key] as String).isNotEmpty, isTrue);
        }
      }
      final en = decoded['en_US'] as Map<String, dynamic>;
      expect(en['专题随机'], 'Random topic');
      expect(en['目标专题'], 'Target topic');
      expect(en['自动（随机专题）'], 'Auto (random topic)');
      expect(en['显示专题货架'], 'Show Topics shelf');
      final keyLine = RegExp(r'^    "((?:[^"\\]|\\.)*)":', multiLine: true);
      var section = '';
      final seen = <String, Set<String>>{};
      for (final line in raw.split('\n')) {
        final trimmed = line.trim();
        if (trimmed == '"zh_CN": {') section = 'zh_CN';
        if (trimmed == '"zh_TW": {') section = 'zh_TW';
        if (trimmed == '"en_US": {') section = 'en_US';
        final m = keyLine.firstMatch(line);
        if (m != null && section.isNotEmpty) {
          expect(
            seen.putIfAbsent(section, () => <String>{}).add(m.group(1)!),
            isTrue,
            reason: 'duplicate $section ${m.group(1)}',
          );
        }
      }
    });
  });
}
