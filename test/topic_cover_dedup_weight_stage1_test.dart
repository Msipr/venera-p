import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(
  String key, {
  String? title,
  String? cover,
  int? lastReadAtMs,
  int? addedAtMs,
  TopicReadProgress progress = TopicReadProgress.unread,
  bool hasProgress = false,
  bool inFavorite = false,
  int revisitCount = 0,
  int sessionChunks = 0,
  int totalReadSeconds = 0,
  double? userRating,
  int commentCount = 0,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: title ?? 'Work $key',
  cover: cover ?? '$key.jpg',
  inFavorite: inFavorite,
  hasProgress: hasProgress,
  lastReadAtMs: lastReadAtMs,
  addedAtMs: addedAtMs,
  readProgress: progress,
  revisitCount: revisitCount,
  sessionChunks: sessionChunks,
  totalReadSeconds: totalReadSeconds,
  userRating: userRating,
  commentCount: commentCount,
);

TopicAlbum _album(
  String id,
  List<TopicWorkItem> works, {
  TopicKind kind = TopicKind.tag,
  String? title,
}) => TopicAlbum(
  id: id,
  title: title ?? id,
  kind: kind,
  works: works,
  favoriteCount: works.where((w) => w.inFavorite).length,
  totalReadSeconds: works.fold(0, (s, w) => s + w.totalReadSeconds),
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
  double height = 1000,
  double scaler = 1.0,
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
        snapshotLoader: (_) => snapshot,
      ),
    ),
  );
  await tester.pump();
}

