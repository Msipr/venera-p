import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/launcher_home_page.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

ComicDetails _details({
  String title = 'Real Title',
  String cover = 'real.jpg',
}) => ComicDetails.fromJson({
  'title': title,
  'subtitle': null,
  'cover': cover,
  'description': '',
  'tags': <String, List<String>>{},
  'chapters': null,
  'sourceKey': 'src',
  'comicId': '1',
});

TopicAlbum _album() => TopicAlbum(
  id: 'auto:tag:x',
  title: 'Album',
  kind: TopicKind.tag,
  works: const [],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  group('ComicMetaCache pending merge', () {
    late Directory dir;
    late String dbPath;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('perf_meta');
      dbPath = '${dir.path}/comic_meta_cache.db';
    });
    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('observeDetails visible before debounce flush', () {
      final cache = ComicMetaCache.forTesting(dbPath: dbPath);
      cache.observeDetails(_details());
      expect(cache.pendingCount, 1);
      final byKey = cache.getByKeys(['src@1']);
      expect(byKey['src@1']!.title, 'Real Title');
      expect(byKey['src@1']!.cover, 'real.jpg');
      final all = cache.getAllRecords();
      expect(all.single.title, 'Real Title');
      expect(all.single.cover, 'real.jpg');
      cache.dispose();
    });

    test('low-tier pending does not overwrite tier-3 DB record', () async {
      final cache = ComicMetaCache.forTesting(dbPath: dbPath);
      cache.observeDetails(_details());
      await cache.flushNow();
      cache.observeComics([
        Comic('List Title', 'list.jpg', '1', '', const [], '', 'src', 0, null),
      ]);
      expect(cache.pendingCount, 1);
      final got = cache.getByKeys(['src@1'])['src@1']!;
      expect(got.title, 'Real Title');
      expect(got.cover, 'real.jpg');
      expect(cache.getAllRecords().single.title, 'Real Title');
      cache.dispose();
    });
  });

  test('empty-string cover falls back to same member meta cover', () {
    final works = buildTopicWorks([
      TopicSourceEntry(
        sourceKey: 'src',
        comicId: '1',
        inFavorite: true,
        title: 'Real Title',
        cover: '',
        favoriteTags: const ['campus'],
        meta: ComicMetaRecord(
          sourceKey: 'src',
          comicId: '1',
          title: 'Real Title',
          cover: 'meta.jpg',
          sourceTier: kTierDetail,
        ).normalized(nowMs: 1000),
      ),
    ], scope: const TopicScopeConfig());
    expect(works.single.cover, 'meta.jpg');
  });

  test('loadTopicHubBundle consistent with snapshot + parent groups', () {
    final repo = TopicRepository();
    final bundle = repo.loadTopicHubBundle();
    final snapshot = repo.loadTopicSnapshot();
    final parents = repo.loadTopicParentGroups();
    expect(
      bundle.snapshot.works.map((w) => w.workKey).toList(),
      snapshot.works.map((w) => w.workKey).toList(),
    );
    expect(
      bundle.snapshot.autoAlbums.map((a) => a.id).toList(),
      snapshot.autoAlbums.map((a) => a.id).toList(),
    );
    expect(
      bundle.parentGroups.map((g) => g.parent).toList(),
      parents.map((g) => g.parent).toList(),
    );
  });

  group('topicAlbumStatLines', () {
    test('all non-zero, partial zero, all zero', () {
      // workCount derives from the works list.
      final fullAlbum = TopicAlbum(
        id: 'a',
        title: 'A',
        kind: TopicKind.tag,
        works: const [
          TopicWorkItem(workKey: 's@1', memberKeys: ['s@1'], title: 'One'),
          TopicWorkItem(workKey: 's@2', memberKeys: ['s@2'], title: 'Two'),
        ],
        favoriteCount: 3,
        totalReadSeconds: 3600,
      );
      expect(topicAlbumStatLines(fullAlbum), [
        '2 works',
        '3 Favorites',
        '1 小时',
      ]);
      expect(formatTopicAlbumStats(fullAlbum), '2 works · 3 Favorites · 1 小时');
      final partial = TopicAlbum(
        id: 'b',
        title: 'B',
        kind: TopicKind.tag,
        works: const [
          TopicWorkItem(workKey: 's@1', memberKeys: ['s@1'], title: 'One'),
        ],
      );
      expect(topicAlbumStatLines(partial), ['1 works']);
      expect(topicAlbumStatLines(_album()), isEmpty);
      expect(formatTopicAlbumStats(_album()), '0 works');
    });
  });

  testWidgets('launcher dirty gate: hidden change, visible idle refresh', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    appdata.settings['launcherHomeConfig'] = const LauncherHomeConfig(
      heroSource: LauncherHeroSource.randomFavorites,
    ).toJson();
    Widget app(bool enabled) => MaterialApp(
      home: Scaffold(
        body: TickerMode(enabled: enabled, child: const LauncherHomePage()),
      ),
    );
    await tester.pumpWidget(app(true));
    await tester.pump();
    expect(find.byKey(const ValueKey('core_reading_empty')), findsOneWidget);

    await tester.pumpWidget(app(false));
    await tester.pump();
    appdata.settings['launcherHomeConfig'] = const LauncherHomeConfig(
      heroSource: LauncherHeroSource.lastRead,
      showHeroCard: false,
    ).toJson();
    await tester.pump();
    // No background sync/rebuild while hidden.
    expect(find.byKey(const ValueKey('core_reading_empty')), findsOneWidget);

    await tester.pumpWidget(app(true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // Visible again: dirty sync ran, hero card now hidden.
    expect(find.byKey(const ValueKey('core_reading_empty')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hub return from work refreshes real title', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var real = false;
    var loads = 0;
    final navKey = GlobalKey<NavigatorState>();
    TopicSnapshot loader(TopicScopeConfig scope) {
      loads++;
      final work = TopicWorkItem(
        workKey: 'src@1',
        memberKeys: const ['src@1'],
        title: real ? 'Real Title' : 'https://exhentai.org/g/1/',
        cover: real ? 'real.jpg' : '',
        inFavorite: true,
        canonicalTags: const {'campus'},
      );
      final album = TopicAlbum(
        id: 'auto:tag:campus',
        title: 'campus',
        kind: TopicKind.tag,
        works: [work],
        favoriteCount: 1,
      );
      return (
        works: [work],
        autoAlbums: [album],
        smartAlbums: const <TopicAlbum>[],
        customAlbums: const [],
        knownKeys: const {'src@1'},
        aliasLookup: const {},
        candidates: const [],
      );
    }

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        home: TopicHubPage(
          snapshotLoader: loader,
          onOpenComic: (key) async {
            real = true;
            await navKey.currentState!.push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('Detail dummy')),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final loadsBefore = loads;
    // Search finds the URL-titled work.
    await tester.tap(find.byKey(const ValueKey('topic_search_toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('topic_search_field')),
      'exhentai',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('exhentai'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('topic_search_work_src@1')));
    await tester.pumpAndSettle();
    expect(find.text('Detail dummy'), findsOneWidget);
    navKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(loads, greaterThan(loadsBefore));
    // Search still open with old query; clear and search real title.
    await tester.enterText(
      find.byKey(const ValueKey('topic_search_field')),
      'Real Title',
    );
    await tester.pumpAndSettle();
    expect(find.text('Real Title'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TopicCoverThumb downsamples via ResizeImage', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 64,
            height: 84,
            child: TopicCoverThumb(
              cover: 'file:///tmp/venera_no_such_cover.png',
              memberKey: 'src@1',
              decodeWidth: 64,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.image, isA<ResizeImage>());
    final resize = image.image as ResizeImage;
    // 64 logical * dpr 2 = 128, far below full-size decode.
    expect(resize.width, 128);
    expect(resize.width, inInclusiveRange(64, 800));
    // Let the failing local-file load settle.
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('TopicCoverThumb zero-width constraint does not crash', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 0,
            height: 84,
            child: TopicCoverThumb(
              cover: 'file:///tmp/venera_no_such_cover.png',
              memberKey: 'src@1',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(TopicCoverThumb), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('launcher TickerMode toggle with no dirty data is safe', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    appdata.settings['launcherHomeConfig'] = const LauncherHomeConfig(
      heroSource: LauncherHeroSource.randomFavorites,
    ).toJson();
    Widget app(bool enabled) => MaterialApp(
      home: Scaffold(
        body: TickerMode(enabled: enabled, child: const LauncherHomePage()),
      ),
    );
    // Mount visible with no dirty data: dependency registration must
    // already be in place before any dirty flag is ever set.
    await tester.pumpWidget(app(true));
    await tester.pump();
    await tester.pumpWidget(app(false));
    await tester.pump();
    await tester.pumpWidget(app(true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(LauncherHomePage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
