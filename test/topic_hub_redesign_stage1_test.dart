import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/foundation/topic/tag_extraction.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(String key, {String? title, String? cover}) =>
    TopicWorkItem(
      workKey: key,
      memberKeys: [key],
      title: title ?? 'Work $key',
      cover: cover ?? '',
      inFavorite: true,
      canonicalTags: const {'campus'},
    );

TopicAlbum _album({List<TopicWorkItem>? works}) => TopicAlbum(
  id: 'custom:layout',
  title: 'Layout Topic With A Long Title',
  kind: TopicKind.custom,
  works:
      works ??
      [
        _work('local@1', title: 'First Work', cover: 'first.jpg'),
        _work('local@2', title: 'Second Work', cover: 'second.jpg'),
      ],
  favoriteCount: 2,
  totalReadSeconds: 3600,
);

TopicSnapshot _snapshot(TopicAlbum album) => (
  works: album.works,
  autoAlbums: const [],
  smartAlbums: const <TopicAlbum>[],
  customAlbums: [album],
  knownKeys: {for (final w in album.works) ...w.memberKeys},
  aliasLookup: const {},
  candidates: const [],
);

ComicDetails _details({String sourceKey = 'src'}) => ComicDetails.fromJson({
  'title': 'Real Title',
  'subtitle': null,
  'cover': 'real.jpg',
  'description': '',
  'tags': <String, List<String>>{},
  'chapters': null,
  'sourceKey': sourceKey,
  'comicId': '1',
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('read-time parent namespaces filtered, explicit opt-in retained', () {
    final structured = ComicMetaRecord(
      sourceKey: 'src',
      comicId: '1',
      tags: const {
        '最近阅读时间': ['2026-01-01'],
        '阅读时间': ['1小时'],
        'female': ['campus'],
      },
    );
    expect(extractMetaTagsForDimension(structured, dimension: 'all'), {
      'campus',
    });
    expect(
      extractMetaTagParentsForDimension(
        structured,
        dimension: 'all',
      ).map((e) => e.parent),
      ['female'],
    );
    final flat = ComicMetaRecord(
      sourceKey: 'src',
      comicId: '1',
      plainTags: const ['最近阅读:昨天', 'last_read_time:today', 'female:campus'],
    );
    expect(extractMetaTagsForDimension(flat, dimension: 'all'), {'campus'});
    expect(
      extractMetaTagsForDimension(
        structured,
        dimension: 'all',
        dimensions: const {'最近阅读时间': 'history'},
      ),
      containsAll(['2026-01-01', 'campus']),
    );
    for (final key in [
      '最近阅读时间',
      '最近閱讀時間',
      '阅读时间',
      '閱讀時間',
      '最近阅读',
      '最近閱讀',
      'last-read',
      'last_read_time',
      'read time',
      'reading_time',
    ]) {
      expect(isNonContentTagNamespace(key), isTrue, reason: key);
    }
  });

  test('meta revision increments and single-key patch preserves user data', () {
    final dir = Directory.systemTemp.createTempSync('redesign_meta');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final cache = ComicMetaCache.forTesting(
      dbPath: '${dir.path}/comic_meta_cache.db',
    );
    final before = cache.revision.value;
    cache.observeDetails(_details());
    expect(cache.revision.value, before + 1);
    final records = cache.getByKeys(['src@1']);
    final patched = patchTopicWorkFromMeta(
      _work('src@1', title: 'https://example.invalid/g/1/', cover: ''),
      records,
    );
    expect(patched.title, 'Real Title');
    expect(patched.cover, 'real.jpg');
    final preserved = patchTopicWorkFromMeta(
      _work('src@1', title: 'My Rename', cover: 'mine.jpg'),
      records,
    );
    expect(preserved.title, 'My Rename');
    expect(preserved.cover, 'mine.jpg');
    cache.dispose();
  });

  test('hub card config roundtrip and safe fallbacks', () {
    const scope = TopicScopeConfig(
      hubCardStyle: TopicHubCardStyle.grid,
      hubCardSize: TopicHubCardSize.large,
    );
    final restored = TopicScopeConfig.fromJson(
      jsonDecode(jsonEncode(scope.toJson())),
    );
    expect(restored.hubCardStyle, TopicHubCardStyle.grid);
    expect(restored.hubCardSize, TopicHubCardSize.large);
    final legacy = TopicScopeConfig.fromJson(const {});
    expect(legacy.hubCardStyle, TopicHubCardStyle.detailedList);
    expect(legacy.hubCardSize, TopicHubCardSize.standard);
    final unknown = TopicScopeConfig.fromJson(const {
      'hubCardStyle': 'mystery',
      'hubCardSize': 'huge',
    });
    expect(unknown.hubCardStyle, TopicHubCardStyle.detailedList);
    expect(unknown.hubCardSize, TopicHubCardSize.standard);
  });

  testWidgets('dual-pane open registers pending and patches without reload', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final oldDualMode = appdata.settings['dualPaneLayoutMode'];
    final oldTabsEnabled = appdata.settings['tabsEnabled'];
    final oldTabletTabMode = appdata.settings['tabletTabMode'];
    appdata.settings['dualPaneLayoutMode'] = 'horizontal';
    appdata.settings['tabsEnabled'] = true;
    appdata.settings['tabletTabMode'] = 'bothPanes';
    final left = TabPaneController(name: 'left');
    final right = TabPaneController(name: 'right');
    TabletDualPaneController.leftTabController = left;
    TabletDualPaneController.rightTabController = right;
    addTearDown(() {
      TabletDualPaneController.leftTabController = null;
      TabletDualPaneController.rightTabController = null;
      appdata.settings['dualPaneLayoutMode'] = oldDualMode;
      appdata.settings['tabsEnabled'] = oldTabsEnabled;
      appdata.settings['tabletTabMode'] = oldTabletTabMode;
      left.dispose();
      right.dispose();
    });
    expect(TabletDualPaneController.isDualPaneUIActive, isTrue);

    var loads = 0;
    final album = TopicAlbum(
      id: 'auto:tag:campus',
      title: 'campus',
      kind: TopicKind.tag,
      works: [
        _work('local@1', title: 'https://example.invalid/g/1/', cover: ''),
      ],
      favoriteCount: 1,
    );
    final repo = TopicRepository(settings: {}, onSave: () {});
    await tester.pumpWidget(
      MaterialApp(
        home: TopicHubPage(
          repository: repo,
          snapshotLoader: (_) {
            loads++;
            return (
              works: album.works,
              autoAlbums: [album],
              smartAlbums: const <TopicAlbum>[],
              customAlbums: const [],
              knownKeys: const {'local@1'},
              aliasLookup: const {},
              candidates: const [],
            );
          },
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Tag topics'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_album_auto:tag:campus')));
    await tester.pumpAndSettle();
    expect(find.text('https://example.invalid/g/1/'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('topic_work_local@1')));
    await tester.pump();
    expect(loads, 1);
    expect(
      [...left.tabs, ...right.tabs].map((t) => t.id),
      contains('comic_local_1'),
    );

    ComicMetaCache().observeDetails(_details(sourceKey: 'local'));
    await tester.pump();
    expect(find.text('Real Title'), findsOneWidget);
    expect(loads, 1);
    await tester.pump(const Duration(seconds: 5));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'three card styles and sizes switch without reload, narrow safe',
    (tester) async {
      addTearDown(tester.view.reset);
      final settings = <String, dynamic>{};
      final repo = TopicRepository(settings: settings, onSave: () {});
      repo.saveScope(
        const TopicScopeConfig(
          pinnedCoverByAlbumId: {'custom:layout': 'local@2'},
        ),
      );
      var loads = 0;
      Future<void> pump(double width) async {
        tester.view.physicalSize = Size(width, 1000);
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: TopicHubPage(
              repository: repo,
              snapshotLoader: (_) {
                loads++;
                return _snapshot(_album());
              },
            ),
          ),
        );
        await tester.pump();
      }

      Future<void> choose(Key key) async {
        await tester.tap(find.byKey(const ValueKey('topic_layout_menu')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(key));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(key));
        await tester.pump();
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
      }

      await pump(360);
      expect(loads, 1);
      expect(find.text('2 works'), findsOneWidget);
      expect(find.text('2 Favorites'), findsOneWidget);
      expect(find.text('1 小时'), findsOneWidget);
      // Stage 8-TopicPolish-2: representative work titles are
      // hidden by default on detailed cards.
      expect(find.text('First Work · Second Work'), findsNothing);
      expect(find.textContaining('·'), findsNothing);
      final preview = tester.widget<TopicAlbumCoverPreview>(
        find.byType(TopicAlbumCoverPreview).first,
      );
      expect(preview.coversOverride!.first.memberKey, 'local@2');

      await choose(const ValueKey('topic_style_compact'));
      expect(repo.loadScope().hubCardStyle, TopicHubCardStyle.compactList);
      await choose(const ValueKey('topic_size_large'));
      expect(repo.loadScope().hubCardSize, TopicHubCardSize.large);
      await choose(const ValueKey('topic_style_grid'));
      expect(repo.loadScope().hubCardStyle, TopicHubCardStyle.grid);
      await choose(const ValueKey('topic_size_compact'));
      expect(repo.loadScope().hubCardSize, TopicHubCardSize.compact);
      expect(loads, 1);

      for (final width in [200.0, 300.0, 360.0]) {
        for (final style in TopicHubCardStyle.values) {
          for (final size in TopicHubCardSize.values) {
            repo.saveScope(
              repo.loadScope().copyWith(hubCardStyle: style, hubCardSize: size),
            );
            // Force a fresh hub state for each geometry while keeping
            // the same repository/scope persistence.
            await tester.pumpWidget(const SizedBox.shrink());
            await pump(width);
            expect(
              find.byKey(const ValueKey('topic_album_custom:layout')),
              findsOneWidget,
              reason: '$width $style $size',
            );
            expect(
              tester.takeException(),
              isNull,
              reason: '$width $style $size',
            );
          }
        }
      }
    },
  );

  test('translation layout keys in three sections, no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Card layout',
      'Detailed list',
      'Compact list',
      'Grid',
      'Card size',
    ];
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[section] as Map<String, dynamic>;
      for (final key in keys) {
        expect(map.containsKey(key), isTrue, reason: '$section $key');
      }
    }
    for (final key in keys) {
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
    }
  });
}
