import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/topic/comic_alias_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';

ComicMetaRecord _meta(
  String sourceKey,
  String id, {
  int tier = kTierList,
  Map<String, List<String>> tags = const {},
  List<String> plainTags = const [],
  String? author,
  String? title,
}) =>
    ComicMetaRecord(
      sourceKey: sourceKey,
      comicId: id,
      title: title ?? 'T-$sourceKey-$id',
      author: author,
      tags: tags,
      plainTags: plainTags,
      sourceTier: tier,
    ).normalized(nowMs: 1000);

void main() {
  group('getAllRecords', () {
    test('minTier filters; missing db returns [] without creating file',
        () async {
      final dir = await Directory.systemTemp.createTemp('meta_all_');
      addTearDown(() => dir.delete(recursive: true));
      final missing = ComicMetaCache.forTesting(
          dbPath: '${dir.path}/missing.db', enabledOverride: () => true);
      expect(missing.getAllRecords(), isEmpty);
      expect(File('${dir.path}/missing.db').existsSync(), isFalse);
      missing.dispose();

      final cache = ComicMetaCache.forTesting(
          dbPath: '${dir.path}/meta.db', enabledOverride: () => true);
      cache.observeDetails(ComicDetails.fromJson({
        'title': 'Detail',
        'cover': 'https://example.com/c.jpg',
        'tags': {'genre': ['校园']},
        'sourceKey': 's',
        'comicId': 'detail',
      }));
      cache.observeComics([
        Comic('List', 'https://example.com/l.jpg', 'list', 'sub',
            const ['plain'], 'desc', 's', 10, null),
      ]);
      await cache.flushNow();
      expect(cache.getAllRecords().length, 2);
      final detailOnly = cache.getAllRecords(minTier: kTierDetail);
      expect(detailOnly.single.comicId, 'detail');
      expect(cache.getAllRecords(limit: 1).length, 1);
      cache.dispose();
    });
  });

  group('alias store', () {
    test('bind join merge unbind dissolve rename delete', () {
      var groups = bindComicAlias([], 'a@1', 'b@2',
          preferredTitle: 'Work', nowMs: 1);
      expect(groups.single.members, ['a@1', 'b@2']);
      expect(groups.single.canonicalTitle, 'Work');
      groups = bindComicAlias(groups, 'b@2', 'c@3', nowMs: 2);
      expect(groups.single.members, containsAll(['a@1', 'b@2', 'c@3']));
      var other = bindComicAlias([], 'd@4', 'e@5', nowMs: 3);
      groups = bindComicAlias([...groups, ...other], 'a@1', 'd@4', nowMs: 4);
      expect(groups.length, 1);
      expect(groups.single.members.length, 5);
      // same/illegal no-op
      expect(bindComicAlias(groups, 'a@1', 'a@1'), groups);
      expect(bindComicAlias(groups, 'Unknown:x@1', 'a@1'), groups);
      groups = renameComicAliasGroup(groups, groups.single.id, 'Renamed');
      expect(groups.single.canonicalTitle, 'Renamed');
      groups = unbindComicAlias(groups, 'e@5');
      expect(groups.single.members.length, 4);
      final two = bindComicAlias([], 'x@1', 'y@2');
      expect(unbindComicAlias(two, 'x@1'), isEmpty);
      expect(deleteComicAliasGroup(groups, groups.single.id), isEmpty);
      // json roundtrip
      final parsed = parseComicAliasGroups(comicAliasGroupsToJson(groups));
      expect(parsed.single.members, groups.single.members);
    });

    test('online binding transitive lookup', () {
      final groups = bindComicAlias([], 'srcA@1', 'srcB@2');
      final lookup = buildComicAliasLookup(groups,
          onlineBindings: {'local@9': 'srcB@2', 'local@8': 'srcC@7'});
      expect(lookup['local@9'], lookup['srcA@1']);
      expect(lookup['local@8'], 'srcC@7');
    });
  });

  group('participation + merge', () {
    test('default excludes list pass-by, opt-in includes', () {
      final entries = [
        TopicSourceEntry(
            sourceKey: 's', comicId: 'fav', inFavorite: true),
        TopicSourceEntry(
            sourceKey: 's', comicId: 'hist', inHistory: true),
        TopicSourceEntry(
            sourceKey: 's',
            comicId: 'detail',
            meta: _meta('s', 'detail', tier: kTierDetail)),
        TopicSourceEntry(
            sourceKey: 's',
            comicId: 'passby',
            meta: _meta('s', 'passby', tier: kTierList)),
      ];
      final def = buildTopicWorks(entries, scope: const TopicScopeConfig());
      expect(def.map((w) => w.workKey),
          containsAll(['s@fav', 's@hist', 's@detail']));
      expect(def.map((w) => w.workKey), isNot(contains('s@passby')));
      final withPass = buildTopicWorks(entries,
          scope: const TopicScopeConfig(includeListPassBy: true));
      expect(withPass.map((w) => w.workKey), contains('s@passby'));
    });

    test('cross-source alias + tag mapping merges once', () {
      final groups = bindComicAlias([], 'srcA@1', 'srcB@2');
      final lookup = buildComicAliasLookup(groups);
      final works = buildTopicWorks(
        [
          TopicSourceEntry(
            sourceKey: 'srcA',
            comicId: '1',
            inFavorite: true,
            favoriteTags: const ['school'],
            meta: _meta('srcA', '1', tier: kTierFavorite),
          ),
          TopicSourceEntry(
            sourceKey: 'srcB',
            comicId: '2',
            inHistory: true,
            hasProgress: true,
            totalReadSeconds: 3600,
            meta: _meta('srcB', '2',
                tier: kTierDetail,
                tags: const {
                  'genre': ['校园']
                }),
          ),
          TopicSourceEntry(
            sourceKey: 'srcC',
            comicId: '3',
            inFavorite: true,
            meta: _meta('srcC', '3',
                tier: kTierDetail,
                tags: const {
                  'genre': ['校园']
                }),
          ),
        ],
        scope: const TopicScopeConfig(),
        aliasLookup: lookup,
        tagLookup: const {'school': '校园'},
      );
      expect(works.length, 2);
      final merged = works.firstWhere((w) => w.memberKeys.length == 2);
      expect(merged.totalReadSeconds, 3600);
      expect(merged.inFavorite, isTrue);
      expect(merged.canonicalTags, {'校园'});
      final albums = buildAutoTopics(works, scope: const TopicScopeConfig());
      final campus = albums.firstWhere((a) => a.id == 'auto:tag:校园');
      expect(campus.workCount, 2);
      expect(campus.favoriteCount, 2);
      expect(campus.totalReadSeconds, 3600);
    });

    test('excluded/min/pinned and plainTags no leak', () {
      TopicSourceEntry detail(String id, String tag) => TopicSourceEntry(
            sourceKey: 's',
            comicId: id,
            meta: _meta('s', id,
                tier: kTierDetail,
                tags: {
                  'genre': [tag],
                  'language': ['chinese'],
                },
                plainTags: ['genre:$tag', 'language:chinese', 'author:田中'],
                author: '田中'),
          );
      final works = buildTopicWorks(
        [detail('1', '校园'), detail('2', '校园'), detail('3', '噪音')],
        scope: const TopicScopeConfig(dimension: 'genre', excludedTags: ['噪音']),
      );
      for (final w in works) {
        expect(w.canonicalTags, isNot(contains('chinese')));
        expect(w.canonicalTags, isNot(contains('genre:校园')));
        expect(w.canonicalTags, isNot(contains('田中')));
      }
      final albums = buildAutoTopics(works,
          scope: const TopicScopeConfig(
              excludedTags: ['噪音'],
              pinnedTopicIds: ['auto:author:田中']));
      expect(albums.first.id, 'auto:author:田中');
      expect(albums.first.isPinned, isTrue);
      expect(albums.map((a) => a.id), isNot(contains('auto:tag:噪音')));
      // minItems filters singletons
      final strict = buildAutoTopics(works,
          scope: const TopicScopeConfig(minItemsPerTopic: 3));
      expect(strict.where((a) => a.kind == TopicKind.tag), isEmpty);
    });
  });

  group('custom topics + JSON contract', () {
    final works = buildTopicWorks(
      [
        TopicSourceEntry(
            sourceKey: 's',
            comicId: '1',
            inFavorite: true,
            meta: _meta('s', '1',
                tier: kTierDetail,
                title: 'Campus Story',
                author: 'Alice',
                tags: const {
                  'genre': ['校园']
                })),
        TopicSourceEntry(
            sourceKey: 's',
            comicId: '2',
            inFavorite: true,
            meta: _meta('s', '2',
                tier: kTierDetail,
                title: 'Other',
                author: 'Bob',
                tags: const {
                  'genre': ['战斗']
                })),
      ],
      scope: const TopicScopeConfig(),
    );

    test('rule and curated evaluation', () {
      final rule = evaluateCustomTopic(
        const CustomTopicDefinition(
          id: 'c1',
          title: 'Rule',
          mode: CustomTopicMode.rule,
          includeTags: ['校园'],
        ),
        works,
      );
      expect(rule.workCount, 1);
      final curated = evaluateCustomTopic(
        const CustomTopicDefinition(
          id: 'c2',
          title: 'Curated',
          memberKeys: ['s@2', 'ghost@404'],
        ),
        works,
      );
      expect(curated.workCount, 1);
      expect(curated.works.single.workKey, 's@2');
    });

    test('validate drops hallucinated ids', () {
      final checked = validateTopicMemberKeys(
        ['s@1', 'ghost@404', 's@1'],
        {'s@1', 's@2'},
      );
      expect(checked.validKeys, ['s@1']);
      expect(checked.droppedKeys, ['ghost@404']);
    });

    test('alias group id collision after unbind and rebind', () {
      var groups = bindComicAlias([], 'srcA@1', 'srcB@2');
      groups = bindComicAlias(groups, 'srcA@1', 'srcC@3');
      groups = unbindComicAlias(groups, 'srcA@1');
      groups = bindComicAlias(groups, 'srcA@1', 'srcD@4');
      expect(groups.length, 2);
      expect(groups.map((g) => g.id).toSet().length, 2);
      final restored = parseComicAliasGroups(comicAliasGroupsToJson(groups));
      expect(restored.length, 2);
      final lookup = buildComicAliasLookup(restored);
      expect(lookup['srcA@1'], lookup['srcD@4']);
      expect(lookup['srcB@2'], lookup['srcC@3']);
      expect(lookup['srcA@1'], isNot(lookup['srcB@2']));
    });

    test('cross-source alias import passes, hallucinated dropped', () {
      final json = exportTopicsEnvelopeJson(
        topics: const [
          CustomTopicDefinition(
            id: 'c1',
            title: 'T',
            memberKeys: ['srcB@2', 'fake@999'],
          ),
        ],
        aliases: bindComicAlias([], 'srcA@1', 'srcB@2'),
        exportedAtMs: 123,
      );
      final imported =
          importTopicsEnvelopeJson(json, knownComicKeys: {'srcA@1'});
      expect(imported.errorMessage, isNull);
      expect(imported.topics.single.memberKeys, ['srcB@2']);
      expect(imported.validMemberCount, 1);
      expect(imported.droppedMemberCount, 1);
    });

    test('empty canonical title does not overwrite work title', () {
      final works = buildTopicWorks(
        const [
          TopicSourceEntry(
            sourceKey: 'srcA',
            comicId: '1',
            inFavorite: true,
            title: 'Original Title',
          ),
        ],
        scope: const TopicScopeConfig(),
        aliasLookup: const {'srcA@1': 'alias:srcA@1'},
        canonicalTitlesByWorkKey: const {'alias:srcA@1': ''},
      );
      expect(works.single.title, 'Original Title');
    });

    test('empty rule topic matches nothing', () {
      final album = evaluateCustomTopic(
        const CustomTopicDefinition(
          id: 'empty',
          title: 'Empty',
          mode: CustomTopicMode.rule,
        ),
        works,
      );
      expect(album.workCount, 0);
    });

    test('envelope roundtrip + malformed safe', () {
      final groups = bindComicAlias([], 's@1', 't@9');
      final json = exportTopicsEnvelopeJson(
        topics: const [
          CustomTopicDefinition(
              id: 'c1', title: 'T', memberKeys: ['s@1', 'ghost@404']),
        ],
        aliases: groups,
        exportedAtMs: 123,
      );
      final imported =
          importTopicsEnvelopeJson(json, knownComicKeys: {'s@1', 's@2'});
      expect(imported.errorMessage, isNull);
      expect(imported.topics.single.memberKeys, ['s@1']);
      expect(imported.validMemberCount, 1);
      expect(imported.droppedMemberCount, 1);
      expect(imported.aliases.single.members, containsAll(['s@1', 't@9']));
      expect(importTopicsEnvelopeJson('{broken').errorMessage, isNotNull);
      expect(importTopicsEnvelopeJson('{"version":99,"topics":[]}')
          .errorMessage, isNotNull);
      expect(importTopicsEnvelopeJson('[1,2]').errorMessage, isNotNull);
    });
  });
}