Future<void> _flush(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(seconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('topicWorkCoverReadingWeight formula matches deterministic spec', () {
    final w = _work(
      'a@1',
      totalReadSeconds: 3600,
      sessionChunks: 4,
      progress: TopicReadProgress.reading,
      userRating: 4.5,
      commentCount: 2,
      inFavorite: true,
    );
    expect(
      topicWorkCoverReadingWeight(w),
      closeTo(
        math.sqrt(3600.0) * 0.8 + 4 * 3.0 + 6.0 + 8.0 + 3.0 + 4.0,
        1e-9,
      ),
    );

    final capped = _work(
      'a@2',
      totalReadSeconds: 100000,
      revisitCount: 20,
      progress: TopicReadProgress.finished,
      userRating: 5.0,
      commentCount: 1,
      inFavorite: true,
    );
    expect(
      topicWorkCoverReadingWeight(capped),
      closeTo(60.0 + 15.0 + 8.0 + 8.0 + 3.0 + 4.0, 1e-9),
    );

    final hasProgOnly = _work('a@3', hasProgress: true, userRating: 3.9);
    expect(topicWorkCoverReadingWeight(hasProgOnly), closeTo(4.0, 1e-9));

    final bare = _work('a@4');
    expect(topicWorkCoverReadingWeight(bare), 0.0);
  });

  test('readingWeight sorts by weight desc then lastReadAt then addedAt', () {
    final highRead = _work(
      'eh@1',
      cover: 'high_read.jpg',
      totalReadSeconds: 3600,
      lastReadAtMs: 1000,
      addedAtMs: 1000,
    );
    final lowReadRecent = _work(
      'eh@2',
      cover: 'low_read_recent.jpg',
      totalReadSeconds: 10,
      lastReadAtMs: 9000,
      addedAtMs: 9000,
    );
    final unreadNew = _work(
      'eh@3',
      cover: 'unread_new.jpg',
      addedAtMs: 8000,
    );
    final unreadOld = _work(
      'eh@4',
      cover: 'unread_old.jpg',
      addedAtMs: 2000,
    );
    final album = _album('tag:reading', [
      unreadOld,
      lowReadRecent,
      unreadNew,
      highRead,
    ]);
    final picked = topicAlbumPreviewCovers(
      [album],
      max: 4,
      priority: TopicPreviewPriority.readingWeight,
      dedupMode: TopicCoverDedupMode.distinctPrimary,
    )[album.id]!;
    expect(picked.map((e) => e.cover).toList(), [
      'high_read.jpg',
      'low_read_recent.jpg',
      'unread_new.jpg',
      'unread_old.jpg',
    ]);

    // Tie-break: same weight -> positive lastReadAt desc (null/0 last) ->
    // positive addedAt desc (null/0 last) -> preferred source -> workKey asc.
    final tReadPos = _work('z@1', cover: 'read_pos.jpg', lastReadAtMs: 500, addedAtMs: 100);
    final tReadZero = _work('z@2', cover: 'read_zero.jpg', lastReadAtMs: 0, addedAtMs: 900);
    final tAddedNull = _work('z@3', cover: 'added_null.jpg', addedAtMs: null);
    final tPref = _work('pref@4', cover: 'pref.jpg', addedAtMs: 900);
    final tUnpref = _work('aaa@5', cover: 'unpref.jpg', addedAtMs: 900);
    final tieAlbum = _album('tag:ties', [
      tAddedNull,
      tUnpref,
      tReadZero,
      tPref,
      tReadPos,
    ]);
    final tiePicked = topicAlbumPreviewCovers(
      [tieAlbum],
      max: 5,
      preferredSourceKeys: const {'pref'},
      priority: TopicPreviewPriority.readingWeight,
      dedupMode: TopicCoverDedupMode.none,
    )[tieAlbum.id]!;
    expect(tiePicked.map((e) => e.cover).toList(), [
      'read_pos.jpg',
      'pref.jpg',
      'unpref.jpg',
      'read_zero.jpg',
      'added_null.jpg',
    ]);
  });

  test('two-pass distinctPrimary prevents primary cover collisions and balances fallback', () {
    List<TopicWorkItem> sharedWorks() => [
      _work('eh@1', cover: 'A.jpg', totalReadSeconds: 4000),
      _work('eh@2', cover: 'B.jpg', totalReadSeconds: 3000),
      _work('eh@3', cover: 'C.jpg', totalReadSeconds: 2000),
      _work('eh@4', cover: 'D.jpg', totalReadSeconds: 1000),
    ];

    // 4 overlapping albums sharing [A, B, C, D] with max = 4.
    final fourAlbums = [
      for (var i = 1; i <= 4; i++) _album('tag:t$i', sharedWorks()),
    ];
    final distinct4 = topicAlbumPreviewCovers(
      fourAlbums,
      max: 4,
      priority: TopicPreviewPriority.readingWeight,
      dedupMode: TopicCoverDedupMode.distinctPrimary,
    );
    expect(
      [for (final a in fourAlbums) distinct4[a.id]!.first.cover],
      ['A.jpg', 'B.jpg', 'C.jpg', 'D.jpg'],
    );
    for (final a in fourAlbums) {
      expect(distinct4[a.id]!.map((e) => e.cover).toSet().length, 4);
    }

    // Legacy greedy exhausts all 4 covers on album 1, forcing album 2..4 back to A.
    final greedy4 = topicAlbumPreviewCovers(
      fourAlbums,
      max: 4,
      priority: TopicPreviewPriority.readingWeight,
    );
    expect(
      [for (final a in fourAlbums) greedy4[a.id]!.first.cover],
      ['A.jpg', 'A.jpg', 'A.jpg', 'A.jpg'],
    );

    // 6 overlapping albums sharing [A, B, C, D] -> 5 & 6 balance to A / B.
    final sixAlbums = [
      for (var i = 1; i <= 6; i++) _album('tag:s$i', sharedWorks()),
    ];
    final distinct6Single = topicAlbumPreviewCovers(
      sixAlbums,
      max: 1,
      priority: TopicPreviewPriority.readingWeight,
      dedupMode: TopicCoverDedupMode.distinctPrimary,
    );
    expect(
      [for (final a in sixAlbums) distinct6Single[a.id]!.first.cover],
      ['A.jpg', 'B.jpg', 'C.jpg', 'D.jpg', 'A.jpg', 'B.jpg'],
    );

    final distinct6Multi = topicAlbumPreviewCovers(
      sixAlbums,
      max: 4,
      priority: TopicPreviewPriority.readingWeight,
      dedupMode: TopicCoverDedupMode.distinctPrimary,
    );
    expect(
      [for (final a in sixAlbums) distinct6Multi[a.id]!.first.cover],
      ['A.jpg', 'B.jpg', 'C.jpg', 'D.jpg', 'A.jpg', 'B.jpg'],
    );

    // dedupMode: none returns top weighted cover A for every album.
    final none6 = topicAlbumPreviewCovers(
      sixAlbums,
      max: 4,
      priority: TopicPreviewPriority.readingWeight,
      dedupMode: TopicCoverDedupMode.none,
    );
    expect(
      [for (final a in sixAlbums) none6[a.id]!.first.cover],
      ['A.jpg', 'A.jpg', 'A.jpg', 'A.jpg', 'A.jpg', 'A.jpg'],
    );

    // Pinned cover locks slot 0 and increments global frequency so other albums avoid it.
    final pinnedMap = topicAlbumPreviewCovers(
      fourAlbums,
      max: 2,
      pinnedCoverByAlbumId: {'tag:t2': 'eh@1'},
      priority: TopicPreviewPriority.readingWeight,
      dedupMode: TopicCoverDedupMode.distinctPrimary,
    );
    expect(pinnedMap['tag:t2']!.first.cover, 'A.jpg');
    expect(pinnedMap['tag:t1']!.first.cover, isNot('A.jpg'));
    expect(pinnedMap['tag:t3']!.first.cover, isNot('A.jpg'));
    expect(pinnedMap['tag:t4']!.first.cover, isNot('A.jpg'));
    expect(
      {for (final a in fourAlbums) pinnedMap[a.id]!.first.cover}.length,
      4,
    );

    // reservedCovers initialized to 1 steer primary selection away from A.jpg.
    final reservedOut = topicAlbumPreviewCovers(
      fourAlbums.take(3).toList(),
      max: 1,
      reservedCovers: const {'A.jpg'},
      priority: TopicPreviewPriority.readingWeight,
      dedupMode: TopicCoverDedupMode.distinctPrimary,
    );
    expect(
      [for (final a in fourAlbums.take(3)) reservedOut[a.id]!.first.cover],
      ['B.jpg', 'C.jpg', 'D.jpg'],
    );
  });

  test('dynamicRotate still rotates by seed while keeping distinctPrimary', () {
    List<TopicWorkItem> works() => [
      for (var i = 1; i <= 6; i++) _work('eh@$i', cover: 'c$i.jpg'),
    ];
    final albums = [
      for (var i = 1; i <= 4; i++) _album('tag:rot$i', works()),
    ];
    final run1 = topicAlbumPreviewCovers(
      albums,
      max: 2,
      seed: 101,
      priority: TopicPreviewPriority.dynamicRotate,
      dedupMode: TopicCoverDedupMode.distinctPrimary,
    );
    final run2 = topicAlbumPreviewCovers(
      albums,
      max: 2,
      seed: 202,
      priority: TopicPreviewPriority.dynamicRotate,
      dedupMode: TopicCoverDedupMode.distinctPrimary,
    );
    expect(
      {for (final a in albums) run1[a.id]!.first.cover}.length,
      4,
    );
    expect(
      {for (final a in albums) run2[a.id]!.first.cover}.length,
      4,
    );
    expect(
      [for (final a in albums) run1[a.id]!.first.cover],
      isNot(equals([for (final a in albums) run2[a.id]!.first.cover])),
    );
  });

  test('TopicScopeConfig defaults, roundtrip, and launcher static wiring', () {
    const defaults = TopicScopeConfig();
    expect(defaults.previewPriority, TopicPreviewPriority.readingWeight);
    expect(defaults.deduplicateTopicCovers, isTrue);

    final defaultRt = TopicScopeConfig.fromJson(
      jsonDecode(jsonEncode(defaults.toJson())),
    );
    expect(defaultRt.previewPriority, TopicPreviewPriority.readingWeight);
    expect(defaultRt.deduplicateTopicCovers, isTrue);

    final custom = defaults.copyWith(
      previewPriority: TopicPreviewPriority.dynamicRotate,
      deduplicateTopicCovers: false,
    );
    final customRt = TopicScopeConfig.fromJson(
      jsonDecode(jsonEncode(custom.toJson())),
    );
    expect(customRt.previewPriority, TopicPreviewPriority.dynamicRotate);
    expect(customRt.deduplicateTopicCovers, isFalse);

    final legacy = TopicScopeConfig.fromJson(const {});
    expect(legacy.previewPriority, TopicPreviewPriority.readingWeight);
    expect(legacy.deduplicateTopicCovers, isTrue);

    final junk = TopicScopeConfig.fromJson(const {
      'previewPriority': 'unknown_future_mode',
      'deduplicateTopicCovers': 'no',
    });
    expect(junk.previewPriority, TopicPreviewPriority.readingWeight);
    expect(junk.deduplicateTopicCovers, isTrue);

    final launcher = File(
      'lib/pages/launcher_home_page.dart',
    ).readAsStringSync();
    expect(launcher, contains('scope.previewPriority.name'));
    expect(launcher, contains('priority: scope.previewPriority'));
    expect(launcher, contains('scope.deduplicateTopicCovers'));
    expect(launcher, contains('TopicCoverDedupMode.distinctPrimary'));
    expect(launcher, contains('TopicCoverDedupMode.none'));
  });

  test('translation.json contains new keys exactly once in all 3 locales', () {
    final data =
        jsonDecode(File('assets/translation.json').readAsStringSync())
            as Map<String, dynamic>;
    const requiredKeys = [
      'Reading weight first',
      'Deduplicate topic covers',
    ];
    for (final locale in const ['zh_CN', 'zh_TW', 'en_US']) {
      final map = data[locale] as Map<String, dynamic>;
      for (final key in requiredKeys) {
        expect(map.containsKey(key), isTrue, reason: '$locale missing $key');
        expect(
          (map[key] as String).trim().isNotEmpty,
          isTrue,
          reason: '$locale blank $key',
        );
      }
    }
    final raw = File('assets/translation.json').readAsStringSync();
    for (final key in requiredKeys) {
      final count = RegExp('"${RegExp.escape(key)}"\\s*:').allMatches(raw).length;
      expect(count, 3, reason: '$key expected exactly 3 occurrences');
    }
  });

  testWidgets('layout dialog switches readingWeight/dynamicRotate and dedup toggle', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    var saves = 0;
    final repo = TopicRepository(settings: {}, onSave: () => saves++);
    final album = _album(
      'custom:demo',
      [
        _work('eh@1', cover: 'a.jpg', totalReadSeconds: 1200),
        _work('eh@2', cover: 'b.jpg', totalReadSeconds: 600),
      ],
      kind: TopicKind.custom,
    );
    await _pumpHub(
      tester,
      repo: repo,
      snapshot: _snapshot(custom: [album]),
      width: 768,
      height: 1200,
    );

    await tester.tap(find.byKey(const ValueKey('topic_layout_menu')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_preview_priority_readingWeight')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topic_preview_priority_dynamicRotate')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topic_layout_dedup_covers')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const ValueKey('topic_layout_dedup_covers')),
          )
          .value,
      isTrue,
    );

    await tester.tap(
      find.byKey(const ValueKey('topic_preview_priority_dynamicRotate')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('topic_layout_dedup_covers')));
    await tester.pump();
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const ValueKey('topic_layout_dedup_covers')),
          )
          .value,
      isFalse,
    );

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(saves, 1);
    final saved = repo.loadScope();
    expect(saved.previewPriority, TopicPreviewPriority.dynamicRotate);
    expect(saved.deduplicateTopicCovers, isFalse);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.takeException(), isNull);
    await _flush(tester);
  });

  testWidgets('layout dialog zero overflow across 360/768dp and 1.0/1.3x', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final repo = TopicRepository(settings: {});
    final album = _album(
      'custom:ovf',
      [_work('eh@1', cover: 'a.jpg', totalReadSeconds: 900)],
      kind: TopicKind.custom,
    );
    for (final width in const [360.0, 768.0]) {
      for (final scaler in const [1.0, 1.3]) {
        await _pumpHub(
          tester,
          repo: repo,
          snapshot: _snapshot(custom: [album]),
          width: width,
          height: 900,
          scaler: scaler,
        );
        await tester.tap(find.byKey(const ValueKey('topic_layout_menu')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('topic_layout_dedup_covers')),
          findsOneWidget,
          reason: 'width=$width scaler=$scaler',
        );
        expect(
          find.byType(BackdropFilter),
          findsNothing,
          reason: 'width=$width scaler=$scaler',
        );
        expect(
          tester.takeException(),
          isNull,
          reason: 'width=$width scaler=$scaler',
        );
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        await _flush(tester);
      }
    }
  });
}
