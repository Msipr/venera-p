import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/topic_slanted_covers.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

const _now = 1800000000000;
const _day = 86400000;

TopicWorkItem _work(
  String key, {
  TopicReadProgress progress = TopicReadProgress.reading,
  int? lastRead,
  int? added,
  bool favorite = true,
  double? rating,
  int comments = 0,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: 'Work $key',
  cover: '$key.jpg',
  inFavorite: favorite,
  inHistory: lastRead != null,
  hasProgress: progress == TopicReadProgress.reading,
  totalReadSeconds: progress == TopicReadProgress.unread ? 0 : 3600,
  lastReadAtMs: lastRead,
  addedAtMs: added,
  canonicalTags: const {'campus', 'daily'},
  readProgress: progress,
  revisitCount: 2,
  commentCount: comments,
  ratedCount: rating == null ? 0 : 1,
  userRating: rating,
  lastCommentedAtMs: comments > 0 ? _now - _day : null,
);

TopicAlbum _album(String id, TopicKind kind, int seed) => TopicAlbum(
  id: id,
  title: 'Topic $id',
  kind: kind,
  works: [
    _work('local@$seed-a', lastRead: _now - _day, rating: 4.5, comments: 2),
    _work('local@$seed-b', lastRead: _now - 60 * _day, rating: 5, comments: 1),
    _work(
      'local@$seed-c',
      progress: TopicReadProgress.unread,
      added: _now - 2 * _day,
    ),
    _work('local@$seed-d', lastRead: _now - 3 * _day),
  ],
  favoriteCount: 3,
  inProgressCount: 2,
  totalReadSeconds: 7200 + seed * 100,
  lastActivityMs: _now - _day,
);

({
  List<TopicAlbum> custom,
  List<TopicAlbum> tag,
  List<TopicAlbum> author,
  List<TopicAlbum> smart,
})
_fixture() => (
  custom: [
    for (var i = 0; i < 3; i++) _album('custom:c$i', TopicKind.custom, i),
  ],
  tag: [for (var i = 0; i < 4; i++) _album('tag:t$i', TopicKind.tag, 10 + i)],
  author: [
    for (var i = 0; i < 3; i++)
      _album('auto:author:a$i', TopicKind.author, 20 + i),
  ],
  smart: [
    _album('auto:smart:progress-reading', TopicKind.smart, 30),
    _album('auto:smart:recent-7d', TopicKind.smart, 31),
    _album('auto:smart:frequent', TopicKind.smart, 32),
  ],
);

TopicSnapshot _snapshotOf(
  ({
    List<TopicAlbum> custom,
    List<TopicAlbum> tag,
    List<TopicAlbum> author,
    List<TopicAlbum> smart,
  })
  f,
) {
  final works = <String, TopicWorkItem>{};
  for (final a in [...f.custom, ...f.tag, ...f.author, ...f.smart]) {
    for (final w in a.works) {
      works[w.workKey] = w;
    }
  }
  return (
    works: works.values.toList(),
    autoAlbums: [...f.tag, ...f.author],
    smartAlbums: f.smart,
    customAlbums: f.custom,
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
  double scaler = 1.0,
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
        snapshotLoader: (_) => snapshot,
        discoverySeedOverride: 7,
      ),
    ),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AppTranslation.translations = {});

  test('discover mode shim json/const/copyWith', () {
    expect(const TopicScopeConfig().discoverMode, TopicDiscoverMode.portal);
    expect(const TopicScopeConfig().discoverPortalEnabled, isTrue);
    expect(
      const TopicScopeConfig(discoverPortalEnabled: false).discoverMode,
      TopicDiscoverMode.list,
    );
    expect(
      const TopicScopeConfig(
        discoverMode: TopicDiscoverMode.smart,
        discoverPortalEnabled: false,
      ).discoverMode,
      TopicDiscoverMode.smart,
    );
    for (final mode in TopicDiscoverMode.values) {
      final c = TopicScopeConfig(discoverMode: mode);
      expect(c.toJson()['discoverMode'], mode.name);
      expect(
        c.toJson()['discoverPortalEnabled'],
        mode == TopicDiscoverMode.portal,
      );
      expect(TopicScopeConfig.fromJson(c.toJson()).discoverMode, mode);
    }
    expect(
      TopicScopeConfig.fromJson(const {
        'discoverPortalEnabled': false,
      }).discoverMode,
      TopicDiscoverMode.list,
    );
    expect(
      TopicScopeConfig.fromJson(const {
        'discoverPortalEnabled': true,
      }).discoverMode,
      TopicDiscoverMode.portal,
    );
    expect(
      TopicScopeConfig.fromJson(const {}).discoverMode,
      TopicDiscoverMode.portal,
    );
    expect(
      TopicScopeConfig.fromJson(const {
        'discoverMode': 'bogus',
        'discoverPortalEnabled': false,
      }).discoverMode,
      TopicDiscoverMode.list,
    );
    const base = TopicScopeConfig(discoverMode: TopicDiscoverMode.gallery);
    expect(
      base.copyWith(discoverPortalEnabled: false).discoverMode,
      TopicDiscoverMode.list,
    );
    expect(
      base.copyWith(discoverPortalEnabled: true).discoverMode,
      TopicDiscoverMode.portal,
    );
    expect(base.copyWith().discoverMode, TopicDiscoverMode.gallery);
  });

  test('smart plan profile order seed pinned single allocation', () {
    final f = _fixture();
    final all = [...f.custom, ...f.tag, ...f.author, ...f.smart];
    TopicSmartDiscoverPlan planFor(
      List<TopicWorkItem> works, {
      int seed = 7,
      TopicScopeConfig scope = const TopicScopeConfig(),
    }) => buildSmartDiscoverPlan(
      customAlbums: f.custom,
      tagAlbums: f.tag,
      authorAlbums: f.author,
      smartAlbums: f.smart,
      discoveryAlbums: all,
      works: works,
      scope: scope,
      nowMs: _now,
      seed: seed,
    );
    final activeWorks = [
      for (var i = 0; i < 10; i++)
        _work('local@active$i', lastRead: _now - _day),
    ];
    final dormantWorks = [
      for (var i = 0; i < 10; i++)
        _work(
          'local@dormant$i',
          lastRead: _now - 90 * _day,
          rating: 5,
          comments: 3,
        ),
    ];
    final active = planFor(activeWorks);
    final dormant = planFor(dormantWorks);
    expect(active.eligible, isTrue);
    expect(active.profile.inProgressCount, 10);
    expect(active.profile.recent7dCount, 10);
    expect(dormant.profile.dormantCount, 10);
    expect(dormant.profile.averageRating, 5);
    expect(
      active.sections.first.kind,
      anyOf(
        TopicSmartDiscoverSectionKind.continueReading,
        TopicSmartDiscoverSectionKind.recentActive,
      ),
    );
    expect(
      dormant.sections.first.kind,
      anyOf(
        TopicSmartDiscoverSectionKind.dormantRecall,
        TopicSmartDiscoverSectionKind.highRated,
        TopicSmartDiscoverSectionKind.mostDiscussed,
      ),
    );
    expect(
      active.sections.map((s) => s.kind).toList(),
      isNot(dormant.sections.map((s) => s.kind).toList()),
    );
    // Deterministic + seed shuffles inside sections only.
    final again = planFor(activeWorks);
    expect(
      again.sections.map((s) => s.albums.map((a) => a.id).join(',')).join('|'),
      active.sections.map((s) => s.albums.map((a) => a.id).join(',')).join('|'),
    );
    final shuffled = planFor(activeWorks, seed: 99);
    expect(
      shuffled.sections.map((s) => s.kind).toList(),
      active.sections.map((s) => s.kind).toList(),
    );
    expect(
      shuffled.sections
          .map((s) => s.albums.map((a) => a.id).join(','))
          .join('|'),
      isNot(
        active.sections
            .map((s) => s.albums.map((a) => a.id).join(','))
            .join('|'),
      ),
    );
    // Pinned claimed separately, zero cross-section repeats.
    final pinned = planFor(
      activeWorks,
      scope: const TopicScopeConfig(pinnedTopicIds: ['custom:c0']),
    );
    expect(pinned.pinned.map((a) => a.id), ['custom:c0']);
    final sectionIds = [
      for (final s in pinned.sections) ...s.albums.map((a) => a.id),
    ];
    expect(sectionIds, isNot(contains('custom:c0')));
    expect(sectionIds.toSet().length, sectionIds.length);
  });

  testWidgets('mosaic 600px two columns healthy portrait ratio', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    final repo = TopicRepository(settings: {}, onSave: () {});
    repo.saveScope(
      const TopicScopeConfig(
        discoverMode: TopicDiscoverMode.list,
        hubCardStyle: TopicHubCardStyle.asymmetricMosaic,
      ),
    );
    await _pump(
      tester,
      repo: repo,
      snapshot: _snapshotOf(_fixture()),
      width: 600,
    );
    expect(tester.takeException(), isNull);
    final mosaic = find.byType(TopicAsymmetricMosaic);
    expect(mosaic, findsWidgets);
    expect(tester.getSize(mosaic.first).height, 212);
    final card = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('topic_album_'),
    );
    final cardWidth = tester.getSize(card.first).width;
    expect(cardWidth, closeTo(282, 1));
    final layout = resolveAsymmetricMosaicLayout(
      width: cardWidth,
      height: 212,
      availableCount: 5,
    );
    final ratio = layout.leftWidth / 212;
    expect(ratio, inInclusiveRange(0.65, 0.95));
  });

  testWidgets('six modes matrix no overflow no duplicate keys', (tester) async {
    addTearDown(tester.view.reset);
    for (final mode in TopicDiscoverMode.values) {
      for (final width in [200.0, 360.0, 720.0, 1100.0]) {
        for (final scaler in [1.0, 1.3]) {
          final repo = TopicRepository(settings: {}, onSave: () {});
          repo.saveScope(
            TopicScopeConfig(
              discoverMode: mode,
              pinnedTopicIds: const ['custom:c0'],
            ),
          );
          await tester.pumpWidget(const SizedBox.shrink());
          await _pump(
            tester,
            repo: repo,
            snapshot: _snapshotOf(_fixture()),
            width: width,
            scaler: scaler,
          );
          expect(
            tester.takeException(),
            isNull,
            reason: '${mode.name} $width $scaler',
          );
          expect(find.byType(BackdropFilter), findsNothing);
          final keys = <String>[];
          for (final element
              in find.byWidgetPredicate((w) => true).evaluate()) {
            final key = element.widget.key;
            if (key is ValueKey<String>) keys.add(key.value);
          }
          final duplicates = keys
              .where((k) => keys.where((x) => x == k).length > 1)
              .toSet();
          expect(
            duplicates,
            isEmpty,
            reason: '${mode.name} $width $duplicates',
          );
        }
      }
    }
  });

  testWidgets('mode switch persistence sheet and hot showcase', (tester) async {
    addTearDown(tester.view.reset);
    var saves = 0;
    final repo = TopicRepository(settings: {}, onSave: () => saves++);
    repo.saveScope(const TopicScopeConfig());
    saves = 0;
    await _pump(tester, repo: repo, snapshot: _snapshotOf(_fixture()));
    await tester.tap(find.byKey(const ValueKey('topic_discover_mode_smart')));
    await tester.pump();
    expect(saves, 1);
    expect(find.byKey(const ValueKey('topic_discover_smart')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('topic_discover_mode_smart')));
    await tester.pump();
    expect(saves, 1);
    // Narrow sheet switch to tracks.
    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(
      tester,
      repo: repo,
      snapshot: _snapshotOf(_fixture()),
      width: 360,
    );
    await tester.tap(find.byKey(const ValueKey('topic_discover_mode_expand')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('topic_discover_mode_sheet_tracks')),
    );
    await tester.pumpAndSettle();
    expect(saves, 2);
    expect(find.byKey(const ValueKey('topic_discover_tracks')), findsOneWidget);
    // Hot showcase from portal.
    await tester.pumpWidget(const SizedBox.shrink());
    repo.saveScope(const TopicScopeConfig());
    await _pump(tester, repo: repo, snapshot: _snapshotOf(_fixture()));
    final viewAll = find.byKey(const ValueKey('topic_portal_hot_view_all'));
    await tester.ensureVisible(viewAll);
    await tester.pump();
    await tester.tap(viewAll);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_hot_showcase_page')),
      findsOneWidget,
    );
    for (final rank in ['TOP 1', 'TOP 2', 'TOP 3']) {
      expect(find.text(rank), findsOneWidget);
    }
    final firstTile = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith(
            'topic_hot_showcase_',
          ) &&
          (w.key! as ValueKey<String>).value != 'topic_hot_showcase_page',
    );
    await tester.tap(firstTile.first);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('topic_album_layout_menu')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  test('translation new keys three zones no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    for (final key in [
      'Smart discover',
      'Magazine',
      'Gallery',
      'Tracks',
      'Rediscover dormant',
      'High rated picks',
      'Most discussed',
      'Unread new favorites',
      'Explore more',
      'Hot topics showcase',
      'Reading outlook',
    ]) {
      for (final zone in ['zh_CN', 'zh_TW', 'en_US']) {
        expect(
          (decoded[zone] as Map).containsKey(key),
          isTrue,
          reason: '$zone $key',
        );
      }
      expect('"$key":'.allMatches(raw).length, 3, reason: key);
    }
  });
}
