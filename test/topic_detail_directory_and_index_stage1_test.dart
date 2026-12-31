import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';

const int _dayMs = 86400000;

TopicWorkItem _work(
  String workKey, {
  String? title,
  String? cover = 'cover.jpg',
  String author = 'Alice',
  TopicReadProgress progress = TopicReadProgress.reading,
  int totalReadSeconds = 1200,
  int? lastReadAtMs,
  int? historyEp = 3,
  int? historyPage = 5,
  int? chapterCount = 12,
  double? userRating,
  bool inFavorite = false,
}) => TopicWorkItem(
  workKey: workKey,
  memberKeys: [workKey],
  title: title,
  cover: cover,
  author: author,
  inFavorite: inFavorite,
  inHistory: progress != TopicReadProgress.unread || totalReadSeconds > 0,
  hasProgress: progress == TopicReadProgress.reading,
  totalReadSeconds: totalReadSeconds,
  lastReadAtMs: lastReadAtMs,
  readProgress: progress,
  historyEp: historyEp,
  historyPage: historyPage,
  chapterCount: chapterCount,
  userRating: userRating,
  ratedCount: userRating == null ? 0 : 1,
);

TopicAlbum _album(String id, List<TopicWorkItem> works, {TopicKind kind = TopicKind.custom}) =>
    TopicAlbum(
      id: id,
      title: 'Test Album',
      kind: kind,
      works: works,
      favoriteCount: works.where((w) => w.inFavorite).length,
      inProgressCount: works.where(isTopicWorkInProgress).length,
      totalReadSeconds: works.fold(0, (a, w) => a + w.totalReadSeconds),
    );

TopicSnapshot _snapshot(List<TopicAlbum> albums) => (
  works: [for (final a in albums) ...a.works],
  autoAlbums: [
    for (final a in albums)
      if (a.kind == TopicKind.author || a.kind == TopicKind.tag) a,
  ],
  smartAlbums: [
    for (final a in albums)
      if (a.kind == TopicKind.smart) a,
  ],
  customAlbums: [
    for (final a in albums)
      if (a.kind == TopicKind.custom) a,
  ],
  knownKeys: const <String>{},
  aliasLookup: const <String, String>{},
  candidates: const <TopicCandidateComic>[],
);

TopicRepository _makeRepo([TopicScopeConfig scope = const TopicScopeConfig()]) {
  final settings = <String, dynamic>{
    topicScopeConfigPrefsKey: scope.toJson(),
  };
  return TopicRepository(settings: settings, onSave: () {});
}

Future<void> _pumpDetail(
  WidgetTester tester, {
  required TopicRepository repo,
  required TopicAlbum album,
  double width = 768,
  double height = 1000,
  double scaler = 1.0,
  void Function(String key)? onOpenComic,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scaler)),
        child: child!,
      ),
      home: TopicHubPage(
        key: UniqueKey(),
        repository: repo,
        initialSnapshot: _snapshot([album]),
        initialAlbumId: album.id,
        onOpenComic: (key) => onOpenComic?.call(key),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openLayoutDialog(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('topic_album_layout_menu')));
  await tester.pumpAndSettle();
}

Future<void> _scrollDialogAndTap(WidgetTester tester, Key key) async {
  final scrollable = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(Scrollable),
  ).first;
  final target = find.byKey(key);
  await tester.scrollUntilVisible(target, 220, scrollable: scrollable);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _closeLayoutDialog(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('topic_work_layout_done')));
  await tester.pumpAndSettle();
}

