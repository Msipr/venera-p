import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

final int _baseMs = DateTime(2026, 12, 20, 12).millisecondsSinceEpoch;
const int _dayMs = 86400000;

TopicWorkItem _work(
  int i, {
  String? key,
  String? title,
  String? author,
  int readSeconds = 300,
  bool favorite = false,
  int? lastReadAtMs,
}) {
  final k = key ?? 'local@$i';
  return TopicWorkItem(
    workKey: k,
    memberKeys: [k],
    title: title ?? 'Work ${i.toString().padLeft(3, '0')}',
    cover: '',
    author: author ?? 'Author ${i % 5}',
    inFavorite: favorite,
    inHistory: readSeconds > 0,
    readProgress: readSeconds > 0
        ? TopicReadProgress.reading
        : TopicReadProgress.unread,
    totalReadSeconds: readSeconds,
    lastReadAtMs: lastReadAtMs ?? (readSeconds > 0 ? _baseMs - i * 60000 : null),
  );
}

TopicAlbum _album(
  String id,
  String title, {
  required TopicKind kind,
  required List<TopicWorkItem> works,
}) => TopicAlbum(
  id: id,
  title: title,
  kind: kind,
  works: works,
  favoriteCount: works.where((w) => w.inFavorite).length,
  inProgressCount: works.where(isTopicWorkInProgress).length,
  totalReadSeconds: works.fold<int>(0, (s, w) => s + w.totalReadSeconds),
  lastActivityMs: works.fold<int?>(
    null,
    (prev, w) => w.lastReadAtMs == null
        ? prev
        : (prev == null || w.lastReadAtMs! > prev ? w.lastReadAtMs : prev),
  ),
);

TopicRepository _makeRepo(
  Map<String, dynamic> settings, {
  TopicScopeConfig initialScope = const TopicScopeConfig(),
}) {
  settings[topicScopeConfigPrefsKey] = initialScope.toJson();
  return TopicRepository(settings: settings, onSave: () {});
}

TopicSnapshot _snapshotOf(List<TopicAlbum> albums) => (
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
  knownKeys: {for (final a in albums) for (final w in a.works) w.workKey},
  aliasLookup: const <String, String>{},
  candidates: const <TopicCandidateComic>[],
);

