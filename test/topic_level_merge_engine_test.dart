import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';

TopicWorkItem _work(
  String key, {
  String? title,
  int readSeconds = 300,
  bool favorite = false,
  bool reading = false,
  int? lastReadAtMs,
}) => TopicWorkItem(
  workKey: key,
  memberKeys: [key],
  title: title ?? 'Work $key',
  cover: '',
  author: 'Author $key',
  inFavorite: favorite,
  inHistory: readSeconds > 0 || reading,
  readProgress: reading
      ? TopicReadProgress.reading
      : readSeconds > 0
      ? TopicReadProgress.finished
      : TopicReadProgress.unread,
  totalReadSeconds: readSeconds,
  lastReadAtMs: lastReadAtMs ?? (readSeconds > 0 ? 1700000000000 : null),
);

TopicAlbum _album(
  String id,
  String title, {
  TopicKind kind = TopicKind.tag,
  required List<TopicWorkItem> works,
  bool isPinned = false,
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
  isPinned: isPinned,
);

void _expectNoLossNoDup(
  List<TopicAlbum> input,
  TopicLevelMergeResult result,
) {
  final accounted = <String>[];
  for (final album in result.albums) {
    final members = result.mergedMembersByAlbumId[album.id];
    if (members != null) {
      expect(members.length, greaterThanOrEqualTo(2));
      accounted.addAll(members.map((m) => m.id));
    } else {
      accounted.add(album.id);
    }
  }
  final expected = input.map((a) => a.id).toList()..sort();
  accounted.sort();
  expect(accounted, expected);
}

void main() {
  group('Config & model serialization and clamping', () {
    test('TopicAutoMergeConfig defaults, round-trip, equality, and clamping', () {
      const defaults = TopicAutoMergeConfig();
      expect(defaults.enabled, isFalse);
      expect(defaults.maxSourceWorkCount, 5);
      expect(defaults.targetMaxWorks, 50);
      expect(defaults.maxMembersPerMerge, 0);
      expect(defaults.allowCrossSource, isFalse);
      expect(defaults.isDefault, isTrue);
      expect(TopicAutoMergeConfig.fromJson(null), defaults);
      expect(TopicAutoMergeConfig.fromJson('bad'), defaults);
      expect(TopicAutoMergeConfig.fromJson(defaults.toJson()), defaults);

      final custom = defaults.copyWith(
        enabled: true,
        maxSourceWorkCount: 8,
        targetMaxWorks: 60,
        maxMembersPerMerge: 3,
        allowCrossSource: true,
      );
      expect(custom.isDefault, isFalse);
      expect(TopicAutoMergeConfig.fromJson(custom.toJson()), custom);
      expect(
        TopicAutoMergeConfig.fromJson(custom.toJson()).hashCode,
        custom.hashCode,
      );

      final clampedFromJson = TopicAutoMergeConfig.fromJson({
        'enabled': true,
        'maxSourceWorkCount': 0,
        'targetMaxWorks': 1,
        'maxMembersPerMerge': 1,
        'allowCrossSource': false,
      });
      expect(clampedFromJson.maxSourceWorkCount, 1);
      expect(clampedFromJson.targetMaxWorks, 2);
      expect(clampedFromJson.maxMembersPerMerge, 2);

      final clampedHigh = TopicAutoMergeConfig.fromJson({
        'enabled': true,
        'maxSourceWorkCount': 999,
        'targetMaxWorks': 999,
        'maxMembersPerMerge': 99,
      });
      expect(clampedHigh.maxSourceWorkCount, 100);
      expect(clampedHigh.targetMaxWorks, 500);
      expect(clampedHigh.maxMembersPerMerge, 50);

      final clampedZeroOrNeg = TopicAutoMergeConfig.fromJson({
        'maxMembersPerMerge': -5,
        'maxSourceWorkCount': double.nan,
        'targetMaxWorks': double.infinity,
      });
      expect(clampedZeroOrNeg.maxMembersPerMerge, 0);
      expect(clampedZeroOrNeg.maxSourceWorkCount, 5);
      expect(clampedZeroOrNeg.targetMaxWorks, 50);
    });

    test('ManualMergedTopicGroup normalization, round-trip, and copyWith', () {
      expect(ManualMergedTopicGroup.fromJson(null), isNull);
      expect(ManualMergedTopicGroup.fromJson({'id': '   '}), isNull);
      expect(ManualMergedTopicGroup.fromJson('not-a-map'), isNull);

      final parsed = ManualMergedTopicGroup.fromJson({
        'id': '  mm_1  ',
        'customTitle': '  My Bundle  ',
        'navScope': 'nav:invalid',
        'memberAlbumIds': ['  a ', 'b', '', 'a', 123, ' c '],
        'createdAtMs': 100,
        'updatedAtMs': -5,
      });
      expect(parsed, isNotNull);
      expect(parsed!.id, 'mm_1');
      expect(parsed.customTitle, 'My Bundle');
      expect(parsed.navScope, '');
      expect(parsed.memberAlbumIds, ['a', 'b', 'c']);
      expect(parsed.createdAtMs, 100);
      expect(parsed.updatedAtMs, 0);

      final withNav = parsed.copyWith(navScope: 'nav:author');
      expect(withNav.navScope, 'nav:author');
      final back = ManualMergedTopicGroup.fromJson(withNav.toJson());
      expect(back, withNav);
      expect(back.hashCode, withNav.hashCode);

      final clearedTitle = withNav.copyWith(customTitle: null);
      expect(clearedTitle.customTitle, isNull);
      expect(clearedTitle.toJson().containsKey('customTitle'), isFalse);
    });

    test('TopicScopeConfig.topicAutoMerge defaults and legacy JSON compat', () {
      const defaults = TopicScopeConfig();
      expect(defaults.topicAutoMerge, const TopicAutoMergeConfig());
      expect(defaults.toJson().containsKey('topicAutoMerge'), isFalse);
      expect(
        TopicScopeConfig.fromJson(const <String, dynamic>{}).topicAutoMerge,
        const TopicAutoMergeConfig(),
      );

      final configured = defaults.copyWith(
        topicAutoMerge: const TopicAutoMergeConfig(
          enabled: true,
          maxSourceWorkCount: 6,
          targetMaxWorks: 40,
          maxMembersPerMerge: 4,
          allowCrossSource: true,
        ),
      );
      final encoded = configured.toJson();
      expect(encoded.containsKey('topicAutoMerge'), isTrue);
      expect(
        TopicScopeConfig.fromJson(encoded).topicAutoMerge,
        configured.topicAutoMerge,
      );
    });
  });

  group('buildMergedTopicAlbum extensions', () {
    test('preserves Phase 14-4 defaults and supports overrides', () {
      final a = _album('a', 'Alpha', works: [_work('srcA@1')], isPinned: true);
      final b = _album('b', 'Beta', works: [_work('srcA@2')]);

      final legacy = buildMergedTopicAlbum([a, b]);
      expect(legacy.id, 'merged:a+b');
      expect(legacy.title, 'Alpha × Beta');
      expect(legacy.isPinned, isFalse);

      final overridden = buildMergedTopicAlbum(
        [a, b],
        idOverride: 'merged:manual:g1',
        customTitle: '  Combined  ',
        isPinnedOverride: true,
      );
      expect(overridden.id, 'merged:manual:g1');
      expect(overridden.title, 'Combined');
      expect(overridden.isPinned, isTrue);

      final blankTitle = buildMergedTopicAlbum([a, b], customTitle: '   ');
      expect(blankTitle.title, 'Alpha × Beta');

      final c = _album('c', 'Gamma', works: [_work('srcA@3')]);
      final d = _album('d', 'Delta', works: [_work('srcA@4')]);
      final four = buildMergedTopicAlbum([a, b, c, d]);
      expect(four.title, 'Alpha × Beta × Gamma × Delta');
      expect(four.title, isNot(contains('(+2)')));
    });
  });

  group('applyTopicAlbumMerges auto-merge dual caps & exclusions', () {
    test('fast bypass returns input list unchanged when disabled and no manual groups', () {
      final input = [
        _album('a', 'A', works: [_work('srcA@1')]),
        _album('b', 'B', works: [_work('srcA@2')]),
      ];
      final res = applyTopicAlbumMerges(input);
      expect(identical(res.albums, input), isTrue);
      expect(res.mergedMembersByAlbumId, isEmpty);
      expect(res.manualGroupByAlbumId, isEmpty);
    });

    test('packs small topics up to targetMaxWorks with deduplicated overlap counting', () {
      final shared = [
        for (var i = 0; i < 3; i++) _work('srcA@shared_$i'),
      ];
      final input = [
        for (var t = 0; t < 12; t++)
          _album(
            't$t',
            'T$t',
            works: [
              if (t < 3) ...shared,
              for (var k = 0; k < 5; k++) _work('srcA@t${t}_$k'),
            ],
          ),
      ];
      final res = applyTopicAlbumMerges(
        input,
        autoMerge: const TopicAutoMergeConfig(
          enabled: true,
          maxSourceWorkCount: 8,
          targetMaxWorks: 50,
          maxMembersPerMerge: 0,
        ),
      );
      _expectNoLossNoDup(input, res);
      // Total unique works = 3 shared + 12*5 = 63, so at least 2 groups needed.
      expect(res.albums.length, 2);
      for (final album in res.albums) {
        expect(album.id.startsWith('merged:auto:'), isTrue);
        expect(album.workCount, lessThanOrEqualTo(50));
      }
      final counts = res.albums.map((a) => a.workCount).toList()..sort();
      expect(counts.last, 48); // filled close to 50 with deduplicated overlap
    });

    test('respects maxMembersPerMerge cap strictly', () {
      final input = [
        for (var t = 0; t < 4; t++)
          _album(
            't$t',
            'T$t',
            works: [_work('srcA@w_${t}_0'), _work('srcA@w_${t}_1')],
          ),
      ];
      final res = applyTopicAlbumMerges(
        input,
        autoMerge: const TopicAutoMergeConfig(
          enabled: true,
          maxSourceWorkCount: 5,
          targetMaxWorks: 50,
          maxMembersPerMerge: 2,
        ),
      );
      _expectNoLossNoDup(input, res);
      expect(res.albums.length, 2);
      for (final album in res.albums) {
        expect(res.mergedMembersByAlbumId[album.id]!.length, 2);
      }
    });

    test('excludes oversized, pinned, custom, and already-merged topics', () {
      final input = [
        _album(
          'big',
          'Big',
          works: [for (var i = 0; i < 6; i++) _work('srcA@big_$i')],
        ),
        _album('pinned', 'Pinned', works: [_work('srcA@p1')], isPinned: true),
        _album(
          'custom',
          'Custom',
          kind: TopicKind.custom,
          works: [_work('srcA@c1')],
        ),
        _album(
          'merged:manual:old',
          'Old Merged',
          works: [_work('srcA@m1')],
        ),
        _album('ok1', 'OK1', works: [_work('srcA@ok1')]),
        _album('ok2', 'OK2', works: [_work('srcA@ok2')]),
      ];
      final res = applyTopicAlbumMerges(
        input,
        autoMerge: const TopicAutoMergeConfig(
          enabled: true,
          maxSourceWorkCount: 5,
          targetMaxWorks: 50,
        ),
      );
      _expectNoLossNoDup(input, res);
      final ids = res.albums.map((a) => a.id).toList();
      expect(ids, containsAll(['big', 'pinned', 'custom', 'merged:manual:old']));
      final autoMerged = res.albums
          .where((a) => a.id.startsWith('merged:auto:'))
          .toList();
      expect(autoMerged.length, 1);
      expect(
        res.mergedMembersByAlbumId[autoMerged.single.id]!.map((m) => m.id),
        ['ok1', 'ok2'],
      );
    });

    test('retains singleton when pairing exceeds targetMaxWorks', () {
      final input = [
        _album(
          'a',
          'A',
          works: [for (var i = 0; i < 3; i++) _work('srcA@a_$i')],
        ),
        _album(
          'b',
          'B',
          works: [for (var i = 0; i < 3; i++) _work('srcA@b_$i')],
        ),
      ];
      final res = applyTopicAlbumMerges(
        input,
        autoMerge: const TopicAutoMergeConfig(
          enabled: true,
          maxSourceWorkCount: 5,
          targetMaxWorks: 5,
        ),
      );
      _expectNoLossNoDup(input, res);
      expect(res.albums.map((a) => a.id).toList(), ['a', 'b']);
      expect(res.mergedMembersByAlbumId, isEmpty);
    });
  });

  group('Source & parent pooling modes', () {
    test('strict same-source and same-parent when allowCrossSource=false', () {
      final input = [
        _album('a1', 'A1', works: [_work('srcA@1')]),
        _album('a2', 'A2', works: [_work('srcA@2')]),
        _album('a_other_parent', 'AP', works: [_work('srcA@3')]),
        _album('b1', 'B1', works: [_work('srcB@1')]),
      ];
      final parentById = {
        'a1': 'female',
        'a2': 'female',
        'a_other_parent': 'male',
        'b1': 'female',
      };
      final res = applyTopicAlbumMerges(
        input,
        parentLabelByAlbumId: parentById,
        autoMerge: const TopicAutoMergeConfig(
          enabled: true,
          allowCrossSource: false,
        ),
      );
      _expectNoLossNoDup(input, res);
      final ids = res.albums.map((a) => a.id).toList();
      expect(ids, contains('a_other_parent'));
      expect(ids, contains('b1'));
      expect(res.mergedMembersByAlbumId.length, 1);
      expect(
        res.mergedMembersByAlbumId.values.single.map((m) => m.id).toSet(),
        {'a1', 'a2'},
      );
    });

    test('sourceAlreadyFiltered=true merges across sources within same parent only', () {
      final input = [
        _album('a_f', 'AF', works: [_work('srcA@1')]),
        _album('b_f', 'BF', works: [_work('srcB@1')]),
        _album('a_m', 'AM', works: [_work('srcA@2')]),
      ];
      final res = applyTopicAlbumMerges(
        input,
        sourceAlreadyFiltered: true,
        parentLabelByAlbumId: {
          'a_f': 'female',
          'b_f': 'female',
          'a_m': 'male',
        },
        autoMerge: const TopicAutoMergeConfig(
          enabled: true,
          allowCrossSource: false,
        ),
      );
      _expectNoLossNoDup(input, res);
      expect(res.albums.map((a) => a.id), contains('a_m'));
      expect(res.mergedMembersByAlbumId.length, 1);
      expect(
        res.mergedMembersByAlbumId.values.single.map((m) => m.id).toSet(),
        {'a_f', 'b_f'},
      );
    });

    test('allowCrossSource=true merges across sources while preferring same origin and high overlap', () {
      final shared = _work('srcA@shared_1', readSeconds: 100);
      final seeded = [
        _album(
          'seed',
          'Seed',
          works: [
            _work('srcA@shared_1', readSeconds: 5000),
            _work('srcA@s', readSeconds: 500),
          ],
        ),
        _album('same_origin', 'Same', works: [_work('srcA@o')]),
        _album(
          'cross_overlap',
          'CrossOverlap',
          works: [shared, _work('srcB@x1'), _work('srcB@x2')],
        ),
        _album('cross_none', 'CrossNone', works: [_work('srcC@y')]),
      ];
      final res = applyTopicAlbumMerges(
        seeded,
        parentLabelByAlbumId: {
          'seed': 'female',
          'same_origin': 'female',
          'cross_overlap': 'male',
          'cross_none': 'misc',
        },
        autoMerge: const TopicAutoMergeConfig(
          enabled: true,
          allowCrossSource: true,
          maxMembersPerMerge: 2,
        ),
      );
      _expectNoLossNoDup(seeded, res);
      expect(res.albums.length, 2);
      final firstGroup = res.mergedMembersByAlbumId[res.albums.first.id]!;
      expect(firstGroup.map((m) => m.id).toList(), ['seed', 'same_origin']);
      expect(
        res.mergedMembersByAlbumId[res.albums.last.id]!.map((m) => m.id).toSet(),
        {'cross_overlap', 'cross_none'},
      );

      // Among cross-source candidates, higher work overlap wins.
      final crossOverlapInput = [
        _album(
          'seed_x',
          'SeedX',
          works: [_work('srcA@shared_2', readSeconds: 5000), _work('srcA@s')],
        ),
        _album('b_no_overlap', 'BNo', works: [_work('srcB@1', readSeconds: 100)]),
        _album(
          'c_overlap',
          'COverlap',
          works: [
            _work('srcA@shared_2', readSeconds: 100),
            _work('srcC@1'),
            _work('srcC@2'),
          ],
        ),
      ];
      final resOverlap = applyTopicAlbumMerges(
        crossOverlapInput,
        parentLabelByAlbumId: {
          'seed_x': 'p1',
          'b_no_overlap': 'p2',
          'c_overlap': 'p3',
        },
        autoMerge: const TopicAutoMergeConfig(
          enabled: true,
          allowCrossSource: true,
          maxMembersPerMerge: 2,
        ),
      );
      _expectNoLossNoDup(crossOverlapInput, resOverlap);
      expect(
        resOverlap.mergedMembersByAlbumId[resOverlap.albums.first.id]!
            .map((m) => m.id)
            .toList(),
        ['seed_x', 'c_overlap'],
      );
    });
  });

  group('Manual groups priority, fault tolerance, and persistence', () {
    test('manual group takes priority over auto-merge, preserves customTitle, pin state, and position', () {
      final input = [
        _album('x', 'X', works: [_work('srcA@x')]),
        _album('a', 'A', works: [_work('srcA@a')], isPinned: true),
        _album('b', 'B', works: [_work('srcA@b')]),
        _album('c', 'C', works: [_work('srcA@c')]),
      ];
      final manual = ManualMergedTopicGroup(
        id: 'g1',
        customTitle: 'Curated Pair',
        navScope: 'nav:tag',
        memberAlbumIds: ['b', 'a'],
      );
      final res = applyTopicAlbumMerges(
        input,
        manualGroups: [manual],
        navScope: 'nav:tag',
        autoMerge: const TopicAutoMergeConfig(enabled: true),
      );
      _expectNoLossNoDup(input, res);
      // Order: manual(b, a) at first member 'b' slot (index 2),
      // auto(c, x) at seed 'c' slot (index 3, since 'c' < 'x' alphabetically).
      expect(res.albums.length, 2);
      final manualAlbum = res.albums[0];
      expect(manualAlbum.id, 'merged:manual:g1');
      expect(manualAlbum.title, 'Curated Pair');
      expect(manualAlbum.isPinned, isTrue);
      expect(res.manualGroupByAlbumId['merged:manual:g1'], manual);
      expect(
        res.mergedMembersByAlbumId['merged:manual:g1']!.map((m) => m.id),
        ['b', 'a'],
      );
      expect(res.albums[1].id, 'merged:auto:c+x');
    });

    test('manual group skipped when navScope mismatches or <2 members present', () {
      final input = [
        _album('a', 'A', works: [_work('srcA@a')]),
        _album('b', 'B', works: [_work('srcA@b')]),
      ];
      final wrongNav = applyTopicAlbumMerges(
        input,
        manualGroups: const [
          ManualMergedTopicGroup(
            id: 'g_nav',
            navScope: 'nav:author',
            memberAlbumIds: ['a', 'b'],
          ),
        ],
        navScope: 'nav:tag',
      );
      expect(wrongNav.albums.map((a) => a.id).toList(), ['a', 'b']);
      expect(wrongNav.mergedMembersByAlbumId, isEmpty);

      final singleMember = applyTopicAlbumMerges(
        input,
        manualGroups: const [
          ManualMergedTopicGroup(
            id: 'g_one',
            memberAlbumIds: ['a', 'missing'],
          ),
        ],
      );
      _expectNoLossNoDup(input, singleMember);
      expect(singleMember.albums.map((a) => a.id).toList(), ['a', 'b']);
      expect(singleMember.mergedMembersByAlbumId, isEmpty);
    });

    test('TopicRepository persists and sanitizes mergedTopicGroupsPrefs with bad-data tolerance', () {
      final settings = <String, dynamic>{};
      var saveCount = 0;
      final repo = TopicRepository(settings: settings, onSave: () => saveCount++);
      final revBefore = repo.scopeRevision.value;

      expect(repo.loadMergedTopicGroups(), isEmpty);

      const g1 = ManualMergedTopicGroup(
        id: 'mm_1',
        customTitle: 'Bundle 1',
        navScope: 'nav:tag',
        memberAlbumIds: ['a', 'b', 'a'],
        createdAtMs: 1000,
        updatedAtMs: 2000,
      );
      const dupG1 = ManualMergedTopicGroup(
        id: ' mm_1 ',
        customTitle: 'Duplicate Should Be Dropped',
        memberAlbumIds: ['c', 'd'],
      );
      const emptyId = ManualMergedTopicGroup(
        id: '   ',
        memberAlbumIds: ['e', 'f'],
      );

      repo.saveMergedTopicGroups([g1, dupG1, emptyId]);
      expect(saveCount, 1);
      expect(repo.scopeRevision.value, revBefore); // matches saveCustomTopics
      expect(settings.containsKey(mergedTopicGroupsPrefsKey), isTrue);

      final loaded = repo.loadMergedTopicGroups();
      expect(loaded.length, 1);
      expect(loaded.single.id, 'mm_1');
      expect(loaded.single.customTitle, 'Bundle 1');
      expect(loaded.single.navScope, 'nav:tag');
      expect(loaded.single.memberAlbumIds, ['a', 'b']);

      // Corrupt data does not throw.
      settings[mergedTopicGroupsPrefsKey] = 'corrupt';
      expect(repo.loadMergedTopicGroups(), isEmpty);

      settings[mergedTopicGroupsPrefsKey] = [
        'bad',
        {'id': ''},
        {'id': 'ok', 'navScope': 'bogus', 'memberAlbumIds': [' x ', 42, 'y']},
      ];
      final tolerated = repo.loadMergedTopicGroups();
      expect(tolerated.length, 1);
      expect(tolerated.single.id, 'ok');
      expect(tolerated.single.navScope, '');
      expect(tolerated.single.memberAlbumIds, ['x', 'y']);
    });
  });

  group('Zero double-packing conflict with Phase 14-4', () {
    test('merged:auto and merged:manual albums with <=2 works are not re-packed in buildTopicHubFlatRows', () {
      final mergedAuto = _album(
        'merged:auto:a+b',
        'Auto Merged',
        works: [_work('srcA@1'), _work('srcA@2')],
      );
      final mergedManual = _album(
        'merged:manual:g1',
        'Manual Merged',
        works: [_work('srcA@3')],
      );
      final normalSmall1 = _album('s1', 'S1', works: [_work('srcA@4')]);
      final normalSmall2 = _album('s2', 'S2', works: [_work('srcA@5')]);

      final plan = TopicHubGroupingPlan(
        mode: TopicHubGroupingMode.smart,
        strategy: TopicHubGroupingStrategy.smartTiers,
        activated: true,
        totalInputAlbums: 4,
        zeroReadRatio: 0,
        sections: [
          TopicHubGroupSection(
            id: 'tier:compact',
            kind: TopicHubGroupSectionKind.compactShowcase,
            albums: [mergedAuto, mergedManual, normalSmall1, normalSmall2],
          ),
        ],
      );

      final rows = buildTopicHubFlatRows(
        plan,
        columnsForKind: (_) => 2,
        mergeSmallTopics: true,
      );

      final mergedRows = rows.whereType<TopicHubMergedAlbumRow>().toList();
      expect(mergedRows.length, 1);
      expect(
        mergedRows.single.albums.map((a) => a.id).toSet(),
        {'s1', 's2'},
      );

      final regularIds = rows
          .whereType<TopicHubAlbumBatchRow>()
          .expand((r) => r.albums)
          .map((a) => a.id)
          .toSet();
      expect(regularIds, {'merged:auto:a+b', 'merged:manual:g1'});
    });
  });
}
