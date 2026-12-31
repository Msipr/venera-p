import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/network_favorite_snapshot.dart';
import 'package:venera/foundation/topic/tag_extraction.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(
  String key, {
  String? title,
  String? cover,
  String? author,
  int? lastReadAtMs,
  int? addedAtMs,
  TopicReadProgress progress = TopicReadProgress.unread,
  int revisit = 0,
  int seconds = 0,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: title ?? 'Work $key',
  cover: cover ?? '',
  author: author,
  inFavorite: true,
  canonicalTags: const {'campus'},
  lastReadAtMs: lastReadAtMs,
  addedAtMs: addedAtMs,
  readProgress: progress,
  revisitCount: revisit,
  totalReadSeconds: seconds,
);

TopicAlbum _album(
  String id,
  List<TopicWorkItem> works, {
  TopicKind kind = TopicKind.custom,
  String? title,
  int secs = 3600,
}) => TopicAlbum(
  id: id,
  title: title ?? id,
  kind: kind,
  works: works,
  favoriteCount: works.length,
  totalReadSeconds: secs,
);

TopicSnapshot _snapshot({
  List<TopicAlbum> custom = const [],
  List<TopicAlbum> auto = const [],
  List<TopicAlbum> smart = const [],
}) {
  final albums = [...custom, ...auto, ...smart];
  return (
    works: [for (final a in albums) ...a.works],
    autoAlbums: auto,
    smartAlbums: smart,
    customAlbums: custom,
    knownKeys: {
      for (final a in albums)
        for (final w in a.works) w.workKey,
    },
    aliasLookup: const {},
    candidates: const [],
  );
}

Future<void> _pumpHub(
  WidgetTester tester, {
  required TopicRepository repo,
  required TopicSnapshot snapshot,
  double width = 360,
  double height = 1200,
  double scaler = 1.0,
  void Function()? onLoad,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scaler)),
        child: child!,
      ),
      home: TopicHubPage(
        repository: repo,
        snapshotLoader: (_) {
          onLoad?.call();
          return snapshot;
        },
      ),
    ),
  );
  await tester.pump();
}