Future<void> _pumpDetail(
  WidgetTester tester, {
  required TopicRepository repo,
  required TopicAlbum album,
  double width = 390,
  double height = 900,
  double scaler = 1.0,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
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
        initialSnapshot: _snapshotOf([album]),
        initialAlbumId: album.id,
        onOpenComic: (_) {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpHub(
  WidgetTester tester, {
  required TopicRepository repo,
  required TopicSnapshot snapshot,
  required List<({String sourceKey, String parent, List<TopicAlbum> albums})>
  groups,
  double width = 390,
  double height = 960,
  double scaler = 1.0,
  String navKey = 'topic_nav_tag',
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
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
        sourceParentGroupsOverride: groups,
        onOpenComic: (_) async {},
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(ValueKey(navKey)));
  await tester.tap(find.byKey(ValueKey(navKey)));
  await tester.pumpAndSettle();
}

Future<void> _openLevelMergeDialog(WidgetTester tester) async {
  final btn = find.byKey(const ValueKey('topic_hub_merge_manage_button'));
  if (btn.evaluate().isEmpty) {
    await tester.tap(
      find.byKey(const ValueKey('topic_hub_controls_expand_toggle')),
    );
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(btn);
  await tester.tap(btn);
  await tester.pumpAndSettle();
}

({
  TopicSnapshot snapshot,
  List<({String sourceKey, String parent, List<TopicAlbum> albums})> groups,
})
_buildTagAndAuthorFixture() {
  final t1 = _album(
    'auto:tag:srcA:female:t1',
    'Tag One',
    kind: TopicKind.tag,
    works: [
      _work(1, key: 'srcA@t1_a', title: 'Tag One A', lastReadAtMs: _baseMs - _dayMs),
      _work(2, key: 'srcA@t1_b', title: 'Tag One B'),
    ],
  );
  final t2 = _album(
    'auto:tag:srcA:female:t2',
    'Tag Two',
    kind: TopicKind.tag,
    works: [
      _work(3, key: 'srcA@t2_a', title: 'Tag Two A'),
      _work(4, key: 'srcA@t2_b', title: 'Tag Two B'),
    ],
  );
  final au1 = _album(
    'auto:author:srcA:auth1',
    'Author One',
    kind: TopicKind.author,
    works: [
      _work(5, key: 'srcA@a1_a', title: 'Author One A'),
      _work(6, key: 'srcA@a1_b', title: 'Author One B'),
    ],
  );
  final au2 = _album(
    'auto:author:srcA:auth2',
    'Author Two',
    kind: TopicKind.author,
    works: [
      _work(7, key: 'srcA@a2_a', title: 'Author Two A'),
      _work(8, key: 'srcA@a2_b', title: 'Author Two B'),
    ],
  );
  return (
    snapshot: _snapshotOf([t1, t2, au1, au2]),
    groups: [
      (sourceKey: 'srcA', parent: 'female', albums: [t1, t2]),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    final raw =
        jsonDecode(File('assets/translation.json').readAsStringSync())
            as Map<String, dynamic>;
    AppTranslation.translations = {
      for (final e in raw.entries)
        e.key: (e.value as Map<String, dynamic>).map(
          (k, v) => MapEntry(k, v.toString()),
        ),
    };
  });

  group('topicAutoMergeByNav engine', () {
    test('JSON round-trip, invalid key filtering, and precedence', () {
      const defaults = TopicScopeConfig();
      expect(defaults.topicAutoMergeByNav, isEmpty);
      expect(defaults.toJson().containsKey('topicAutoMergeByNav'), isFalse);

      final parsedInvalid = TopicScopeConfig.fromJson({
        'topicAutoMerge': {'enabled': true, 'maxMembersPerMerge': 3},
        'topicAutoMergeByNav': {
          'nav:tag': {'enabled': false, 'maxSourceWorkCount': 4},
          'nav:smart': {'enabled': true},
          'nav:discover': {'enabled': true},
          'invalid': {'enabled': true},
          'nav:author': 'not-a-map',
        },
      });
      expect(parsedInvalid.topicAutoMergeByNav.keys, ['nav:tag']);
      // Explicit disabled override must be preserved even though global is enabled.
      expect(resolveTopicAutoMergeConfig(parsedInvalid, 'nav:tag').enabled, isFalse);
      expect(
        resolveTopicAutoMergeConfig(parsedInvalid, 'nav:tag').maxSourceWorkCount,
        4,
      );
      // Fallback to global when nav override is absent.
      expect(
        resolveTopicAutoMergeConfig(parsedInvalid, 'nav:author').enabled,
        isTrue,
      );
      expect(
        resolveTopicAutoMergeConfig(parsedInvalid, 'nav:author').maxMembersPerMerge,
        3,
      );
      expect(
        resolveTopicAutoMergeConfig(parsedInvalid, 'nav:custom').enabled,
        isTrue,
      );

      final copied = parsedInvalid.copyWith(
        topicAutoMergeByNav: {
          'nav:custom': const TopicAutoMergeConfig(
            enabled: true,
            targetMaxWorks: 80,
          ),
          'nav:smart': const TopicAutoMergeConfig(enabled: true),
        },
      );
      expect(copied.topicAutoMergeByNav.keys, ['nav:custom']);
      final encoded = copied.toJson();
      expect(encoded.containsKey('topicAutoMergeByNav'), isTrue);
      final roundTripped = TopicScopeConfig.fromJson(encoded);
      expect(
        roundTripped.topicAutoMergeByNav['nav:custom'],
        const TopicAutoMergeConfig(enabled: true, targetMaxWorks: 80),
      );
    });
  });

  group('detail page auto-load without manual +60 tap', () {
    testWidgets('180 works auto-load to last item on scroll without tapping Load more', (
      tester,
    ) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final works = [
        for (var i = 0; i < 180; i++)
          _work(
            i,
            title: 'Seq ${i.toString().padLeft(3, '0')}',
            readSeconds: 600,
          ),
      ];
      final album = _album('custom:big180', 'Big 180', kind: TopicKind.custom, works: works);
      final repo = _makeRepo(
        <String, dynamic>{},
        initialScope: const TopicScopeConfig(
          albumWorkCardStyle: TopicHubCardStyle.compactList,
          albumViewById: {
            'custom:big180': TopicAlbumViewOverride(
              perspective: TopicAlbumPerspective.all,
              groupBy: TopicAlbumGroupBy.none,
              sort: TopicAlbumSort.title,
            ),
          },
        ),
      );

      await _pumpDetail(tester, repo: repo, album: album, width: 390, height: 844);

      final scrollable = find.byType(Scrollable).last;
      final state = tester.state<ScrollableState>(scrollable);
      for (var step = 0; step < 12; step++) {
        state.position.jumpTo(state.position.maxScrollExtent);
        await tester.pumpAndSettle();
        if (find.byKey(const ValueKey('topic_work_local@179')).evaluate().isNotEmpty) {
          break;
        }
      }
      expect(find.byKey(const ValueKey('topic_work_local@179')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic_album_load_more')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('nameAz renders all A-Z groups un-truncated and index capsule Z jumps to Z group', (
      tester,
    ) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final works = <TopicWorkItem>[];
      var idx = 0;
      for (var code = 65; code <= 90; code++) {
        final letter = String.fromCharCode(code);
        for (var j = 0; j < 7; j++) {
          works.add(
            _work(
              idx++,
              key: 'local@${letter}_$j',
              title: '$letter Comic $j',
              readSeconds: 300,
            ),
          );
        }
      }
      // 26 * 7 = 182 works (> 180)
      final album = _album('custom:az182', 'AZ 182', kind: TopicKind.custom, works: works);
      final repo = _makeRepo(
        <String, dynamic>{},
        initialScope: const TopicScopeConfig(
          albumAutoAdaptByTopic: false,
          albumWorkCardStyle: TopicHubCardStyle.compactList,
          albumViewById: {
            'custom:az182': TopicAlbumViewOverride(
              perspective: TopicAlbumPerspective.all,
              groupBy: TopicAlbumGroupBy.nameAz,
              sort: TopicAlbumSort.title,
            ),
          },
        ),
      );

      await _pumpDetail(tester, repo: repo, album: album, width: 390, height: 844);

      expect(find.byKey(const ValueKey('topic_album_group_index_bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('topic_album_load_more')), findsNothing);

      final chipZ = find.byKey(const ValueKey('topic_album_index_chip_az:Z'));
      await tester.ensureVisible(chipZ);
      await tester.pumpAndSettle();
      await tester.tap(chipZ);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('topic_work_local@Z_0')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Hub auto-merge per-nav isolation UI', () {
    testWidgets('enabling auto-merge on tag tab does not affect author tab; global applies to both', (
      tester,
    ) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final settings = <String, dynamic>{};
      final repo = _makeRepo(
        settings,
        initialScope: const TopicScopeConfig(
          hubGroupingMode: TopicHubGroupingMode.none,
          hubCardStyle: TopicHubCardStyle.grid,
        ),
      );
      final fx = _buildTagAndAuthorFixture();
      await _pumpHub(tester, repo: repo, snapshot: fx.snapshot, groups: fx.groups);

      await _openLevelMergeDialog(tester);
      // Defaults to "Current tab" chip selected.
      final currentChip = tester.widget<ChoiceChip>(
        find.byKey(const ValueKey('topic_auto_merge_scope_current')),
      );
      expect(currentChip.selected, isTrue);

      await tester.tap(find.byKey(const ValueKey('topic_auto_merge_enabled')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic_level_merge_apply')));
      await tester.pumpAndSettle();

      // Tag tab is merged.
      expect(repo.loadScope().topicAutoMerge.enabled, isFalse);
      expect(repo.loadScope().topicAutoMergeByNav['nav:tag']?.enabled, isTrue);
      expect(
        find.byWidgetPredicate((w) {
          final k = w.key;
          return k is ValueKey<String> &&
              k.value.startsWith('topic_album_merged:auto:');
        }),
        findsOneWidget,
      );

      // Author tab is untouched.
      await tester.ensureVisible(find.byKey(const ValueKey('topic_nav_author')));
      await tester.tap(find.byKey(const ValueKey('topic_nav_author')));
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate((w) {
          final k = w.key;
          return k is ValueKey<String> &&
              k.value.startsWith('topic_album_merged:auto:');
        }),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('topic_album_auto:author:srcA:auth1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('topic_album_auto:author:srcA:auth2')),
        findsOneWidget,
      );

      // Switch to global default inside dialog from author tab.
      await _openLevelMergeDialog(tester);
      await tester.tap(
        find.byKey(const ValueKey('topic_auto_merge_scope_global')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic_auto_merge_enabled')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic_level_merge_apply')));
      await tester.pumpAndSettle();

      expect(repo.loadScope().topicAutoMerge.enabled, isTrue);
      expect(
        find.byWidgetPredicate((w) {
          final k = w.key;
          return k is ValueKey<String> &&
              k.value.startsWith('topic_album_merged:auto:');
        }),
        findsOneWidget,
      );

      // Reset tag tab override via Follow global button.
      await tester.ensureVisible(find.byKey(const ValueKey('topic_nav_tag')));
      await tester.tap(find.byKey(const ValueKey('topic_nav_tag')));
      await tester.pumpAndSettle();
      await _openLevelMergeDialog(tester);
      expect(
        find.byKey(const ValueKey('topic_auto_merge_reset_nav')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('topic_auto_merge_reset_nav')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('topic_level_merge_apply')));
      await tester.pumpAndSettle();
      expect(repo.loadScope().topicAutoMergeByNav.containsKey('nav:tag'), isFalse);
      expect(tester.takeException(), isNull);
    });
  });

  group('layout matrix and redlines', () {
    testWidgets('360/768dp x 1.0/1.3x zero overflow and zero ErrorWidget', (
      tester,
    ) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fx = _buildTagAndAuthorFixture();
      for (final width in const [360.0, 768.0]) {
        for (final scaler in const [1.0, 1.3]) {
          final settings = <String, dynamic>{};
          final repo = _makeRepo(
            settings,
            initialScope: const TopicScopeConfig(
              hubGroupingMode: TopicHubGroupingMode.none,
              topicAutoMergeByNav: {
                'nav:tag': TopicAutoMergeConfig(enabled: true),
              },
            ),
          );
          await _pumpHub(
            tester,
            repo: repo,
            snapshot: fx.snapshot,
            groups: fx.groups,
            width: width,
            scaler: scaler,
          );
          expect(find.byType(ErrorWidget), findsNothing);
          expect(tester.takeException(), isNull, reason: 'Hub $width x $scaler');

          await _openLevelMergeDialog(tester);
          expect(find.byType(ErrorWidget), findsNothing);
          expect(
            tester.takeException(),
            isNull,
            reason: 'MergeDialog $width x $scaler',
          );
          await tester.tap(find.text('Cancel').last);
          await tester.pumpAndSettle();
        }
      }
    });

    test('new translation keys exist once per locale and zero BackdropFilter', () {
      final json =
          jsonDecode(File('assets/translation.json').readAsStringSync())
              as Map<String, dynamic>;
      for (final locale in const ['zh_CN', 'zh_TW', 'en_US']) {
        final map = json[locale] as Map<String, dynamic>;
        for (final key in const ['Current tab', 'Global default', 'Follow global']) {
          expect(map.containsKey(key), isTrue, reason: '$locale missing $key');
        }
      }
      final hubSrc = File('lib/pages/topic_hub_page.dart').readAsStringSync();
      final engSrc = File('lib/foundation/topic/topic_engine.dart').readAsStringSync();
      expect(hubSrc.contains('BackdropFilter'), isFalse);
      expect(engSrc.contains('BackdropFilter'), isFalse);
    });
  });
}
