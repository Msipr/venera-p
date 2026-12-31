import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

final _now = DateTime.now().millisecondsSinceEpoch;
const _day = 86400000;

TopicWorkItem _work(
  String key, {
  int secs = 3600,
  bool fav = true,
  bool recent = true,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: 'cover-$key.jpg',
  author: 'Alice',
  inFavorite: fav,
  inHistory: secs > 0,
  hasProgress: secs > 0,
  totalReadSeconds: secs,
  lastReadAtMs: recent ? _now - _day : null,
  canonicalTags: const {'campus'},
  readProgress: secs > 0 ? TopicReadProgress.reading : TopicReadProgress.unread,
  historyEp: secs > 0 ? 3 : null,
  historyPage: secs > 0 ? 5 : null,
  chapterCount: 12,
);

TopicAlbum _album(
  String id,
  String title,
  TopicKind kind, {
  required int works,
  required int secsEach,
  String source = 'local',
  bool fav = true,
}) {
  final list = [
    for (var i = 0; i < works; i++)
      _work(
        '$source@${id.hashCode.abs()}-$i',
        secs: secsEach,
        fav: fav,
        recent: secsEach > 0,
      ),
  ];
  return TopicAlbum(
    id: id,
    title: title,
    kind: kind,
    works: list,
    favoriteCount: fav ? works : 0,
    inProgressCount: secsEach > 0 ? works : 0,
    totalReadSeconds: secsEach * works,
    lastActivityMs: secsEach > 0 ? _now - _day : null,
  );
}

/// 25 authors spanning all four tiers.
List<TopicAlbum> _authors25() => [
  for (var i = 0; i < 6; i++)
    _album(
      'auto:author:feat$i',
      'Featured Author $i',
      TopicKind.author,
      works: 10,
      secsEach: 2000,
    ),
  for (var i = 0; i < 4; i++)
    _album(
      'auto:author:compact$i',
      'Compact Author $i',
      TopicKind.author,
      works: 2,
      secsEach: 1800,
    ),
  for (var i = 0; i < 5; i++)
    _album(
      'auto:author:std$i',
      'Standard Author $i',
      TopicKind.author,
      works: 5,
      secsEach: 1000,
    ),
  for (var i = 0; i < 10; i++)
    _album(
      'auto:author:tail$i',
      'Tail Author $i',
      TopicKind.author,
      works: 1,
      secsEach: 0,
      fav: false,
    ),
];

TopicSnapshot _snapshot({
  List<TopicAlbum> custom = const [],
  List<TopicAlbum> tag = const [],
  List<TopicAlbum> author = const [],
  List<TopicAlbum> smart = const [],
}) {
  final works = <String, TopicWorkItem>{};
  for (final a in [...custom, ...tag, ...author, ...smart]) {
    for (final w in a.works) {
      works[w.workKey] = w;
    }
  }
  return (
    works: works.values.toList(),
    autoAlbums: [...tag, ...author],
    smartAlbums: smart,
    customAlbums: custom,
    knownKeys: works.keys.toSet(),
    aliasLookup: const {},
    candidates: const [],
  );
}

Future<void> _pump(
  WidgetTester tester, {
  required TopicRepository repo,
  required TopicSnapshot snapshot,
  double width = 1100,
  double height = 2400,
  double scaler = 1,
  String? navKey,
  void Function(String)? onOpenComic,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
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
        key: UniqueKey(),
        repository: repo,
        initialSnapshot: snapshot,
        onOpenComic: onOpenComic ?? (_) {},
        discoverySeedOverride: 424242,
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (navKey != null) {
    await tester.ensureVisible(find.byKey(ValueKey(navKey)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(navKey)));
    await tester.pumpAndSettle();
  }
}

TopicRepository _repo({void Function()? onSave, TopicScopeConfig? scope}) =>
    TopicRepository(
      settings: {
        topicScopeConfigPrefsKey: (scope ?? const TopicScopeConfig()).toJson(),
      },
      onSave: onSave,
    );

int _chipCount(WidgetTester tester, String prefix) => find
    .byWidgetPredicate((w) {
      final k = w.key;
      return k is ValueKey<String> && k.value.startsWith(prefix);
    })
    .evaluate()
    .length;

void _expectClean(WidgetTester tester) {
  expect(tester.takeException(), isNull);
  final blurName =
      'Backdrop'
      'Filter';
  expect(
    find.byWidgetPredicate((w) => w.runtimeType.toString() == blurName),
    findsNothing,
  );
  final keys = <String>[];
  for (final e in find.byWidgetPredicate((_) => true).evaluate()) {
    final k = e.widget.key;
    if (k is ValueKey<String>) keys.add(k.value);
  }
  expect(keys.toSet().length, keys.length, reason: 'duplicate keys');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  testWidgets('19 authors stay flat, 25 authors group into tiers', (
    tester,
  ) async {
    final authors = _authors25();
    await _pump(
      tester,
      repo: _repo(),
      snapshot: _snapshot(author: authors.take(19).toList()),
      navKey: 'topic_nav_author',
    );
    expect(find.byKey(const ValueKey('topic_hub_group_mode_button')), findsOne);
    expect(find.byKey(const ValueKey('topic_grouped_list')), findsNothing);
    _expectClean(tester);

    await _pump(
      tester,
      repo: _repo(),
      snapshot: _snapshot(author: authors),
      navKey: 'topic_nav_author',
    );
    expect(find.byKey(const ValueKey('topic_grouped_list')), findsOne);
    for (final id in [
      'tier:featured',
      'tier:compact',
      'tier:standard',
      'tier:long_tail',
    ]) {
      expect(
        find.byKey(ValueKey('topic_group_section_$id')),
        findsOne,
        reason: id,
      );
    }
    await tester.tap(find.byKey(const ValueKey('topic_hub_anchor_sheet_button')));
    await tester.pumpAndSettle();
    for (final id in [
      'tier:featured',
      'tier:compact',
      'tier:standard',
      'tier:long_tail',
    ]) {
      expect(find.byKey(ValueKey('topic_group_anchor_$id')), findsOne);
    }
    Navigator.of(
      tester.element(find.byKey(const ValueKey('topic_group_anchor_tier:featured'))),
    ).pop();
    await tester.pumpAndSettle();
    // Long tail defaults collapsed: no tail chips yet.
    expect(_chipCount(tester, 'topic_album_auto:author:tail'), 0);
    _expectClean(tester);
  });

  testWidgets('discover, smart list and search never group', (tester) async {
    final smart = [
      for (var i = 0; i < 25; i++)
        _album(
          'auto:smart:s$i',
          'Smart $i',
          TopicKind.smart,
          works: 5,
          secsEach: 1000,
        ),
    ];
    final snapshot = _snapshot(author: _authors25(), smart: smart);
    await _pump(tester, repo: _repo(), snapshot: snapshot);
    expect(find.byKey(const ValueKey('topic_grouped_list')), findsNothing);
    expect(find.byKey(const ValueKey('topic_group_mode_smart')), findsNothing);

    await _pump(
      tester,
      repo: _repo(
        scope: const TopicScopeConfig(smartViewMode: TopicSmartViewMode.list),
      ),
      snapshot: snapshot,
      navKey: 'topic_nav_smart',
    );
    expect(find.byKey(const ValueKey('topic_grouped_list')), findsNothing);
    expect(find.byKey(const ValueKey('topic_group_mode_smart')), findsNothing);

    // Search from the author tab stays flat.
    await _pump(
      tester,
      repo: _repo(),
      snapshot: snapshot,
      navKey: 'topic_nav_author',
    );
    await tester.tap(find.byKey(const ValueKey('topic_search_toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('topic_search_field')),
      'Featured Author 1',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_search_results')), findsOne);
    expect(find.byKey(const ValueKey('topic_grouped_list')), findsNothing);
    _expectClean(tester);
  });

  testWidgets('mode switch persists per nav, repeat tap does not save', (
    tester,
  ) async {
    var saves = 0;
    final repo = _repo(onSave: () => saves++);
    await _pump(
      tester,
      repo: repo,
      snapshot: _snapshot(author: _authors25()),
      navKey: 'topic_nav_author',
    );
    expect(find.byKey(const ValueKey('topic_grouped_list')), findsOne);

    await tester.tap(find.byKey(const ValueKey('topic_hub_group_mode_button')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_group_mode_sourceAndCategory')),
    );
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(repo.loadScope().hubGroupingModeByNav, {
      'nav:author': TopicHubGroupingMode.sourceAndCategory,
    });
    expect(
      find.byKey(const ValueKey('topic_group_section_src:local:')),
      findsOne,
    );

    await tester.tap(find.byKey(const ValueKey('topic_hub_group_mode_button')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_group_mode_sourceAndCategory')),
    );
    await tester.pumpAndSettle();
    expect(saves, 1);

    await tester.tap(find.byKey(const ValueKey('topic_hub_group_mode_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_group_mode_none')));
    await tester.pumpAndSettle();
    expect(saves, 2);
    expect(find.byKey(const ValueKey('topic_grouped_list')), findsNothing);
    expect(
      repo.loadScope().hubGroupingModeByNav['nav:author'],
      TopicHubGroupingMode.none,
    );
    _expectClean(tester);
  });

  testWidgets('compact card: cover opens comic, header opens album, '
      'long press opens sheet', (tester) async {
    final opened = <String>[];
    await _pump(
      tester,
      // Wide panes now merge small topics by default; this case
      // asserts the unmerged compact card, so opt out explicitly.
      repo: _repo(
        scope: const TopicScopeConfig(mergeSmallTopicsInGrouping: false),
      ),
      snapshot: _snapshot(author: _authors25()),
      navKey: 'topic_nav_author',
      onOpenComic: opened.add,
    );
    final card = find.byKey(const ValueKey('topic_album_auto:author:compact0'));
    expect(card, findsOne);
    final cover = find.descendant(
      of: card,
      matching: find.byWidgetPredicate((w) {
        final k = w.key;
        return k is ValueKey<String> &&
            k.value.startsWith('topic_compact_work_auto:author:compact0_');
      }),
    );
    expect(cover, findsNWidgets(2));
    await tester.ensureVisible(cover.first);
    await tester.pumpAndSettle();
    await tester.tap(cover.first);
    await tester.pumpAndSettle();
    expect(opened.length, 1);

    await tester.longPress(card);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_album_action_sheet')), findsOne);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Compact Author 0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Compact Author 0'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_album_layout_menu')), findsOne);
    _expectClean(tester);
  });

  testWidgets('long tail chips batch, show more and chip tap', (tester) async {
    final authors = [
      for (var i = 0; i < 2; i++)
        _album(
          'auto:author:feat$i',
          'Featured $i',
          TopicKind.author,
          works: 10,
          secsEach: 2000,
        ),
      for (var i = 0; i < 2; i++)
        _album(
          'auto:author:compact$i',
          'Compact $i',
          TopicKind.author,
          works: 2,
          secsEach: 1800,
        ),
      for (var i = 0; i < 2; i++)
        _album(
          'auto:author:std$i',
          'Standard $i',
          TopicKind.author,
          works: 5,
          secsEach: 1000,
        ),
      for (var i = 0; i < 60; i++)
        _album(
          'auto:author:tail$i',
          'Tail $i',
          TopicKind.author,
          works: 1,
          secsEach: 0,
          fav: false,
        ),
    ];
    await _pump(
      tester,
      repo: _repo(),
      snapshot: _snapshot(author: authors),
      height: 6000,
      navKey: 'topic_nav_author',
    );
    expect(_chipCount(tester, 'topic_album_auto:author:tail'), 0);
    final toggle = find.byKey(
      const ValueKey('topic_group_toggle_tier:long_tail'),
    );
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(_chipCount(tester, 'topic_album_auto:author:tail'), 24);
    final showMore = find.byKey(
      const ValueKey('topic_group_show_more_tier:long_tail'),
    );
    expect(showMore, findsOne);
    await tester.ensureVisible(showMore);
    await tester.pumpAndSettle();
    await tester.tap(showMore);
    await tester.pumpAndSettle();
    expect(_chipCount(tester, 'topic_album_auto:author:tail'), 48);

    final chip = find.byKey(const ValueKey('topic_album_auto:author:tail0'));
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_album_layout_menu')), findsOne);
    _expectClean(tester);
  });

  testWidgets('single long-tail section auto-expands, never blank', (
    tester,
  ) async {
    final authors = [
      for (var i = 0; i < 25; i++)
        _album(
          'auto:author:net$i',
          'Net Author $i',
          TopicKind.author,
          works: 1,
          secsEach: 0,
        ),
    ];
    await _pump(
      tester,
      repo: _repo(),
      snapshot: _snapshot(author: authors),
      navKey: 'topic_nav_author',
    );
    expect(find.byKey(const ValueKey('topic_grouped_list')), findsOne);
    expect(
      find.byKey(const ValueKey('topic_group_section_tier:long_tail')),
      findsOne,
    );
    expect(_chipCount(tester, 'topic_album_auto:author:net'), 24);
    _expectClean(tester);
  });

  testWidgets('grouped widths and scalers stay clean in both modes', (
    tester,
  ) async {
    for (final width in [200.0, 360.0, 600.0, 1100.0]) {
      for (final scaler in [1.0, 1.3]) {
        await _pump(
          tester,
          repo: _repo(),
          snapshot: _snapshot(author: _authors25()),
          width: width,
          height: 3000,
          scaler: scaler,
          navKey: 'topic_nav_author',
        );
        expect(
          find.byKey(const ValueKey('topic_grouped_list')),
          findsOne,
          reason: 'smart $width x$scaler',
        );
        // Anchor chip inside sheet expands the long tail and jumps to it even
        // when its header is far below the lazy viewport.
        await tester.tap(
          find.byKey(const ValueKey('topic_hub_anchor_sheet_button')),
        );
        await tester.pumpAndSettle();
        final anchor = find.byKey(
          const ValueKey('topic_group_anchor_tier:long_tail'),
        );
        await tester.ensureVisible(anchor);
        await tester.pumpAndSettle();
        await tester.tap(anchor);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('topic_group_toggle_tier:long_tail')),
          findsOne,
          reason: 'anchor $width x$scaler',
        );
        _expectClean(tester);

        await _pump(
          tester,
          repo: _repo(
            scope: const TopicScopeConfig(
              hubGroupingModeByNav: {
                'nav:author': TopicHubGroupingMode.sourceAndCategory,
              },
            ),
          ),
          snapshot: _snapshot(author: _authors25()),
          width: width,
          height: 3000,
          scaler: scaler,
          navKey: 'topic_nav_author',
        );
        expect(
          find.byKey(const ValueKey('topic_grouped_list')),
          findsOne,
          reason: 'source $width x$scaler',
        );
        _expectClean(tester);
      }
    }
  });

  testWidgets('pinning a long-tail album promotes it to featured at once', (
    tester,
  ) async {
    await _pump(
      tester,
      repo: _repo(),
      snapshot: _snapshot(author: _authors25()),
      height: 6000,
      navKey: 'topic_nav_author',
    );
    Future<String> anchorText(String id) async {
      await tester.tap(
        find.byKey(const ValueKey('topic_hub_anchor_sheet_button')),
      );
      await tester.pumpAndSettle();
      final value = tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(ValueKey('topic_group_anchor_$id')),
              matching: find.byType(Text),
            ),
          )
          .data!;
      Navigator.of(
        tester.element(find.byKey(ValueKey('topic_group_anchor_$id'))),
      ).pop();
      await tester.pumpAndSettle();
      return value;
    }

    expect(await anchorText('tier:long_tail'), 'Long tail · 10');

    final toggle = find.byKey(
      const ValueKey('topic_group_toggle_tier:long_tail'),
    );
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    final tail0 = find.byKey(const ValueKey('topic_album_auto:author:tail0'));
    expect(tail0, findsOne);
    await tester.ensureVisible(tail0);
    await tester.pumpAndSettle();
    await tester.longPress(tail0);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('topic_album_action_sheet')), findsOne);
    await tester.tap(find.byKey(const ValueKey('topic_action_pin')));
    await tester.pumpAndSettle();

    // Pinned tail0 leaves the long tail (10 -> 9) and renders inside
    // the featured section, above the compact header.
    expect(await anchorText('tier:long_tail'), 'Long tail · 9');
    expect(tail0, findsOne);
    final compactHeader = find.byKey(
      const ValueKey('topic_group_section_tier:compact'),
    );
    expect(
      tester.getTopLeft(tail0).dy,
      lessThan(tester.getTopLeft(compactHeader).dy),
    );
    _expectClean(tester);

    // Unpinning drops it back into the long tail.
    await tester.ensureVisible(tail0);
    await tester.pumpAndSettle();
    await tester.longPress(tail0);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('topic_action_pin')));
    await tester.pumpAndSettle();
    expect(await anchorText('tier:long_tail'), 'Long tail · 10');
    _expectClean(tester);
  });

  testWidgets('show more row wraps cleanly at 200px x1.3', (tester) async {
    final authors = [
      for (var i = 0; i < 2; i++)
        _album(
          'auto:author:feat$i',
          'Featured $i',
          TopicKind.author,
          works: 10,
          secsEach: 2000,
        ),
      for (var i = 0; i < 60; i++)
        _album(
          'auto:author:tail$i',
          'Tail $i',
          TopicKind.author,
          works: 1,
          secsEach: 0,
          fav: false,
        ),
    ];
    await _pump(
      tester,
      repo: _repo(),
      snapshot: _snapshot(author: authors),
      width: 200,
      height: 6000,
      scaler: 1.3,
      navKey: 'topic_nav_author',
    );
    expect(find.byKey(const ValueKey('topic_grouped_list')), findsOne);
    final toggle = find.byKey(
      const ValueKey('topic_group_toggle_tier:long_tail'),
    );
    expect(toggle, findsOne);
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final showMore = find.byKey(
      const ValueKey('topic_group_show_more_tier:long_tail'),
    );
    final showAll = find.byKey(
      const ValueKey('topic_group_show_all_tier:long_tail'),
    );
    await tester.ensureVisible(showMore);
    await tester.pumpAndSettle();
    expect(showMore, findsOne);
    expect(showAll, findsOne);
    expect(tester.takeException(), isNull);
    _expectClean(tester);
  });

  test('translation keys exist in all three zones exactly once', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Smart grouping',
      'Flat',
      'Featured topics',
      'Focused picks',
      'More topics',
      'Long tail',
      'Show more',
      'Other source',
    ];
    for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[zone] as Map<String, dynamic>;
      for (final k in keys) {
        expect(map.containsKey(k), isTrue, reason: '$zone $k');
      }
    }
    for (final k in keys) {
      expect('"$k":'.allMatches(raw).length, 3, reason: k);
    }
  });
}