/// Flush cover-image load timers so no fake timer outlives a test.
Future<void> _flush(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 6));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('更新日期 namespaces filtered structured/flat, opt-in retained', () {
    final structured = ComicMetaRecord(
      sourceKey: 'src',
      comicId: '1',
      tags: const {
        '更新日期': ['2026-01-01'],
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
      plainTags: const [
        '更新日期:2026-01-01',
        'update_date:2026-01-02',
        'last-update-date:2026-01-03',
        'female:campus',
      ],
    );
    expect(extractMetaTagsForDimension(flat, dimension: 'all'), {'campus'});
    for (final key in [
      '更新日期',
      'updateDate',
      'update_date',
      'lastUpdateDate',
      'last_update_date',
    ]) {
      expect(isNonContentTagNamespace(key), isTrue, reason: key);
    }
    // Explicit user opt-in still works.
    expect(
      extractMetaTagsForDimension(
        structured,
        dimension: 'all',
        dimensions: const {'更新日期': 'genre'},
      ),
      containsAll(['2026-01-01', 'campus']),
    );
    expect(
      extractMetaTagsForDimension(
        structured,
        dimension: 'genre',
        dimensions: const {'更新日期': 'genre'},
      ),
      {'2026-01-01'},
    );
  });

  test('firstSeenAtMs write/read roundtrip, preserved, zero is null', () {
    final dir = Directory.systemTemp.createTempSync('polish2_nf');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final path = '${dir.path}/snap.db';
    Comic comic(String id) => Comic.fromJson({
      'title': 'Title $id',
      'cover': 'c$id.jpg',
      'id': id,
      'subTitle': null,
      'tags': const <String>[],
      'description': '',
      'maxPage': 10,
      'language': 'ja',
      'favoriteId': 'fav-$id',
      'stars': 4.0,
    }, 'eh');
    final before = DateTime.now().millisecondsSinceEpoch;
    var store = NetworkFavoriteSnapshotStore.forTesting(dbPath: path);
    final gen = store.beginRefreshGeneration('eh', '');
    store.recordPage(
      sourceKey: 'eh',
      folderId: '',
      generation: gen,
      pageNo: 1,
      comics: [comic('1')],
      isComplete: true,
    );
    final first = store.getAllItems().single.firstSeenAtMs;
    expect(first, isNotNull);
    expect(first!, greaterThanOrEqualTo(before));
    expect(first, lessThanOrEqualTo(DateTime.now().millisecondsSinceEpoch));
    // A later refresh must not move first_seen_at.
    final gen2 = store.beginRefreshGeneration('eh', '');
    store.recordPage(
      sourceKey: 'eh',
      folderId: '',
      generation: gen2,
      pageNo: 1,
      comics: [comic('1')],
      isComplete: true,
    );
    expect(store.getAllItems().single.firstSeenAtMs, first);
    store.dispose();
    // _itemFromRow reads the stored column verbatim; 0 maps to null.
    final db = sqlite3.open(path);
    db.execute('UPDATE nf_item SET first_seen_at = 123456789;');
    db.dispose();
    store = NetworkFavoriteSnapshotStore.forTesting(dbPath: path);
    expect(store.getAllItems().single.firstSeenAtMs, 123456789);
    store.dispose();
    final db2 = sqlite3.open(path);
    db2.execute('UPDATE nf_item SET first_seen_at = 0;');
    db2.dispose();
    store = NetworkFavoriteSnapshotStore.forTesting(dbPath: path);
    expect(store.getAllItems().single.firstSeenAtMs, isNull);
    store.dispose();
  });

  test('addedAtMs member-max aggregation, never meta/history time', () {
    const scope = TopicScopeConfig();
    final works = buildTopicWorks(
      [
        const TopicSourceEntry(
          sourceKey: 'a',
          comicId: '1',
          inFavorite: true,
          title: 'Merged',
          addedAtMs: 100,
        ),
        const TopicSourceEntry(
          sourceKey: 'b',
          comicId: '1',
          inFavorite: true,
          title: 'Merged',
          addedAtMs: 300,
        ),
        TopicSourceEntry(
          sourceKey: 'c',
          comicId: '1',
          inFavorite: true,
          inHistory: true,
          title: 'Merged',
          lastReadAtMs: 888888,
          meta: const ComicMetaRecord(
            sourceKey: 'c',
            comicId: '1',
            title: 'Merged',
            updatedAt: 999999,
          ),
        ),
      ],
      scope: scope,
      aliasLookup: const {'a@1': 'work1', 'b@1': 'work1', 'c@1': 'work1'},
    );
    expect(works.single.addedAtMs, 300);

    final noAdded = buildTopicWorks([
      TopicSourceEntry(
        sourceKey: 'a',
        comicId: '2',
        inHistory: true,
        title: 'History Only',
        lastReadAtMs: 888888,
        meta: const ComicMetaRecord(
          sourceKey: 'a',
          comicId: '2',
          title: 'History Only',
          updatedAt: 999999,
        ),
      ),
      const TopicSourceEntry(
        sourceKey: 'a',
        comicId: '3',
        inFavorite: true,
        title: 'Zero Added',
        addedAtMs: 0,
      ),
    ], scope: scope);
    expect(noAdded.map((w) => w.addedAtMs), [null, null]);

    // patchTopicWorkFromMeta passes addedAtMs through and never
    // adopts meta.updatedAt.
    final patched = patchTopicWorkFromMeta(
      _work('a@9', title: 'https://example.invalid/g/9/', addedAtMs: 123),
      const {
        'a@9': ComicMetaRecord(
          sourceKey: 'a',
          comicId: '9',
          title: 'Real Title',
          cover: 'real.jpg',
          updatedAt: 999999,
        ),
      },
    );
    expect(patched.title, 'Real Title');
    expect(patched.addedAtMs, 123);
    final patchedNull = patchTopicWorkFromMeta(
      _work('a@9', title: 'https://example.invalid/g/9/'),
      const {
        'a@9': ComicMetaRecord(
          sourceKey: 'a',
          comicId: '9',
          title: 'Real Title',
          updatedAt: 999999,
        ),
      },
    );
    expect(patchedNull.addedAtMs, isNull);
  });

  test('addedAtMs three repository sources, launcher priority wiring', () {
    final repo = File(
      'lib/foundation/topic/topic_repository.dart',
    ).readAsStringSync();
    expect(repo, contains('DateTime.tryParse(item.time)'));
    expect(repo, contains('offerAddedAt(item.firstSeenAtMs)'));
    expect(repo, contains('offerAddedAt(c.createdAt.millisecondsSinceEpoch)'));
    expect(repo, contains('addedAtMs: w.addedAtMs'));
    expect(repo.contains(RegExp(r'offerAddedAt\([^)]*updatedAt')), isFalse);
    expect(repo.contains(RegExp(r'offerAddedAt\([^)]*h\.time')), isFalse);
    final launcher = File(
      'lib/pages/launcher_home_page.dart',
    ).readAsStringSync();
    expect(launcher, contains('scope.previewPriority.name'));
    expect(launcher, contains('priority: scope.previewPriority'));
  });

  test('scope polish fields roundtrip, safe fallback, resolve 3-tier', () {
    const scope = TopicScopeConfig(
      hubCardStyle: TopicHubCardStyle.detailedList,
      hubCardSize: TopicHubCardSize.standard,
      showWorkTitlesOnTopicCards: true,
      previewPriority: TopicPreviewPriority.recentAdded,
      hubLayoutByGroup: {
        'nav:author': TopicHubLayoutOverride(
          style: TopicHubCardStyle.grid,
          size: TopicHubCardSize.compact,
        ),
        'parent:all:女性': TopicHubLayoutOverride(
          style: TopicHubCardStyle.bannerStrip,
          size: TopicHubCardSize.large,
        ),
      },
    );
    final restored = TopicScopeConfig.fromJson(
      jsonDecode(jsonEncode(scope.toJson())),
    );
    expect(restored.showWorkTitlesOnTopicCards, isTrue);
    expect(restored.previewPriority, TopicPreviewPriority.recentAdded);
    expect(restored.hubLayoutByGroup, scope.hubLayoutByGroup);
    expect(
      restored.hubLayoutByGroup['nav:author']!.hashCode,
      scope.hubLayoutByGroup['nav:author']!.hashCode,
    );

    final legacy = TopicScopeConfig.fromJson(const {});
    expect(legacy.showWorkTitlesOnTopicCards, isFalse);
    expect(legacy.previewPriority, TopicPreviewPriority.readingWeight);
    expect(legacy.hubLayoutByGroup, isEmpty);

    final junk = TopicScopeConfig.fromJson(const {
      'showWorkTitlesOnTopicCards': 'yes',
      'previewPriority': 'futurePriority',
      'hubLayoutByGroup': {
        'nav:tag': {'style': 'grid', 'size': 'large'},
        'nav:author': {'style': 'mystery', 'size': 'large'},
        'nav:smart': 'nope',
        '': {'style': 'grid', 'size': 'large'},
      },
    });
    expect(junk.showWorkTitlesOnTopicCards, isFalse);
    expect(junk.previewPriority, TopicPreviewPriority.readingWeight);
    expect(junk.hubLayoutByGroup.keys, ['nav:tag']);
    expect(
      TopicScopeConfig.fromJson(const {
        'hubLayoutByGroup': 42,
      }).hubLayoutByGroup,
      isEmpty,
    );

    final parent = resolveTopicHubLayout(
      scope,
      navGroupKey: 'nav:tag',
      parentGroupKey: 'parent:all:女性',
    );
    expect(parent.style, TopicHubCardStyle.bannerStrip);
    expect(parent.size, TopicHubCardSize.large);
    expect(parent.isOverridden, isTrue);
    expect(parent.activeGroupKey, 'parent:all:女性');
    final nav = resolveTopicHubLayout(
      scope,
      navGroupKey: 'nav:author',
      parentGroupKey: 'parent:all:missing',
    );
    expect(nav.style, TopicHubCardStyle.grid);
    expect(nav.size, TopicHubCardSize.compact);
    expect(nav.activeGroupKey, 'nav:author');
    final global = resolveTopicHubLayout(scope, navGroupKey: 'nav:custom');
    expect(global.style, TopicHubCardStyle.detailedList);
    expect(global.size, TopicHubCardSize.standard);
    expect(global.isOverridden, isFalse);
    expect(global.activeGroupKey, isNull);
  });

  test('seven preview priorities exact orders, pinned, dedupe, greedy', () {
    final w1 = _work(
      's@1',
      cover: 'c1',
      lastReadAtMs: 100,
      addedAtMs: 600,
      progress: TopicReadProgress.reading,
      revisit: 1,
      seconds: 500,
    );
    final w2 = _work(
      's@2',
      cover: 'c2',
      lastReadAtMs: 500,
      addedAtMs: 100,
      revisit: 5,
      seconds: 100,
    );
    final w3 = _work(
      's@3',
      cover: 'c3',
      addedAtMs: 500,
      progress: TopicReadProgress.finished,
      revisit: 3,
      seconds: 900,
    );
    final w4 = _work('zzz@4', cover: 'c4', lastReadAtMs: 300, seconds: 300);
    final w5 = _work(
      's@5',
      cover: 'c5',
      lastReadAtMs: 200,
      addedAtMs: 300,
      progress: TopicReadProgress.reading,
      revisit: 5,
      seconds: 700,
    );
    final w6 = _work(
      's@6',
      cover: 'c6',
      addedAtMs: 200,
      progress: TopicReadProgress.finished,
      revisit: 2,
    );
    final album = _album('custom:prio', [w3, w1, w6, w2, w5, w4]);
    List<String> covers(
      TopicPreviewPriority p, {
      int max = 6,
      int? seed,
      Map<String, String> pinned = const {},
      Set<String> preferred = const {},
    }) => topicAlbumPreviewCovers(
      [album],
      max: max,
      seed: seed,
      pinnedCoverByAlbumId: pinned,
      preferredSourceKeys: preferred,
      priority: p,
    )['custom:prio']!.map((e) => e.cover).toList();

    expect(covers(TopicPreviewPriority.dynamicRotate), [
      'c3',
      'c1',
      'c6',
      'c2',
      'c5',
      'c4',
    ]);
    expect(covers(TopicPreviewPriority.recentRead), [
      'c2',
      'c4',
      'c5',
      'c1',
      'c3',
      'c6',
    ]);
    expect(covers(TopicPreviewPriority.recentAdded), [
      'c1',
      'c3',
      'c5',
      'c6',
      'c2',
      'c4',
    ]);
    expect(covers(TopicPreviewPriority.unreadFirst), [
      'c2',
      'c4',
      'c1',
      'c3',
      'c5',
      'c6',
    ]);
    // Preferred-source tie-break beats workKey order.
    expect(
      covers(TopicPreviewPriority.unreadFirst, preferred: {'zzz'}).take(2),
      ['c4', 'c2'],
    );
    expect(covers(TopicPreviewPriority.inProgressFirst), [
      'c1',
      'c5',
      'c2',
      'c3',
      'c6',
      'c4',
    ]);
    expect(covers(TopicPreviewPriority.mostRevisited), [
      'c2',
      'c5',
      'c3',
      'c6',
      'c1',
      'c4',
    ]);
    expect(covers(TopicPreviewPriority.mostReadTime), [
      'c3',
      'c5',
      'c1',
      'c4',
      'c2',
      'c6',
    ]);
    // No seed rotation for non-dynamic priorities.
    expect(
      covers(TopicPreviewPriority.recentAdded, seed: 999),
      covers(TopicPreviewPriority.recentAdded, seed: 1),
    );
    // Pinned cover is absolute first even when priority ranks it last.
    expect(
      covers(
        TopicPreviewPriority.recentAdded,
        pinned: const {'custom:prio': 's@2'},
      ),
      ['c2', 'c1', 'c3', 'c5', 'c6', 'c4'],
    );
    // Duplicate covers dedupe to the highest-priority work.
    final dup = _album('custom:dup', [
      _work('s@b', cover: 'dup', addedAtMs: 800),
      _work('s@c', cover: 'other', addedAtMs: 700),
      _work('s@a', cover: 'dup', addedAtMs: 900),
    ]);
    final dupMap = topicAlbumPreviewCovers(
      [dup],
      max: 4,
      priority: TopicPreviewPriority.recentAdded,
    )['custom:dup']!;
    expect(dupMap.map((e) => e.cover), ['dup', 'other']);
    expect(dupMap.first.memberKey, 's@a');

    // Cross-card greedy dedupe; pinned beats cross-card avoidance.
    final a = _album('custom:a', [
      _work('s@x', cover: 'shared', addedAtMs: 900),
      _work('s@y', cover: 'a-only', addedAtMs: 800),
    ]);
    final b = _album('custom:b', [
      _work('s@x2', cover: 'shared', addedAtMs: 950),
      _work('s@z', cover: 'b-only', addedAtMs: 100),
      _work('s@q', cover: 'b2', addedAtMs: 50),
    ]);
    final greedy = topicAlbumPreviewCovers(
      [a, b],
      max: 2,
      priority: TopicPreviewPriority.recentAdded,
    );
    expect(greedy['custom:a']!.map((e) => e.cover), ['shared', 'a-only']);
    expect(greedy['custom:b']!.map((e) => e.cover), ['b-only', 'b2']);
    final pinnedGreedy = topicAlbumPreviewCovers(
      [a, b],
      max: 2,
      pinnedCoverByAlbumId: const {'custom:b': 's@x2'},
      priority: TopicPreviewPriority.recentAdded,
    );
    expect(pinnedGreedy['custom:b']!.map((e) => e.cover), ['shared', 'b-only']);
  });

  testWidgets('author grid/compact vs tag banner/large, reset, no reload', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    var saves = 0;
    var loads = 0;
    final repo = TopicRepository(settings: {}, onSave: () => saves++);
    repo.saveScope(
      const TopicScopeConfig(
        hubLayoutByGroup: {
          'nav:author': TopicHubLayoutOverride(
            style: TopicHubCardStyle.grid,
            size: TopicHubCardSize.compact,
          ),
          'nav:tag': TopicHubLayoutOverride(
            style: TopicHubCardStyle.bannerStrip,
            size: TopicHubCardSize.large,
          ),
        },
      ),
    );
    saves = 0;
    final author = _album(
      'auto:author:Alice',
      [_work('local@1', cover: 'a.jpg'), _work('local@2', cover: 'b.jpg')],
      kind: TopicKind.author,
      title: 'Alice',
    );
    final tag = _album(
      'auto:tag:campus',
      [
        _work('local@3', cover: 'c.jpg'),
        _work('local@4', cover: 'd.jpg'),
        _work('local@5', cover: 'e.jpg'),
      ],
      kind: TopicKind.tag,
      title: 'campus',
    );
    await _pumpHub(
      tester,
      repo: repo,
      snapshot: _snapshot(auto: [author, tag]),
      width: 1100,
      onLoad: () => loads++,
    );
    expect(loads, 1);

    await tester.tap(find.byKey(const ValueKey('topic_nav_author')));
    await tester.pumpAndSettle();
    final authorCard = find.byKey(
      const ValueKey('topic_album_auto:author:Alice'),
    );
    expect(authorCard, findsOneWidget);
    expect(
      find.byKey(const ValueKey('topic_album_cover_auto:author:Alice_local@1')),
      findsNothing,
    );
    expect(tester.getSize(authorCard).width, lessThan(200));

    await tester.tap(find.byKey(const ValueKey('topic_nav_tag')));
    await tester.pumpAndSettle();
    final tile = find.byKey(
      const ValueKey('topic_album_cover_auto:tag:campus_local@3'),
    );
    expect(tile, findsOneWidget);
    // Large banner tile: inner 1056 / 2.6 clamped to 176.
    expect(tester.getSize(tile).width, closeTo(176, 0.01));
    expect(loads, 1);

    await tester.tap(find.byKey(const ValueKey('topic_nav_author')));
    await tester.pumpAndSettle();
    expect(tester.getSize(authorCard).width, lessThan(200));
    expect(loads, 1);

    // Reset removes only the current (author) group override.
    await tester.tap(find.byKey(const ValueKey('topic_layout_menu')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_layout_reset_group')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('topic_layout_reset_group')));
    await tester.pump();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(loads, 1);
    final scope = repo.loadScope();
    expect(scope.hubLayoutByGroup.containsKey('nav:author'), isFalse);
    expect(scope.hubLayoutByGroup.containsKey('nav:tag'), isTrue);
    // Author falls back to global detailed (wide two-column card).
    expect(tester.getSize(authorCard).width, greaterThan(200));
    expect(tester.takeException(), isNull);
    await _flush(tester);
  });

  testWidgets('layout dialog group/global scope, switch, priority, saves', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    var saves = 0;
    var loads = 0;
    final repo = TopicRepository(settings: {}, onSave: () => saves++);
    final album = _album('custom:dialog', [
      _work('local@1', cover: 'a.jpg'),
      _work('local@2', cover: 'b.jpg'),
    ]);
    await _pumpHub(
      tester,
      repo: repo,
      snapshot: _snapshot(custom: [album]),
      width: 1100,
      onLoad: () => loads++,
    );

    Future<void> openDialog() async {
      await tester.tap(find.byKey(const ValueKey('topic_layout_menu')));
      await tester.pumpAndSettle();
    }

    Future<void> closeDialog() async {
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
    }

    // Current-group style/size do not touch the global layout.
    await openDialog();
    expect(
      find.byKey(const ValueKey('topic_layout_reset_group')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('topic_layout_scope_group')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_style_banner')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_size_large')));
    await tester.pump();
    expect(saves, 0);
    await closeDialog();
    expect(saves, 1);
    var scope = repo.loadScope();
    expect(scope.hubCardStyle, TopicHubCardStyle.detailedList);
    expect(scope.hubCardSize, TopicHubCardSize.standard);
    expect(
      scope.hubLayoutByGroup['nav:discover'],
      const TopicHubLayoutOverride(
        style: TopicHubCardStyle.bannerStrip,
        size: TopicHubCardSize.large,
      ),
    );
    expect(loads, 1);

    // Repeating the current selection writes nothing.
    await openDialog();
    await tester.tap(find.byKey(const ValueKey('topic_layout_scope_group')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_style_banner')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_size_large')));
    await tester.pump();
    await closeDialog();
    expect(saves, 1);

    // Global style + title switch + priority save once on close.
    await openDialog();
    await tester.tap(find.byKey(const ValueKey('topic_style_compact')));
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('topic_layout_show_work_titles')),
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('topic_preview_priority_recentAdded')),
    );
    await tester.pump();
    expect(saves, 1);
    await closeDialog();
    expect(saves, 2);
    scope = repo.loadScope();
    expect(scope.hubCardStyle, TopicHubCardStyle.compactList);
    expect(scope.showWorkTitlesOnTopicCards, isTrue);
    expect(scope.previewPriority, TopicPreviewPriority.recentAdded);
    expect(scope.hubLayoutByGroup.containsKey('nav:discover'), isTrue);
    expect(loads, 1);

    // Opening/closing and scope-chip-only visits write nothing.
    await openDialog();
    await closeDialog();
    await openDialog();
    await tester.tap(find.byKey(const ValueKey('topic_layout_scope_group')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_layout_scope_global')));
    await tester.pump();
    await closeDialog();
    expect(saves, 2);
    expect(loads, 1);
    expect(tester.takeException(), isNull);
    await _flush(tester);
  });

  testWidgets('banner/detailed work titles hidden by default, placeholders', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final album = _album('custom:titles', [
      _work(
        'local@1',
        title: '[Alice] Real Title',
        author: 'Alice',
        cover: 'a.jpg',
      ),
      _work(
        'local@111',
        title: 'https://exhentai.org/g/111/abcdef/',
        cover: 'b.jpg',
      ),
      _work('local@77034', title: '77034', cover: 'c.jpg'),
    ], title: 'TopicX');

    Future<double> pumpStyle(TopicHubCardStyle style, bool show) async {
      final repo = TopicRepository(settings: {}, onSave: () {});
      repo.saveScope(
        TopicScopeConfig(hubCardStyle: style, showWorkTitlesOnTopicCards: show),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpHub(
        tester,
        repo: repo,
        snapshot: _snapshot(custom: [album]),
        width: 360,
      );
      return tester
          .getSize(find.byKey(const ValueKey('topic_album_custom:titles')))
          .height;
    }

    final bannerHidden = await pumpStyle(TopicHubCardStyle.bannerStrip, false);
    expect(find.text('Real Title'), findsNothing);
    expect(find.textContaining('exhentai'), findsNothing);
    expect(find.text('77034'), findsNothing);

    final bannerShown = await pumpStyle(TopicHubCardStyle.bannerStrip, true);
    expect(find.text('Real Title'), findsOneWidget);
    expect(find.textContaining('exhentai'), findsNothing);
    expect(find.text('77034'), findsNothing);
    expect(bannerShown - bannerHidden, closeTo(24, 0.01));

    await pumpStyle(TopicHubCardStyle.detailedList, false);
    expect(find.text('Real Title'), findsNothing);
    expect(find.textContaining('exhentai'), findsNothing);
    expect(find.text('77034'), findsNothing);

    await pumpStyle(TopicHubCardStyle.detailedList, true);
    expect(find.text('Real Title'), findsOneWidget);
    expect(find.textContaining('exhentai'), findsNothing);
    expect(find.text('77034'), findsNothing);
    expect(tester.takeException(), isNull);
    await _flush(tester);
  });

  testWidgets('detailed/compact two columns at 1100, single below 720', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final albums = [
      for (var i = 0; i < 4; i++)
        _album('custom:col$i', [
          _work('local@$i', cover: 'c$i.jpg'),
        ], secs: 4000 - i * 100),
    ];
    Future<void> pump(TopicHubCardStyle style, double width) async {
      final repo = TopicRepository(settings: {}, onSave: () {});
      repo.saveScope(TopicScopeConfig(hubCardStyle: style));
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpHub(
        tester,
        repo: repo,
        snapshot: _snapshot(custom: albums),
        width: width,
      );
      // Custom nav has deterministic album order (discovery samples).
      await tester.tap(find.byKey(const ValueKey('topic_nav_custom')));
      await tester.pumpAndSettle();
    }

    Offset pos(int i) =>
        tester.getTopLeft(find.byKey(ValueKey('topic_album_custom:col$i')));

    await pump(TopicHubCardStyle.detailedList, 1100);
    expect(pos(1).dy, closeTo(pos(0).dy, 0.01));
    expect(pos(1).dx, greaterThan(pos(0).dx));
    expect(pos(2).dy, greaterThan(pos(0).dy));

    await pump(TopicHubCardStyle.compactList, 1100);
    expect(pos(1).dy, closeTo(pos(0).dy, 0.01));
    expect(pos(1).dx, greaterThan(pos(0).dx));

    await pump(TopicHubCardStyle.detailedList, 360);
    expect(pos(1).dy, greaterThan(pos(0).dy));
    expect(pos(1).dx, closeTo(pos(0).dx, 0.01));

    await pump(TopicHubCardStyle.bannerStrip, 1100);
    expect(pos(1).dy, greaterThan(pos(0).dy));
    expect(tester.takeException(), isNull);
    await _flush(tester);
  });

  testWidgets('matrix 4 styles x 3 sizes x widths x scalers, no overflow', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final album = _album('custom:matrix', [
      _work(
        'local@1',
        title: 'A Very Long Work Title For Matrix Overflow Checks',
        cover: 'a.jpg',
      ),
      _work('local@2', title: 'Second Work', cover: 'b.jpg'),
      _work('local@3', title: 'Third Work', cover: 'c.jpg'),
    ], title: 'Matrix Topic With A Long Title');
    for (final width in [200.0, 360.0, 1100.0]) {
      for (final scaler in [1.0, 1.3]) {
        for (final style in TopicHubCardStyle.values) {
          for (final size in TopicHubCardSize.values) {
            final repo = TopicRepository(settings: {}, onSave: () {});
            repo.saveScope(
              TopicScopeConfig(
                hubCardStyle: style,
                hubCardSize: size,
                showWorkTitlesOnTopicCards: true,
              ),
            );
            await tester.pumpWidget(const SizedBox.shrink());
            await _pumpHub(
              tester,
              repo: repo,
              snapshot: _snapshot(custom: [album]),
              width: width,
              height: 900,
              scaler: scaler,
            );
            expect(
              find.byKey(const ValueKey('topic_album_custom:matrix')),
              findsOneWidget,
              reason: '$width $scaler $style $size',
            );
            expect(
              tester.takeException(),
              isNull,
              reason: '$width $scaler $style $size',
            );
          }
        }
      }
    }
    await _flush(tester);
  });

  test('translation polish2 keys in three zones, no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Current group',
      'Reset to default',
      'Show work titles',
      'Cover preview priority',
      'Dynamic rotation',
      'Recently read',
      'Recently added',
      'Unread first',
      'In progress first',
      'Most revisited',
      'Most read time',
    ];
    for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[zone] as Map<String, dynamic>;
      for (final key in keys) {
        expect(map.containsKey(key), isTrue, reason: '$zone $key');
      }
    }
    for (final key in keys) {
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
    }
  });
}
