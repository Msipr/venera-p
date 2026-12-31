import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

TopicWorkItem _work(
  String key, {
  String title = 'Campus Story With A Very Long Title For Wrapping',
  bool fav = true,
  TopicReadProgress progress = TopicReadProgress.finished,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: title,
  cover: '$key.jpg',
  author: 'Alice',
  inFavorite: fav,
  inHistory: true,
  hasProgress: progress == TopicReadProgress.reading,
  totalReadSeconds: 3600,
  lastReadAtMs: DateTime(2026, 12, 20).millisecondsSinceEpoch,
  canonicalTags: const {'campus', 'daily', 'school'},
  readProgress: progress,
  revisitCount: 3,
  historyEp: 5,
  historyPage: 8,
  historyMaxPage: 20,
  chapterCount: 12,
  sessionChunks: 4,
);

TopicAlbum _album(
  String id,
  TopicKind kind, {
  List<TopicWorkItem>? works,
  String title = 'Topic',
}) => TopicAlbum(
  id: id,
  title: title,
  kind: kind,
  works: works ?? [_work('local@1'), _work('local@2', fav: false)],
  favoriteCount: 1,
  inProgressCount: 1,
  totalReadSeconds: 7200,
  lastActivityMs: DateTime(2026, 12, 20).millisecondsSinceEpoch,
);

TopicSnapshot _snapshot(List<TopicAlbum> custom) => (
  works: [for (final a in custom) ...a.works],
  autoAlbums: const <TopicAlbum>[],
  smartAlbums: const <TopicAlbum>[],
  customAlbums: custom,
  knownKeys: const <String>{},
  aliasLookup: const <String, String>{},
  candidates: const <TopicCandidateComic>[],
);

Future<void> _pumpAlbum(
  WidgetTester tester, {
  required TopicRepository repo,
  required TopicAlbum album,
  double width = 800,
  double scaler = 1,
}) async {
  tester.view.physicalSize = Size(width, 1600);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scaler)),
        child: child!,
      ),
      home: TopicHubPage(
        repository: repo,
        initialSnapshot: _snapshot([album]),
        initialAlbumId: album.id,
        onOpenComic: (_) {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

TopicRepository _repo(
  Map<String, dynamic> settings, {
  void Function()? onSave,
}) => TopicRepository(settings: settings, onSave: onSave ?? () {});

Map<String, dynamic> _settings(TopicScopeConfig scope) => {
  topicScopeConfigPrefsKey: scope.toJson(),
  customTopicsPrefsKey: [
    const CustomTopicDefinition(
      id: 'custom:mine',
      title: 'Mine',
      mode: CustomTopicMode.curated,
      memberKeys: ['local@1', 'local@2'],
    ).toJson(),
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('buildTopicWorks single-member history and chapter fallback', () {
    final works = buildTopicWorks(
      [
        const TopicSourceEntry(
          sourceKey: 'a',
          comicId: '1',
          inHistory: true,
          hasProgress: true,
          lastReadAtMs: 1000,
          historyEp: 2,
          historyPage: 3,
          historyMaxPage: 10,
          meta: ComicMetaRecord(sourceKey: 'a', comicId: '1', chapterCount: 9),
        ),
        const TopicSourceEntry(
          sourceKey: 'b',
          comicId: '2',
          inHistory: true,
          hasProgress: true,
          lastReadAtMs: 2000,
          historyEp: 5,
          historyPage: 8,
          historyMaxPage: 20,
        ),
      ],
      scope: const TopicScopeConfig(),
      aliasLookup: const {'a@1': 'a@1', 'b@2': 'a@1'},
    );
    expect(works, hasLength(1));
    expect(works.single.historyEp, 5);
    expect(works.single.historyPage, 8);
    expect(works.single.historyMaxPage, 20);
    expect(works.single.chapterCount, 9);
    expect(works.single.sessionChunks, 0);
  });

  test('patchTopicWorkFromMeta fills chapterCount and keeps fields', () {
    final w = _work('local@1').copyWith(chapterCount: null);
    final patched = patchTopicWorkFromMeta(w, {
      'local@1': const ComicMetaRecord(
        sourceKey: 'local',
        comicId: '1',
        chapterCount: 12,
      ),
    });
    expect(identical(patched, w), isFalse);
    expect(patched.chapterCount, 12);
    expect(patched.historyEp, 5);
    expect(patched.sessionChunks, 4);
    expect(patched.revisitCount, 3);
    final again = patchTopicWorkFromMeta(patched, {
      'local@1': const ComicMetaRecord(
        sourceKey: 'local',
        comicId: '1',
        chapterCount: 99,
      ),
    });
    expect(identical(again, patched), isTrue);
  });

  test('scope work-card fields roundtrip and sanitize', () {
    const scope = TopicScopeConfig(
      albumWorkCardStyle: TopicHubCardStyle.detailedList,
      albumWorkCardSize: TopicHubCardSize.large,
      albumWorkMetaMode: TopicWorkMetaMode.showAll,
    );
    final parsed = TopicScopeConfig.fromJson(scope.toJson());
    expect(parsed.albumWorkCardStyle, TopicHubCardStyle.detailedList);
    expect(parsed.albumWorkCardSize, TopicHubCardSize.large);
    expect(parsed.albumWorkMetaMode, TopicWorkMetaMode.showAll);
    final illegal = TopicScopeConfig.fromJson({
      'albumWorkCardStyle': 'magazineSlanted',
      'albumWorkCardSize': 'huge',
      'albumWorkMetaMode': 'nope',
    });
    expect(illegal.albumWorkCardStyle, TopicHubCardStyle.grid);
    expect(illegal.albumWorkCardSize, TopicHubCardSize.standard);
    expect(illegal.albumWorkMetaMode, TopicWorkMetaMode.autoByTopic);
    expect(
      const TopicScopeConfig()
          .copyWith(albumWorkCardStyle: TopicHubCardStyle.timeline)
          .albumWorkCardStyle,
      TopicHubCardStyle.timeline,
    );
    expect(
      const TopicScopeConfig()
          .copyWith(albumWorkCardStyle: TopicHubCardStyle.bannerStrip)
          .albumWorkCardStyle,
      TopicHubCardStyle.grid,
    );
  });

  test('meta lines contextual matrix, no fabricated denominator', () {
    final w = _work('local@1');
    String join(TopicAlbum a, TopicWorkMetaMode m) => buildTopicWorkMetaLines(
      w,
      album: a,
      mode: m,
      size: TopicHubCardSize.large,
    ).join(' | ');
    final reading = join(
      _album('auto:smart:progress-reading', TopicKind.smart),
      TopicWorkMetaMode.autoByTopic,
    );
    expect(reading, contains('Ep 5/12'));
    expect(reading, contains('8/20'));
    expect(reading, contains('2026-12-20'));
    final recent = join(
      _album('auto:smart:recent-7d', TopicKind.smart),
      TopicWorkMetaMode.autoByTopic,
    );
    expect(recent.indexOf('2026-12-20'), lessThan(recent.indexOf('Ep 5/12')));
    final frequent = join(
      _album('auto:smart:frequent', TopicKind.smart),
      TopicWorkMetaMode.autoByTopic,
    );
    expect(frequent, contains('3×'));
    final tag = join(
      _album('auto:tag:campus', TopicKind.tag, title: 'campus'),
      TopicWorkMetaMode.autoByTopic,
    );
    expect(tag, contains('Alice'));
    final author = join(
      _album('auto:author:alice', TopicKind.author, title: 'Alice'),
      TopicWorkMetaMode.autoByTopic,
    );
    expect(author, contains('campus'));
    final all = join(
      _album('custom:mine', TopicKind.custom),
      TopicWorkMetaMode.showAll,
    );
    expect(all, contains('Alice'));
    expect(all, contains('3×'));
    final minimal = join(
      _album('custom:mine', TopicKind.custom),
      TopicWorkMetaMode.minimal,
    );
    expect(minimal, contains('Finished'));
    expect(minimal, isNot(contains('Ep')));
    final unknown = buildTopicWorkMetaLines(
      w.copyWith(chapterCount: null),
      album: _album('auto:smart:progress-reading', TopicKind.smart),
      mode: TopicWorkMetaMode.autoByTopic,
      size: TopicHubCardSize.large,
    ).join(' ');
    expect(unknown, contains('Ep 5'));
    expect(unknown, isNot(contains('Ep 5/')));
  });

  testWidgets('album layout dialog saves once, repeat is zero-write', (
    tester,
  ) async {
    var saves = 0;
    final settings = _settings(const TopicScopeConfig());
    final repo = _repo(settings, onSave: () => saves++);
    final album = _album('custom:mine', TopicKind.custom, title: 'Mine');
    await _pumpAlbum(tester, repo: repo, album: album);
    expect(find.byKey(const ValueKey('topic_work_local@1')), findsOneWidget);
    expect(find.text('Favorited'), findsWidgets);
    expect(find.text('Finished'), findsWidgets);
    // T-1: pin badge hidden until cover edit mode is toggled on.
    expect(find.byKey(const ValueKey('topic_pin_cover_local@1')), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('topic_cover_edit_mode_toggle')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_pin_cover_local@1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topic_work_remove_local@1')),
      findsOneWidget,
    );
    final pinMaterial = tester.widget<Material>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('topic_pin_cover_local@1')),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(pinMaterial.color, Colors.black.withValues(alpha: 0.50));

    await tester.tap(find.byKey(const ValueKey('topic_album_layout_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_work_style_detailed')));
    await tester.tap(find.byKey(const ValueKey('topic_work_size_large')));
    await tester.tap(find.byKey(const ValueKey('topic_work_meta_all')));
    await tester.pump();
    expect(saves, 0);
    await tester.tap(find.byKey(const ValueKey('topic_work_layout_done')));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(repo.loadScope().albumWorkCardStyle, TopicHubCardStyle.detailedList);
    expect(repo.loadScope().albumWorkCardSize, TopicHubCardSize.large);
    expect(repo.loadScope().albumWorkMetaMode, TopicWorkMetaMode.showAll);

    await tester.tap(find.byKey(const ValueKey('topic_album_layout_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_work_style_detailed')));
    await tester.tap(find.byKey(const ValueKey('topic_work_layout_done')));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('work card styles sizes widths zero overflow', (tester) async {
    addTearDown(tester.view.reset);
    final album = _album('custom:mine', TopicKind.custom, title: 'Mine');
    for (final style in [
      TopicHubCardStyle.grid,
      TopicHubCardStyle.detailedList,
      TopicHubCardStyle.compactList,
    ]) {
      for (final size in TopicHubCardSize.values) {
        final repo = _repo(
          _settings(
            TopicScopeConfig(
              albumWorkCardStyle: style,
              albumWorkCardSize: size,
              albumWorkMetaMode: TopicWorkMetaMode.showAll,
            ),
          ),
        );
        await _pumpAlbum(tester, repo: repo, album: album, width: 360);
        expect(
          find.byKey(const ValueKey('topic_work_local@1')),
          findsOneWidget,
        );
        expect(find.byType(BackdropFilter), findsNothing);
        expect(tester.takeException(), isNull, reason: '$style $size');
      }
      for (final width in [200.0, 720.0, 1100.0]) {
        final repo = _repo(
          _settings(
            TopicScopeConfig(
              albumWorkCardStyle: style,
              albumWorkMetaMode: TopicWorkMetaMode.autoByTopic,
            ),
          ),
        );
        await _pumpAlbum(
          tester,
          repo: repo,
          album: album,
          width: width,
          scaler: 1.3,
        );
        expect(tester.takeException(), isNull, reason: '$style $width');
      }
    }
  });

  testWidgets('curated work actions never overlap at compact size', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final album = _album('custom:mine', TopicKind.custom, title: 'Mine');
    for (final style in [
      TopicHubCardStyle.grid,
      TopicHubCardStyle.detailedList,
      TopicHubCardStyle.compactList,
    ]) {
      for (final (width, scaler) in [(360.0, 1.0), (200.0, 1.3)]) {
        final repo = _repo(
          _settings(
            TopicScopeConfig(
              albumWorkCardStyle: style,
              albumWorkCardSize: TopicHubCardSize.compact,
            ),
          ),
        );
        await _pumpAlbum(
          tester,
          repo: repo,
          album: album,
          width: width,
          scaler: scaler,
        );
        final pin = find.byKey(const ValueKey('topic_pin_cover_local@1'));
        if (pin.evaluate().isEmpty) {
          await tester.tap(
            find.byKey(const ValueKey('topic_cover_edit_mode_toggle')),
            warnIfMissed: false,
          );
          await tester.pumpAndSettle();
        }
        final remove = find.byKey(const ValueKey('topic_work_remove_local@1'));
        expect(pin, findsOneWidget, reason: '$style $width pin');
        expect(remove, findsOneWidget, reason: '$style $width remove');
        expect(
          tester.getRect(pin).overlaps(tester.getRect(remove)),
          isFalse,
          reason: '$style $width x$scaler actions overlap',
        );
        expect(tester.takeException(), isNull, reason: '$style $width');
      }
    }
  });

  testWidgets('portal fixes: left bar, spotlight dedupe, banner hot covers', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    TopicAlbum many(String id, TopicKind kind, int seed) => TopicAlbum(
      id: id,
      title: 'Topic $id',
      kind: kind,
      works: [
        for (var i = 0; i < 10; i++)
          _work('local@$seed-$i', title: 'Work $seed-$i'),
      ],
      favoriteCount: 3,
      inProgressCount: 2,
      totalReadSeconds: 7200,
      lastActivityMs: DateTime(2026, 12, 20).millisecondsSinceEpoch,
    );
    final custom = [
      for (var i = 0; i < 3; i++) many('custom:c$i', TopicKind.custom, i),
    ];
    final tag = [
      for (var i = 0; i < 4; i++) many('auto:tag:t$i', TopicKind.tag, 10 + i),
    ];
    final author = [
      for (var i = 0; i < 3; i++)
        many('auto:author:a$i', TopicKind.author, 20 + i),
    ];
    final smart = [
      many('auto:smart:progress-reading', TopicKind.smart, 30),
      many('auto:smart:recent-7d', TopicKind.smart, 31),
      many('auto:smart:frequent', TopicKind.smart, 32),
    ];
    final works = <String, TopicWorkItem>{};
    for (final a in [...custom, ...tag, ...author, ...smart]) {
      for (final w in a.works) {
        works[w.workKey] = w;
      }
    }
    final snapshot = (
      works: works.values.toList(),
      autoAlbums: [...tag, ...author],
      smartAlbums: smart,
      customAlbums: custom,
      knownKeys: works.keys.toSet(),
      aliasLookup: const <String, String>{},
      candidates: const <TopicCandidateComic>[],
    );
    final repo = _repo(
      _settings(
        const TopicScopeConfig(hubCardStyle: TopicHubCardStyle.bannerStrip),
      ),
    );
    tester.view.physicalSize = const Size(1100, 2400);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: TopicHubPage(
          repository: repo,
          snapshotLoader: (_) => snapshot,
          onOpenComic: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_discover_portal')), findsOneWidget);
    final discoverX = tester.getTopLeft(find.text('Discover').first).dx;
    expect(discoverX, lessThan(40));
    // Banner hot preview carries up to 8 covers for some hot album.
    final coverKeys = find.byWidgetPredicate((w) {
      final k = w.key;
      return k is ValueKey<String> && k.value.startsWith('topic_album_cover_');
    });
    expect(coverKeys.evaluate().length, greaterThan(4));
    // Scroll to spotlight and verify stats line is not duplicated there.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('topic_portal_section_spotlight')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    final spotlight = find.byKey(
      const ValueKey('topic_portal_section_spotlight'),
    );
    expect(spotlight, findsOneWidget);
    for (final a in smart) {
      expect(
        find.descendant(
          of: spotlight,
          matching: find.text(formatTopicAlbumStats(a)),
        ),
        findsNothing,
      );
    }
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('translation new keys exactly three sections no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Work card layout',
      'Info display',
      'Auto by topic',
      'Minimal',
      'sessions',
      'chapters',
      'sources',
      'Done',
    ];
    for (final key in keys) {
      for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
        expect(
          (decoded[section] as Map).containsKey(key),
          isTrue,
          reason: '$section $key',
        );
      }
      expect(
        RegExp(
          '^\\s*${RegExp.escape(jsonEncode(key))}:',
          multiLine: true,
        ).allMatches(raw).length,
        3,
        reason: key,
      );
    }
  });
}
