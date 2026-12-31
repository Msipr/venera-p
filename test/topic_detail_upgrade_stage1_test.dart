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

TopicWorkItem _w(
  int i, {
  Set<String> tags = const {},
  int? added,
  int comments = 0,
}) => TopicWorkItem(
  workKey: 'local@$i',
  memberKeys: ['local@$i'],
  title: 'Work $i',
  cover: 'cover$i.jpg',
  author: 'Alice',
  inFavorite: i.isEven,
  totalReadSeconds: i * 600,
  canonicalTags: tags,
  addedAtMs: added,
  commentCount: comments,
  lastCommentExcerpt: comments > 0 ? 'nice' : null,
);

TopicAlbum _parent() {
  final works = [
    _w(1, tags: {'japanese', 'comedy', 'romance'}, comments: 1),
    _w(2, tags: {'japanese', 'comedy'}),
    _w(3, tags: {'japanese', 'romance'}),
    _w(4, tags: {'japanese', 'school'}),
    _w(5, tags: {'japanese'}),
    _w(6, tags: {'日本漫画', 'comedy', 'romance'}),
  ];
  return TopicAlbum(
    id: 'auto:tag:japanese',
    title: 'Japanese',
    kind: TopicKind.tag,
    works: works,
    favoriteCount: 3,
    totalReadSeconds: 12600,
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

Future<void> _pump(
  WidgetTester tester, {
  required TopicRepository repo,
  TopicAlbum? album,
  double width = 360,
  double scaler = 1,
}) async {
  final a = album ?? _parent();
  tester.view.physicalSize = Size(width, 1600);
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

void _expectClean(WidgetTester tester, {String? reason}) {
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('config fields json, legacy and invalid fallback', () {
    const scope = TopicScopeConfig(
      albumWorkCardTargetWidth: 120,
      albumHeaderBannerSize: TopicHubCardSize.large,
      albumTagGroupMultiAssign: true,
      albumGroupAsSubtopics: true,
      albumSubgroupCardStyle: TopicHubCardStyle.verticalSliceStrip,
    );
    final restored = TopicScopeConfig.fromJson(scope.toJson());
    expect(restored.albumWorkCardTargetWidth, 120);
    expect(restored.albumHeaderBannerSize, TopicHubCardSize.large);
    expect(restored.albumTagGroupMultiAssign, isTrue);
    expect(restored.albumGroupAsSubtopics, isTrue);
    expect(
      restored.albumSubgroupCardStyle,
      TopicHubCardStyle.verticalSliceStrip,
    );
    final legacy = TopicScopeConfig.fromJson({});
    expect(legacy.albumWorkCardTargetWidth, isNull);
    expect(legacy.albumHeaderBannerSize, isNull);
    expect(legacy.albumTagGroupMultiAssign, isFalse);
    expect(legacy.albumGroupAsSubtopics, isFalse);
    expect(legacy.albumSubgroupCardStyle, TopicHubCardStyle.auto);
    final invalid = TopicScopeConfig.fromJson({
      'albumWorkCardTargetWidth': 999,
      'albumHeaderBannerSize': 'bogus',
      'albumSubgroupCardStyle': 'overlayPoster',
      'albumWorkGroupBy': 'tag',
      'albumWorkDefaultSort': 'addedTime',
    });
    expect(invalid.albumWorkCardTargetWidth, 240);
    expect(invalid.albumHeaderBannerSize, isNull);
    expect(invalid.albumSubgroupCardStyle, TopicHubCardStyle.auto);
    expect(invalid.albumWorkGroupBy, TopicAlbumGroupBy.tag);
    expect(invalid.albumWorkDefaultSort, TopicAlbumSort.addedTime);
    expect(
      scope.copyWith(albumWorkCardTargetWidth: null).albumWorkCardTargetWidth,
      isNull,
    );
    expect(
      scope.copyWith(albumHeaderBannerSize: null).albumHeaderBannerSize,
      isNull,
    );
  });

  test('target width columns and banner size resolve independently', () {
    expect(
      resolveAlbumWorkColumns(
        style: TopicHubCardStyle.grid,
        size: TopicHubCardSize.standard,
        width: 600,
      ),
      3,
    );
    expect(
      resolveAlbumWorkColumns(
        style: TopicHubCardStyle.grid,
        size: TopicHubCardSize.standard,
        width: 600,
        targetCardWidth: 96,
      ),
      5,
    );
    expect(
      resolveAlbumWorkColumns(
        style: TopicHubCardStyle.overlayPoster,
        size: TopicHubCardSize.standard,
        width: 360,
        targetCardWidth: 240,
      ),
      1,
    );
    final album = _parent();
    final a = resolveAlbumWorkViewDefaults(
      const TopicScopeConfig(
        albumWorkCardTargetWidth: 96,
        albumHeaderBannerSize: TopicHubCardSize.compact,
      ),
      album,
    );
    final b = resolveAlbumWorkViewDefaults(
      const TopicScopeConfig(
        albumWorkCardTargetWidth: 192,
        albumHeaderBannerSize: TopicHubCardSize.compact,
      ),
      album,
    );
    expect(a.workCardTargetWidth, 96);
    expect(b.workCardTargetWidth, 192);
    expect(a.headerBannerSize, b.headerBannerSize);
    expect(
      resolveTopicAlbumBannerHeight(size: a.headerBannerSize!, width: 576),
      resolveTopicAlbumBannerHeight(size: b.headerBannerSize!, width: 576),
    );
  });

  test('tag grouping strips parent, scheme A exact-once, B sinks repeats', () {
    final album = _parent();
    final a = groupTopicAlbumWorks(
      album.works,
      TopicAlbumGroupBy.tag,
      nowMs: 0,
      parentAlbum: album,
      tagDictionary: _dict,
    );
    expect(a.map((g) => g.id), [
      'tag:搞笑',
      'tag:爱情',
      'tag:__only_self__',
      'tag:__other_tags__',
    ]);
    final flatA = [for (final g in a) ...g.works];
    expect(flatA.length, album.works.length);
    expect(flatA.map((w) => w.workKey).toSet().length, album.works.length);
    expect(a.first.works.map((w) => w.workKey), [
      'local@1',
      'local@2',
      'local@6',
    ]);
    expect(a[1].works.map((w) => w.workKey), ['local@3']);

    final b = groupTopicAlbumWorks(
      album.works,
      TopicAlbumGroupBy.tag,
      nowMs: 0,
      parentAlbum: album,
      tagDictionary: _dict,
      tagMultiAssign: true,
    );
    final romance = b.firstWhere((g) => g.id == 'tag:爱情');
    expect(romance.primaryCount, 1);
    expect(romance.works.map((w) => w.workKey), [
      'local@3',
      'local@1',
      'local@6',
    ]);
    final subgroup = buildSubgroupTopicAlbum(
      parent: album,
      group: romance,
      groupBy: TopicAlbumGroupBy.tag,
      title: '爱情',
    );
    expect(subgroup.id, 'subgroup:auto:tag:japanese:tag:tag:爱情');
    expect(subgroup.workCount, 3);
  });

  test('added time sort and six buckets', () {
    const now = 1000000000000;
    const day = 86400000;
    final works = [
      _w(1, added: now - 7 * day),
      _w(2, added: now - 8 * day),
      _w(3, added: now - 31 * day),
      _w(4, added: now - 91 * day),
      _w(5, added: now - 366 * day),
      _w(6),
      _w(7, added: 0),
    ];
    expect(
      sortTopicAlbumWorks(
        works,
        TopicAlbumSort.addedTime,
        nowMs: now,
      ).map((w) => w.workKey),
      [
        'local@1',
        'local@2',
        'local@3',
        'local@4',
        'local@5',
        'local@6',
        'local@7',
      ],
    );
    final groups = groupTopicAlbumWorks(
      works,
      TopicAlbumGroupBy.addedTime,
      nowMs: now,
    );
    expect(groups.map((g) => g.id), [
      'added:7d',
      'added:30d',
      'added:90d',
      'added:year',
      'added:earlier',
      'added:unknown',
    ]);
    expect(groups.last.works.length, 2);
  });

  testWidgets('subgroup cards, style switch and subpage divider', (
    tester,
  ) async {
    var saves = 0;
    final repo = _repo(
      const TopicScopeConfig(
        albumAutoAdaptByTopic: false,
        albumWorkGroupBy: TopicAlbumGroupBy.tag,
        albumGroupAsSubtopics: true,
        albumTagGroupMultiAssign: true,
      ),
      onSave: () => saves++,
    );
    await _pump(tester, repo: repo);
    expect(
      find.byKey(const ValueKey('topic_subgroup_card_tag:搞笑')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topic_subgroup_card_tag:爱情')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('topic_subgroup_card_tag:__only_self__')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('topic_album_filter_sheet_button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_album_subgroup_style_button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(
        const ValueKey('topic_album_subgroup_style_verticalSliceStrip'),
      ),
    );
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(
      repo.loadScope().albumSubgroupCardStyle,
      TopicHubCardStyle.verticalSliceStrip,
    );
    final romance = find.byKey(const ValueKey('topic_subgroup_card_tag:爱情'));
    await tester.ensureVisible(romance);
    await tester.pumpAndSettle();
    await tester.tap(romance);
    await tester.pumpAndSettle();
    expect(find.text('日本漫画 · 爱情'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('topic_subgroup_repeat_divider_subgroup')),
      findsOneWidget,
    );
    final primaryDy = tester
        .getTopLeft(find.byKey(const ValueKey('topic_work_local@3')))
        .dy;
    final dividerDy = tester
        .getTopLeft(
          find.byKey(const ValueKey('topic_subgroup_repeat_divider_subgroup')),
        )
        .dy;
    final repeatDy = tester
        .getTopLeft(find.byKey(const ValueKey('topic_work_local@1')))
        .dy;
    expect(primaryDy < dividerDy, isTrue);
    expect(dividerDy < repeatDy, isTrue);
    expect(find.byKey(const ValueKey('topic_album_follow_rail')), findsNothing);
    expect(
      find.byKey(const ValueKey('topic_album_comments_card')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('topic_album_manage')), findsNothing);
    expect(
      find.byKey(const ValueKey('topic_album_overflow_menu')),
      findsNothing,
    );
    _expectClean(tester);
  });

  testWidgets('header height ignores card width, follows banner size', (
    tester,
  ) async {
    TopicScopeConfig scope(double width, TopicHubCardSize banner) =>
        TopicScopeConfig(
          albumAutoAdaptByTopic: false,
          albumShowHeaderBanner: true,
          albumHeaderStyle: TopicAlbumHeaderStyle.slanted,
          albumWorkCardTargetWidth: width,
          albumHeaderBannerSize: banner,
        );
    await _pump(
      tester,
      repo: _repo(scope(96, TopicHubCardSize.compact)),
      width: 600,
    );
    final banner = find.byKey(const ValueKey('topic_album_header_banner'));
    expect(banner, findsOneWidget);
    final h1 = tester.getSize(banner).height;
    await _pump(
      tester,
      repo: _repo(scope(192, TopicHubCardSize.compact)),
      width: 600,
    );
    expect(tester.getSize(banner).height, closeTo(h1, 0.01));
    await _pump(
      tester,
      repo: _repo(scope(192, TopicHubCardSize.large)),
      width: 600,
    );
    expect(tester.getSize(banner).height, greaterThan(h1));
    _expectClean(tester);
  });

  testWidgets('inline and card modes clean across width matrix', (
    tester,
  ) async {
    for (final asSubtopics in [false, true]) {
      for (final width in [200.0, 360.0, 600.0, 1100.0]) {
        for (final scaler in [1.0, 1.3]) {
          await _pump(
            tester,
            repo: _repo(
              TopicScopeConfig(
                albumAutoAdaptByTopic: false,
                albumWorkGroupBy: TopicAlbumGroupBy.tag,
                albumGroupAsSubtopics: asSubtopics,
                albumTagGroupMultiAssign: true,
              ),
            ),
            width: width,
            scaler: scaler,
          );
          _expectClean(tester, reason: '$asSubtopics $width $scaler');
        }
      }
    }
  });

  test('translation keys in three zones', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final data = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Comic card size',
      'Card width does not affect the header banner',
      'Header banner height',
      'By subtag',
      'By added time',
      'Added time',
      'Only this topic tag',
      'Other tags',
      'Shown in earlier groups',
      'Inline list',
      'Subtopic cards',
      'Single primary tag',
      'Multi-tag with repeats last',
      'Subgroup card style',
      'Last 90 days',
      'Last year',
      'Unknown added time',
    ];
    for (final key in keys) {
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
      for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
        expect((data[zone] as Map).containsKey(key), isTrue, reason: key);
      }
    }
  });
}
