import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

const _dict = {
  'japanese': '日本漫画',
  'comedy': '搞笑',
  'romance': '爱情',
  'school': '校园',
};

TopicWorkItem _w(int i, Set<String> tags) => TopicWorkItem(
  workKey: 'local@$i',
  memberKeys: ['local@$i'],
  title: 'Work $i',
  cover: 'cover$i.jpg',
  author: 'Alice',
  inFavorite: i.isEven,
  totalReadSeconds: i * 600,
  canonicalTags: tags,
);

TopicAlbum _parent() {
  final works = [
    _w(1, {'japanese', 'comedy', 'romance'}),
    _w(2, {'japanese', 'comedy'}),
    _w(3, {'japanese', 'romance'}),
    _w(4, {'japanese', 'school'}),
    _w(5, {'japanese'}),
    _w(6, {'日本漫画', 'comedy', 'romance'}),
    _w(7, {'japanese', 'school'}),
    _w(8, {'japanese', 'school', 'romance'}),
  ];
  return TopicAlbum(
    id: 'auto:tag:japanese',
    title: 'Japanese',
    kind: TopicKind.tag,
    works: works,
    favoriteCount: 4,
    totalReadSeconds: 21600,
  );
}

TopicSnapshot _snapshot(TopicAlbum album) => (
  works: album.works,
  autoAlbums: [album],
  smartAlbums: const <TopicAlbum>[],
  customAlbums: const <TopicAlbum>[],
  knownKeys: const <String>{},
  aliasLookup: const <String, String>{},
  candidates: const <TopicCandidateComic>[],
);

TopicRepository _repo(TopicScopeConfig scope, {void Function()? onSave}) =>
    TopicRepository(
      settings: {topicScopeConfigPrefsKey: scope.toJson()},
      onSave: onSave,
    );

String _key(String groupId) => topicAlbumSubgroupStyleKey(
  'auto:tag:japanese',
  TopicAlbumGroupBy.tag,
  groupId,
);

