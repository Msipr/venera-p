import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/network_favorite_snapshot.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/utils/translations.dart';

Comic _comic(
  String id, {
  String title = '',
  List<String>? tags,
  String? subtitle,
  String sourceKey = 'eh',
  String cover = '',
}) => Comic.fromJson({
  'title': title.isEmpty ? 'Title $id' : title,
  'cover': cover,
  'id': id,
  'subTitle': subtitle,
  'tags': tags,
  'description': 'desc $id',
  'maxPage': 42,
  'language': 'ja',
  'favoriteId': 'fav-$id',
  'stars': 4.5,
}, sourceKey);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('net_fav_snapshot_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempDir.path,
        );
    await appdata.init();
    HistoryManager.cache = null;
    await HistoryManager().init();
    LocalFavoritesManager.cache = null;
    await LocalFavoritesManager().init();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
    await AppTranslation.init();
  });

  tearDownAll(() {
    try {
      LocalManager().dispose();
    } catch (_) {}
    HistoryManager.cache = null;
    LocalFavoritesManager.cache = null;
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  setUp(() {
    appdata.settings['quickNavEnabled'] = false;
    appdata.settings['comicListDisplayMode'] = 'continuous';
    appdata.settings['comicDisplayMode'] = 'detailed';
    appdata.settings['comicMetaCacheEnabled'] = false;
  });

  group('snapshot store', () {
    late Directory dir;
    late NetworkFavoriteSnapshotStore store;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('nf_store_');
      store = NetworkFavoriteSnapshotStore.forTesting(
        dbPath: '${dir.path}/snap.db',
      );
    });
    tearDown(() {
      store.dispose();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('read-only empty dir creates no db file', () {
      expect(store.loadScopeComics('eh', ''), isEmpty);
      expect(store.getAllItems(), isEmpty);
      expect(File('${dir.path}/snap.db').existsSync(), isFalse);
    });

    test('roundtrip pages, incomplete refresh keeps tail, complete prunes', () {
      var gen = store.beginRefreshGeneration('eh', '', title: 'EH fav');
      store.recordPage(
        sourceKey: 'eh',
        folderId: '',
        generation: gen,
        pageNo: 1,
        comics: [
          _comic('1', tags: ['female:校园', '搞笑'], subtitle: 'sub1'),
          _comic('2'),
        ],
        maxPage: 2,
      );
      store.recordPage(
        sourceKey: 'eh',
        folderId: '',
        generation: gen,
        pageNo: 2,
        comics: [_comic('3'), _comic('4')],
        maxPage: 2,
        isComplete: true,
      );
      var loaded = store.loadScopeComics('eh', '');
      expect(loaded.map((c) => c.id), ['1', '2', '3', '4']);
      expect(loaded.first.tags, ['female:校园', '搞笑']);
      expect(loaded.first.subtitle, 'sub1');
      expect(loaded.first.favoriteId, 'fav-1');
      expect(loaded.first.language, 'ja');
      expect(loaded.first.stars, 4.5);
      expect(loaded.first.maxPage, 42);

      // Refresh only page 1 (incomplete): page-2 rows survive, new
      // page 1 (reordered, 2 dropped from page 1) comes first.
      gen = store.beginRefreshGeneration('eh', '');
      store.recordPage(
        sourceKey: 'eh',
        folderId: '',
        generation: gen,
        pageNo: 1,
        comics: [
          _comic('9'),
          _comic('1', title: 'Title 1 new'),
        ],
        maxPage: 2,
      );
      loaded = store.loadScopeComics('eh', '');
      expect(loaded.map((c) => c.id), ['9', '1', '2', '3', '4']);
      expect(loaded[1].title, 'Title 1 new');

      // Complete refresh prunes unseen members.
      gen = store.beginRefreshGeneration('eh', '');
      store.recordPage(
        sourceKey: 'eh',
        folderId: '',
        generation: gen,
        pageNo: 1,
        comics: [_comic('9')],
        maxPage: 1,
        isComplete: true,
      );
      expect(store.loadScopeComics('eh', '').map((c) => c.id), ['9']);

      // Successful empty first page clears the scope.
      gen = store.beginRefreshGeneration('eh', '');
      store.recordPage(
        sourceKey: 'eh',
        folderId: '',
        generation: gen,
        pageNo: 1,
        comics: const [],
        isComplete: true,
      );
      expect(store.loadScopeComics('eh', ''), isEmpty);
    });

    test('removeComic deletes immediately, folder scoping', () {
      final gen = store.beginRefreshGeneration('eh', 'f1');
      store.recordPage(
        sourceKey: 'eh',
        folderId: 'f1',
        generation: gen,
        pageNo: 1,
        comics: [_comic('1'), _comic('2')],
        isComplete: true,
      );
      final gen2 = store.beginRefreshGeneration('eh', 'f2');
      store.recordPage(
        sourceKey: 'eh',
        folderId: 'f2',
        generation: gen2,
        pageNo: 1,
        comics: [_comic('1')],
        isComplete: true,
      );
      store.removeComic(sourceKey: 'eh', folderId: 'f1', comicId: '1');
      expect(store.loadScopeComics('eh', 'f1').map((c) => c.id), ['2']);
      expect(store.loadScopeComics('eh', 'f2').map((c) => c.id), ['1']);
      store.removeComic(sourceKey: 'eh', comicId: '1');
      expect(store.loadScopeComics('eh', 'f2'), isEmpty);
    });
  });

  test('scope switch roundtrip and legacy default true', () {
    const scope = TopicScopeConfig(networkFavoriteSnapshotEnabled: false);
    final restored = TopicScopeConfig.fromJson(
      jsonDecode(jsonEncode(scope.toJson())),
    );
    expect(restored.networkFavoriteSnapshotEnabled, isFalse);
    expect(
      TopicScopeConfig.fromJson({}).networkFavoriteSnapshotEnabled,
      isTrue,
    );
    expect(
      const TopicScopeConfig()
          .copyWith(networkFavoriteSnapshotEnabled: false)
          .networkFavoriteSnapshotEnabled,
      isFalse,
    );
  });

  test('snapshot tags feed topics, subtitle never becomes author', () {
    final entries = [
      for (final id in ['1', '2'])
        TopicSourceEntry(
          sourceKey: 'eh',
          comicId: id,
          inFavorite: true,
          favoriteGroups: const ['network:eh:'],
          favoriteTags: const ['female:校园', '搞笑'],
          title: 'Title $id',
          cover: 'https://example.invalid/$id.jpg',
        ),
    ];
    const scope = TopicScopeConfig(minItemsPerTopic: 2);
    final works = buildTopicWorks(entries, scope: scope);
    expect(works.length, 2);
    expect(works.every((w) => w.author == null), isTrue);
    final albums = buildAutoTopics(works, scope: scope);
    final titles = albums.map((a) => a.title).toSet();
    expect(titles, containsAll(['校园', '搞笑']));
    expect(albums.where((a) => a.kind == TopicKind.author), isEmpty);
  });

  Future<void> drainImageTimers(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(seconds: 1));
    }
  }

  Widget app(Widget child) => MaterialApp(
    home: Scaffold(
      body: PaneScope(pane: QuickNavPane.single, child: child),
    ),
  );

  testWidgets('ComicList revalidate: snapshot first, atomic replace', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final completer = Completer<Res<List<Comic>>>();
    final requested = <int>[];
    await tester.pumpWidget(
      app(
        ComicList(
          initialData: {
            1: [
              _comic('s1', title: 'Cached One', sourceKey: 'local'),
              for (var i = 2; i <= 20; i++) _comic('s$i', sourceKey: 'local'),
            ],
          },
          revalidateInitialData: true,
          loadPage: (page) {
            requested.add(page);
            return completer.future;
          },
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Cached One'), findsOneWidget);
    expect(requested, [1]);
    completer.complete(
      Res([
        _comic('n1', title: 'Fresh One', sourceKey: 'local'),
        for (var i = 2; i <= 20; i++) _comic('n$i', sourceKey: 'local'),
      ], subData: 1),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('Fresh One'), findsOneWidget);
    expect(find.textContaining('Cached One'), findsNothing);
    // Flush ComicMetaCache observe debounce timer.
    await tester.runAsync(() => ComicMetaCache().flushNow());
    await drainImageTimers(tester);
  });

  testWidgets('ComicList revalidate failure retains snapshot', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? error;
    await tester.pumpWidget(
      app(
        ComicList(
          initialData: {
            1: [
              _comic('s1', title: 'Cached One', sourceKey: 'local'),
              for (var i = 2; i <= 20; i++) _comic('s$i', sourceKey: 'local'),
            ],
          },
          revalidateInitialData: true,
          onInitialRevalidateError: (e) => error = e,
          loadPage: (page) async => Res.fromErrorRes(
            const Res<List<Comic>>(null, errorMessage: 'boom'),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('Cached One'), findsOneWidget);
    expect(error, 'boom');
    expect(find.textContaining('boom'), findsNothing);
    await drainImageTimers(tester);
  });

  testWidgets('ComicList default does not revalidate initialData', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final requested = <int>[];
    await tester.pumpWidget(
      app(
        ComicList(
          initialData: {
            1: [
              _comic('s1', title: 'Cached One', sourceKey: 'local'),
              for (var i = 2; i <= 20; i++) _comic('s$i', sourceKey: 'local'),
            ],
          },
          loadPage: (page) async {
            requested.add(page);
            return Res([_comic('n1', sourceKey: 'local')], subData: 1);
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('Cached One'), findsOneWidget);
    // Existing continuous auto-next may fetch page 2, but page 1
    // is never revalidated by default.
    expect(requested, isNot(contains(1)));
    await drainImageTimers(tester);
  });

  test('translation new keys in three zones, no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final data = jsonDecode(raw) as Map<String, dynamic>;
    for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = data[zone] as Map<String, dynamic>;
      expect(map.containsKey('Network favorite snapshots'), isTrue);
      expect(
        map.containsKey('Showing cached snapshot; refresh failed'),
        isTrue,
      );
    }
    // Duplicate keys would collapse in jsonDecode; count raw hits:
    // key in 3 zones + en_US value = 4.
    expect('"Network favorite snapshots"'.allMatches(raw).length, 4);
  });
}