void main() {
  final nowMs = DateTime.now().millisecondsSinceEpoch;

  group('engine: nameAz grouping & directory config', () {
    test('resolveTopicWorkAzBucketId & sort key handle ASCII, digits, non-ASCII, blank fallback', () {
      expect(resolveTopicWorkAzBucketId(_work('s@1', title: '  beta')), 'az:B');
      expect(resolveTopicWorkAzSortKey(_work('s@1', title: '  Beta')), 'beta');
      expect(resolveTopicWorkAzBucketId(_work('s@2', title: '99 Luftballons')), 'az:0-9');
      expect(resolveTopicWorkAzBucketId(_work('s@3', title: '海贼王')), 'az:#');
      expect(resolveTopicWorkAzBucketId(_work('z@4', title: '   ')), 'az:Z');
      expect(resolveTopicWorkAzSortKey(_work('z@4', title: null)), 'z@4');
      expect(resolveTopicWorkAzBucketId(_work('', title: '')), 'az:#');
    });

    test('groupTopicAlbumWorks(nameAz) emits A..Z -> 0-9 -> # disjoint exhaustive', () {
      final works = [
        _work('k@1', title: '中文标题'),
        _work('k@2', title: '007'),
        _work('k@3', title: 'zeta'),
        _work('k@4', title: 'Alpha'),
        _work('k@5', title: '  apple'),
        _work('k@6', title: 'Momo'),
        _work('b@7', title: ''),
      ];
      final groups = groupTopicAlbumWorks(
        works,
        TopicAlbumGroupBy.nameAz,
        nowMs: nowMs,
      );
      expect(
        groups.map((g) => g.id).toList(),
        ['az:A', 'az:B', 'az:M', 'az:Z', 'az:0-9', 'az:#'],
      );
      final flat = [for (final g in groups) ...g.works];
      expect(flat.length, works.length);
      expect(flat.map((w) => w.workKey).toSet().length, works.length);
      expect(groups.first.works.map((w) => w.workKey).toList(), ['k@4', 'k@5']);
      expect(topicAlbumGroupByLabel(TopicAlbumGroupBy.nameAz), isNotEmpty);
      expect(topicAlbumGroupLabel('az:A', const {}), 'A');
      expect(topicAlbumGroupLabel('az:0-9', const {}), '0-9');
      expect(topicAlbumGroupLabel('az:#', const {}), '#');
    });

    test('TopicScopeConfig & TopicAlbumViewOverride JSON round-trip and precedence', () {
      const defaults = TopicScopeConfig();
      expect(defaults.albumDirectoryColumns, 0);
      expect(defaults.albumDirectoryShowCovers, isTrue);
      expect(defaults.albumShowGroupIndexBar, isNull);

      final global = defaults.copyWith(
        albumDirectoryColumns: 9,
        albumDirectoryShowCovers: false,
        albumShowGroupIndexBar: false,
      );
      expect(global.albumDirectoryColumns, 4);
      final roundGlobal = TopicScopeConfig.fromJson(global.toJson());
      expect(roundGlobal.albumDirectoryColumns, 4);
      expect(roundGlobal.albumDirectoryShowCovers, isFalse);
      expect(roundGlobal.albumShowGroupIndexBar, isFalse);

      final clearedGlobal = roundGlobal.copyWith(albumShowGroupIndexBar: null);
      expect(clearedGlobal.albumShowGroupIndexBar, isNull);

      const emptyOverride = TopicAlbumViewOverride();
      expect(emptyOverride.isEmpty, isTrue);

      final override = const TopicAlbumViewOverride().copyWith(
        directoryColumns: 0,
        directoryShowCovers: true,
        showGroupIndexBar: true,
        updatedAtMs: 123,
      );
      expect(override.isEmpty, isFalse);
      expect(override.toJson()['directoryColumns'], 0);
      final roundOverride = TopicAlbumViewOverride.fromJson(override.toJson());
      expect(roundOverride, override);
      expect(roundOverride.hashCode, override.hashCode);

      final album = _album('custom:dir', [_work('local@1', title: 'Alpha')]);
      final resolvedGlobal = resolveAlbumWorkViewDefaults(roundGlobal, album);
      expect(resolvedGlobal.directoryColumns, 4);
      expect(resolvedGlobal.directoryShowCovers, isFalse);
      expect(resolvedGlobal.showGroupIndexBar, isFalse);
      expect(resolvedGlobal.isOverridden, isFalse);

      final resolvedOverride = resolveAlbumWorkViewDefaults(
        roundGlobal.copyWith(albumViewById: {album.id: override}),
        album,
      );
      expect(resolvedOverride.directoryColumns, 0);
      expect(resolvedOverride.directoryShowCovers, isTrue);
      expect(resolvedOverride.showGroupIndexBar, isTrue);
      expect(resolvedOverride.isOverridden, isTrue);
    });
  });

  group('detail directory toggle, multi-column & hide covers', () {
    testWidgets('1-key toggle persists style at 768dp and 1024dp, layout dialog sets 3 cols & hides covers', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      final opened = <String>[];
      final works = [
        for (var i = 0; i < 6; i++)
          _work(
            'local@$i',
            title: '${String.fromCharCode(65 + i)} Comic $i',
            totalReadSeconds: 3600,
            lastReadAtMs: nowMs - _dayMs,
            userRating: 4.5,
          ),
      ];
      final album = _album('custom:toggle', works);
      final repo = _makeRepo(
        const TopicScopeConfig(
          albumAutoAdaptByTopic: false,
          albumWorkCardStyle: TopicHubCardStyle.grid,
        ),
      );

      for (final w in const [768.0, 1024.0]) {
        await _pumpDetail(
          tester,
          repo: repo,
          album: album,
          width: w,
          onOpenComic: opened.add,
        );
        await tester.tap(find.byKey(const ValueKey('topic_album_directory_toggle')));
        await tester.pumpAndSettle();
        expect(
          repo.loadScope().albumViewById[album.id]?.style,
          TopicHubCardStyle.compactList,
          reason: 'width=$w should persist compactList',
        );
        expect(find.byType(TopicCoverThumb), findsWidgets);

        // Toggle back restores grid.
        await tester.tap(find.byKey(const ValueKey('topic_album_directory_toggle')));
        await tester.pumpAndSettle();
        expect(
          repo.loadScope().albumViewById[album.id]?.style,
          TopicHubCardStyle.grid,
        );
      }

      // Switch back into directory mode and configure 3 columns + hide covers.
      await tester.tap(find.byKey(const ValueKey('topic_album_directory_toggle')));
      await tester.pumpAndSettle();

      await _openLayoutDialog(tester);
      await _scrollDialogAndTap(tester, const ValueKey('topic_album_dir_cols_3'));
      await _scrollDialogAndTap(tester, const ValueKey('topic_album_dir_show_covers'));
      await _closeLayoutDialog(tester);

      final saved = repo.loadScope().albumViewById[album.id];
      expect(saved?.directoryColumns, 3);
      expect(saved?.directoryShowCovers, isFalse);
      expect(find.byType(TopicCoverThumb), findsNothing);

      final dy0 = tester.getTopLeft(find.byKey(const ValueKey('topic_work_local@0'))).dy;
      final dy1 = tester.getTopLeft(find.byKey(const ValueKey('topic_work_local@1'))).dy;
      final dy2 = tester.getTopLeft(find.byKey(const ValueKey('topic_work_local@2'))).dy;
      expect(dy1, closeTo(dy0, 1));
      expect(dy2, closeTo(dy0, 1));

      await tester.tap(find.byKey(const ValueKey('topic_work_local@0')));
      await tester.pumpAndSettle();
      expect(opened, ['local@0']);
      expect(tester.takeException(), isNull);
    });
  });

  group('detail dynamic group index bar', () {
    testWidgets('auto shows for nameAz & readingDepth in directory, expands collapsed group, respects off/on overrides', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      final works = [
        for (var i = 0; i < 65; i++)
          _work(
            'local@$i',
            title: '${String.fromCharCode(65 + (i % 6))} Item $i',
            progress: i < 5
                ? TopicReadProgress.reading
                : TopicReadProgress.unread,
            totalReadSeconds: i < 5 ? 1800 : 0,
            historyEp: i < 5 ? 4 : null,
            historyPage: i < 5 ? 5 : null,
            lastReadAtMs: i < 5 ? nowMs - _dayMs : null,
          ),
      ];
      final album = _album('custom:idx', works);
      final repo = _makeRepo(
        const TopicScopeConfig(
          albumAutoAdaptByTopic: false,
          albumWorkCardStyle: TopicHubCardStyle.compactList,
          albumWorkGroupBy: TopicAlbumGroupBy.nameAz,
        ),
      );

      await _pumpDetail(tester, repo: repo, album: album, width: 768);
      // Perspective default for this album may filter works; switch to All.
      await tester.tap(find.byKey(const ValueKey('topic_album_perspective_all')));
      await tester.pumpAndSettle();

      // Explicitly switch grouping to nameAz on >= 60 works album.
      await _openLayoutDialog(tester);
      await _scrollDialogAndTap(tester, const ValueKey('topic_work_group_nameAz'));
      await _closeLayoutDialog(tester);

      expect(find.byKey(const ValueKey('topic_album_group_index_bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic_album_index_chip_az:A')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic_album_index_chip_az:F')), findsOneWidget);

      // Switch to readingDepth: unread starts collapsed on >= 60 works.
      await _openLayoutDialog(tester);
      await _scrollDialogAndTap(tester, const ValueKey('topic_work_group_readingDepth'));
      await _closeLayoutDialog(tester);

      final unreadChip = find.byKey(const ValueKey('topic_album_index_chip_depth:unread'));
      expect(unreadChip, findsOneWidget);
      // Tap collapsed group chip -> auto-expands & scrolls.
      await tester.tap(unreadChip);
      await tester.pumpAndSettle();
      final unreadHeader = find.byKey(const ValueKey('topic_group_header_readingDepth_depth:unread'));
      expect(unreadHeader, findsOneWidget);
      // Verify collapsed unread header expanded (expand_less) and first unread work is visible.
      expect(
        find.descendant(of: unreadHeader, matching: find.byIcon(Icons.expand_less)),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('topic_work_local@12')), findsOneWidget);

      // Turn index bar explicitly off -> hidden even in directory mode.
      await _openLayoutDialog(tester);
      await _scrollDialogAndTap(tester, const ValueKey('topic_album_index_bar_off'));
      await _closeLayoutDialog(tester);
      expect(find.byKey(const ValueKey('topic_album_group_index_bar')), findsNothing);

      // Switch to ordinary grid style & set index bar Always on -> visible.
      await _openLayoutDialog(tester);
      await _scrollDialogAndTap(tester, const ValueKey('topic_work_style_grid'));
      await _scrollDialogAndTap(tester, const ValueKey('topic_album_index_bar_on'));
      await _closeLayoutDialog(tester);
      expect(find.byKey(const ValueKey('topic_album_group_index_bar')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('responsive & text-scale matrix', () {
    testWidgets('200/320/360/420/768/1024dp x 1.0/1.3x directory covers on/off + index bar zero overflow', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      final works = [
        _work('local@0', title: 'Alpha Super Long Manga Title Example', author: 'Author Name', totalReadSeconds: 7200, userRating: 4.8),
        _work('local@1', title: 'Beta Another Long Work Name', author: 'Writer Two', totalReadSeconds: 1800, lastReadAtMs: nowMs - _dayMs),
        _work('local@2', title: '99 Numbers Work', cover: null, totalReadSeconds: 0, progress: TopicReadProgress.unread, historyEp: null, historyPage: null),
        _work('local@3', title: '中文长标题测试漫画名称', totalReadSeconds: 600, lastReadAtMs: nowMs - 2 * _dayMs),
      ];
      final album = _album('custom:matrix', works);

      for (final showCovers in const [true, false]) {
        final repo = _makeRepo(
          TopicScopeConfig(
            albumAutoAdaptByTopic: false,
            albumWorkCardStyle: TopicHubCardStyle.compactList,
            albumWorkGroupBy: TopicAlbumGroupBy.nameAz,
            albumDirectoryShowCovers: showCovers,
            albumShowGroupIndexBar: true,
          ),
        );
        for (final width in const [200.0, 320.0, 360.0, 420.0, 768.0, 1024.0]) {
          for (final scaler in const [1.0, 1.3]) {
            await _pumpDetail(
              tester,
              repo: repo,
              album: album,
              width: width,
              height: 900,
              scaler: scaler,
            );
            expect(
              tester.takeException(),
              isNull,
              reason: 'showCovers=$showCovers width=$width scaler=$scaler',
            );
            expect(find.byType(ErrorWidget), findsNothing);
            expect(find.byType(BackdropFilter), findsNothing);
          }
        }
      }
    });
  });
}