Future<void> _pump(
  WidgetTester tester, {
  required TopicRepository repo,
  double width = 360,
  double scaler = 1,
}) async {
  final a = _parent();
  tester.view.physicalSize = Size(width, 1800);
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
        initialSnapshot: _snapshot(a),
        initialAlbumId: a.id,
        onOpenComic: (_) {},
        tagTranslationOverrides: _dict,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _clean(WidgetTester tester, {String? reason}) {
  final e = tester.takeException();
  if (e is FlutterError) expect(e, isNull, reason: reason);
  final blur =
      'Backdrop'
      'Filter';
  expect(
    find.byWidgetPredicate((w) => w.runtimeType.toString() == blur),
    findsNothing,
  );
}

TopicScopeConfig _subScope({
  TopicSubgroupStyleTrigger trigger = TopicSubgroupStyleTrigger.both,
  Map<String, TopicHubCardStyle> byKey = const {},
  Map<String, TopicHubCardStyle> inline = const {},
  bool asSubtopics = true,
  Map<String, TopicAlbumViewOverride> viewById = const {},
}) => TopicScopeConfig(
  albumAutoAdaptByTopic: false,
  albumWorkGroupBy: TopicAlbumGroupBy.tag,
  albumGroupAsSubtopics: asSubtopics,
  albumTagGroupMultiAssign: true,
  albumSubgroupStyleTrigger: trigger,
  albumSubgroupCardStyleByKey: byKey,
  albumInlineGroupWorkStyleByKey: inline,
  albumViewById: viewById,
);

Future<void> _tapKey(WidgetTester tester, String key) async {
  final f = find.byKey(ValueKey(key));
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('trigger and per-group maps json, legacy, dirty cleaning', () {
    final scope = _subScope(
      trigger: TopicSubgroupStyleTrigger.longPressOnly,
      byKey: {_key('tag:搞笑'): TopicHubCardStyle.verticalSliceStrip},
      inline: {_key('tag:爱情'): TopicHubCardStyle.compactList},
    );
    final restored = TopicScopeConfig.fromJson(scope.toJson());
    expect(
      restored.albumSubgroupStyleTrigger,
      TopicSubgroupStyleTrigger.longPressOnly,
    );
    expect(
      restored.albumSubgroupCardStyleByKey[_key('tag:搞笑')],
      TopicHubCardStyle.verticalSliceStrip,
    );
    expect(
      restored.albumInlineGroupWorkStyleByKey[_key('tag:爱情')],
      TopicHubCardStyle.compactList,
    );
    final legacy = TopicScopeConfig.fromJson({});
    expect(legacy.albumSubgroupStyleTrigger, TopicSubgroupStyleTrigger.both);
    expect(legacy.albumSubgroupCardStyleByKey, isEmpty);
    expect(legacy.albumInlineGroupWorkStyleByKey, isEmpty);
    final dirty = TopicScopeConfig.fromJson({
      'albumSubgroupStyleTrigger': 'bogus',
      'albumSubgroupCardStyleByKey': {
        '  k1 ': 'overlayPoster',
        '': 'grid',
        'k2': 'nope',
        'k3': 'grid',
      },
      'albumInlineGroupWorkStyleByKey': {
        ' k1': 'bannerStrip',
        'k2': 'compactList',
        'k3': 42,
      },
    });
    expect(dirty.albumSubgroupStyleTrigger, TopicSubgroupStyleTrigger.both);
    expect(dirty.albumSubgroupCardStyleByKey, {
      'k1': TopicHubCardStyle.auto,
      'k3': TopicHubCardStyle.grid,
    });
    // bannerStrip is not a legal work style: sanitizes to grid.
    expect(dirty.albumInlineGroupWorkStyleByKey, {
      'k1': TopicHubCardStyle.grid,
      'k2': TopicHubCardStyle.compactList,
    });
    expect(
      topicAlbumSubgroupStyleKey('a', TopicAlbumGroupBy.tag, 'tag:x'),
      'a|tag|tag:x',
    );
    expect(
      TopicSubgroupStyleTrigger.fromString(null),
      TopicSubgroupStyleTrigger.both,
    );
    expect(TopicSubgroupStyleTrigger.buttonOnly.toValue(), 'buttonOnly');
  });

  testWidgets('per-card mixed styles, write discipline, follow default', (
    tester,
  ) async {
    var saves = 0;
    final repo = _repo(_subScope(), onSave: () => saves++);
    await _pump(tester, repo: repo);
    // Comedy -> vertical slices via its own button.
    await _tapKey(tester, 'topic_subgroup_card_style_btn_tag:搞笑');
    expect(
      find.byKey(const ValueKey('topic_album_subgroup_single_style_sheet')),
      findsOneWidget,
    );
    await _tapKey(tester, 'topic_album_subgroup_style_opt_verticalSliceStrip');
    expect(saves, 1);
    expect(
      repo.loadScope().albumSubgroupCardStyleByKey[_key('tag:comedy')],
      TopicHubCardStyle.verticalSliceStrip,
    );
    // School -> grid, romance -> compact list.
    await _tapKey(tester, 'topic_subgroup_card_style_btn_tag:校园');
    await _tapKey(tester, 'topic_album_subgroup_style_opt_grid');
    await _tapKey(tester, 'topic_subgroup_card_style_btn_tag:爱情');
    await _tapKey(tester, 'topic_album_subgroup_style_opt_compactList');
    expect(saves, 3);
    final scope = repo.loadScope();
    expect(
      scope.albumSubgroupCardStyleByKey[_key('tag:school')],
      TopicHubCardStyle.grid,
    );
    expect(
      scope.albumSubgroupCardStyleByKey[_key('tag:romance')],
      TopicHubCardStyle.compactList,
    );
    // Re-selecting the same style writes zero.
    await _tapKey(tester, 'topic_subgroup_card_style_btn_tag:爱情');
    await _tapKey(tester, 'topic_album_subgroup_style_opt_compactList');
    expect(saves, 3);
    // Follow default removes the key, exactly one write.
    await _tapKey(tester, 'topic_subgroup_card_style_btn_tag:爱情');
    await _tapKey(tester, 'topic_album_subgroup_style_opt_default');
    expect(saves, 4);
    expect(
      repo.loadScope().albumSubgroupCardStyleByKey,
      isNot(contains(_key('tag:romance'))),
    );
    // Follow default again: zero writes.
    await _tapKey(tester, 'topic_subgroup_card_style_btn_tag:爱情');
    await _tapKey(tester, 'topic_album_subgroup_style_opt_default');
    expect(saves, 4);
    _clean(tester);
  });

  testWidgets('trigger three states and in-sheet switching', (tester) async {
    var saves = 0;
    final repo = _repo(_subScope(), onSave: () => saves++);
    await _pump(tester, repo: repo);
    expect(
      find.byKey(const ValueKey('topic_subgroup_card_style_btn_tag:搞笑')),
      findsOneWidget,
    );
    // both: long press opens.
    await tester.longPress(
      find.byKey(const ValueKey('topic_subgroup_card_tag:搞笑')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_album_subgroup_single_style_sheet')),
      findsOneWidget,
    );
    // Switch to buttonOnly inside the sheet: one write.
    await _tapKey(tester, 'topic_subgroup_style_trigger_buttonOnly');
    expect(saves, 1);
    expect(
      repo.loadScope().albumSubgroupStyleTrigger,
      TopicSubgroupStyleTrigger.buttonOnly,
    );
    // Re-select same trigger: zero writes.
    await _tapKey(tester, 'topic_subgroup_style_trigger_buttonOnly');
    expect(saves, 1);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    // buttonOnly: button present, long press does not open.
    expect(
      find.byKey(const ValueKey('topic_subgroup_card_style_btn_tag:搞笑')),
      findsOneWidget,
    );
    await tester.longPress(
      find.byKey(const ValueKey('topic_subgroup_card_tag:搞笑')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_album_subgroup_single_style_sheet')),
      findsNothing,
    );
    // Switch to longPressOnly via the button sheet.
    await _tapKey(tester, 'topic_subgroup_card_style_btn_tag:搞笑');
    await _tapKey(tester, 'topic_subgroup_style_trigger_longPressOnly');
    expect(saves, 2);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_subgroup_card_style_btn_tag:搞笑')),
      findsNothing,
    );
    // longPressOnly: long press still opens, switch back to both.
    await tester.longPress(
      find.byKey(const ValueKey('topic_subgroup_card_tag:搞笑')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_album_subgroup_single_style_sheet')),
      findsOneWidget,
    );
    await _tapKey(tester, 'topic_subgroup_style_trigger_both');
    expect(saves, 3);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_subgroup_card_style_btn_tag:搞笑')),
      findsOneWidget,
    );
    _clean(tester);
  });

  testWidgets('inline per-group work styles independent', (tester) async {
    var saves = 0;
    final repo = _repo(_subScope(asSubtopics: false), onSave: () => saves++);
    await _pump(tester, repo: repo);
    expect(
      find.byKey(const ValueKey('topic_album_inline_group_style_tag:搞笑')),
      findsOneWidget,
    );
    await _tapKey(tester, 'topic_album_inline_group_style_tag:搞笑');
    expect(
      find.byKey(const ValueKey('topic_album_inline_group_style_sheet')),
      findsOneWidget,
    );
    await _tapKey(tester, 'topic_album_inline_style_opt_compactList');
    expect(saves, 1);
    expect(
      repo.loadScope().albumInlineGroupWorkStyleByKey[_key('tag:comedy')],
      TopicHubCardStyle.compactList,
    );
    expect(
      repo.loadScope().albumInlineGroupWorkStyleByKey,
      isNot(contains(_key('tag:romance'))),
    );
    // Same select zero, follow default one, again zero.
    await _tapKey(tester, 'topic_album_inline_group_style_tag:搞笑');
    await _tapKey(tester, 'topic_album_inline_style_opt_compactList');
    expect(saves, 1);
    await _tapKey(tester, 'topic_album_inline_group_style_tag:搞笑');
    await _tapKey(tester, 'topic_album_inline_style_opt_default');
    expect(saves, 2);
    expect(repo.loadScope().albumInlineGroupWorkStyleByKey, isEmpty);
    _clean(tester);
  });

  testWidgets('subtitle cleaned: no parent tag, duration once', (tester) async {
    final repo = _repo(_subScope());
    await _pump(tester, repo: repo);
    final card = find.byKey(const ValueKey('topic_subgroup_card_tag:搞笑'));
    expect(card, findsOneWidget);
    final texts = tester
        .widgetList<Text>(
          find.descendant(of: card, matching: find.byType(Text)),
        )
        .map((t) => t.data ?? '')
        .join(' | ');
    expect(texts, isNot(contains('日本漫画')));
    expect(texts, isNot(contains('Japanese')));
    // Comedy works 1,2,6 => 600+1200+3600=5400s => 1 小时 30 分钟, once.
    expect('1 小时 30 分钟'.allMatches(texts).length, 1, reason: texts);
    _clean(tester);
  });

  testWidgets('subgroup override survives reopen, dialog hides dead fields', (
    tester,
  ) async {
    var saves = 0;
    final repo = _repo(_subScope(), onSave: () => saves++);
    await _pump(tester, repo: repo);
    final romance = find.byKey(const ValueKey('topic_subgroup_card_tag:爱情'));
    await tester.ensureVisible(romance);
    await tester.pumpAndSettle();
    await tester.tap(romance);
    await tester.pumpAndSettle();
    expect(find.text('日本漫画 · 爱情'), findsOneWidget);
    await _tapKey(tester, 'topic_album_layout_menu');
    // Dead controls hidden in subgroup view.
    expect(
      find.byKey(const ValueKey('topic_work_show_header_banner')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('topic_work_show_stats_panel')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('topic_work_group_tag')), findsNothing);
    expect(
      find.byKey(const ValueKey('topic_work_header_style_auto')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('topic_work_stats_style_auto')),
      findsNothing,
    );
    // This-topic scope, compact list, close => exactly one write.
    await _tapKey(tester, 'topic_work_scope_current');
    await _tapKey(tester, 'topic_work_style_compact');
    await _tapKey(tester, 'topic_work_layout_done');
    expect(saves, 1);
    final override = repo
        .loadScope()
        .albumViewById['subgroup:auto:tag:japanese:tag:tag:爱情'];
    expect(override, isNotNull);
    expect(override!.style, TopicHubCardStyle.compactList);
    expect(override.showHeaderBanner, isNull);
    expect(override.showStatsPanel, isNull);
    expect(override.groupBy, isNull);
    expect(override.headerStyle, isNull);
    expect(override.statsStyle, isNull);
    // Back and reopen: compact style read back (narrow rows), not
    // overwritten by the parent page grid style.
    await tester.pageBack();
    await tester.pumpAndSettle();
    final romance2 = find.byKey(const ValueKey('topic_subgroup_card_tag:爱情'));
    await tester.ensureVisible(romance2);
    await tester.pumpAndSettle();
    await tester.tap(romance2);
    await tester.pumpAndSettle();
    expect(find.text('日本漫画 · 爱情'), findsOneWidget);
    final w3 = tester.getSize(find.byKey(const ValueKey('topic_work_local@3')));
    // Compact list row spans the inner width at 360.
    expect(w3.width, greaterThan(300));
    expect(w3.height, lessThan(120));
    _clean(tester);
  });

  testWidgets('mixed modes clean across width matrix', (tester) async {
    final byKey = {
      _key('tag:搞笑'): TopicHubCardStyle.verticalSliceStrip,
      _key('tag:校园'): TopicHubCardStyle.grid,
      _key('tag:爱情'): TopicHubCardStyle.compactList,
    };
    final inline = {_key('tag:搞笑'): TopicHubCardStyle.compactList};
    for (final asSubtopics in [true, false]) {
      for (final width in [200.0, 360.0, 600.0, 1100.0]) {
        for (final scaler in [1.0, 1.3]) {
          await _pump(
            tester,
            repo: _repo(
              _subScope(byKey: byKey, inline: inline, asSubtopics: asSubtopics),
            ),
            width: width,
            scaler: scaler,
          );
          _clean(tester, reason: '$asSubtopics $width $scaler');
        }
      }
    }
  });

  test('translation keys in three zones exactly once as keys', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final data = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Subgroup style trigger',
      'Button + long press',
      'Button only',
      'Long press only',
      'Group work style',
    ];
    for (final k in keys) {
      expect('"$k":'.allMatches(raw).length, 3, reason: k);
      for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
        expect((data[zone] as Map).containsKey(k), isTrue, reason: '$zone $k');
      }
    }
  });
}
