import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/topic/tag_extraction.dart';
import 'package:venera/foundation/topic/topic_engine.dart';

ComicMetaRecord _meta(
  String id, {
  String? author,
  Map<String, List<String>> tags = const {},
  List<String> plainTags = const [],
  int tier = kTierDetail,
}) => ComicMetaRecord(
  sourceKey: 's',
  comicId: id,
  title: 'Title $id',
  author: author,
  tags: tags,
  plainTags: plainTags,
  sourceTier: tier,
).normalized(nowMs: 1000);

TopicSourceEntry _entry(
  String id, {
  ComicMetaRecord? meta,
  String? favoriteAuthor,
  String? historySubtitle,
  List<String> favoriteTags = const [],
}) => TopicSourceEntry(
  sourceKey: 's',
  comicId: id,
  inFavorite: true,
  title: 'Title $id',
  favoriteAuthor: favoriteAuthor,
  historySubtitle: historySubtitle,
  favoriteTags: favoriteTags,
  meta: meta,
);

void main() {
  test('wash chain: free fields and unbacked tier-3 meta author blocked', () {
    expect(
      resolveCleanTopicAuthor(
        favoriteAuthor: 'なーんもうまくいかん!',
        historySubtitle: '学园裸母',
        meta: _meta('1', author: 'なーんもうまくいかん!'),
      ),
      isNull,
    );
    final works = buildTopicWorks([
      _entry('1', favoriteAuthor: 'なーんもうまくいかん!'),
      _entry('2', historySubtitle: '学园裸母'),
    ], scope: const TopicScopeConfig(minItemsPerTopic: 1));
    expect(works.every((w) => w.author == null), isTrue);
    expect(
      buildAutoTopics(
        works,
        scope: const TopicScopeConfig(minItemsPerTopic: 1),
      ).where((a) => a.kind == TopicKind.author),
      isEmpty,
    );
  });

  test('user-designated author parent (case-insensitive) drives author', () {
    final works = buildTopicWorks(
      [
        _entry(
          '1',
          meta: _meta(
            '1',
            tags: const {
              'Artist': ['田中'],
              'female': ['funny'],
            },
          ),
        ),
        _entry(
          '2',
          meta: _meta(
            '2',
            tags: const {
              '画师': ['田中'],
            },
          ),
        ),
      ],
      scope: const TopicScopeConfig(minItemsPerTopic: 1),
      dimensionsBySource: const {
        's': {'artist': 'author', '画师': '作者'},
      },
    );
    expect(works.map((w) => w.author), ['田中', '田中']);
    // Author category does not leak into tag topics.
    expect(works.first.canonicalTags, contains('funny'));
    expect(works.first.canonicalTags, isNot(contains('田中')));
  });

  test('explicit none excludes from both author and tags', () {
    final meta = _meta(
      '1',
      tags: const {
        'artist': ['田中'],
        'female': ['funny'],
      },
    );
    expect(
      resolveCleanTopicAuthor(meta: meta, dimensions: const {'artist': 'none'}),
      isNull,
    );
    final tags = extractMetaTagsForDimension(
      meta,
      dimension: 'all',
      dimensions: const {'artist': 'none', 'female': 'none'},
    );
    expect(tags, isEmpty);
  });

  test('default all keeps female/male/parody; genre stays narrow', () {
    expect(const TopicScopeConfig().dimension, 'all');
    expect(TopicScopeConfig.fromJson({}).dimension, 'all');
    expect(
      TopicScopeConfig.fromJson({'dimension': 'genre'}).dimension,
      'genre',
    );
    final meta = _meta(
      '1',
      tags: const {
        'female': ['a'],
        'male': ['b'],
        'parody': ['c'],
        'genre': ['d'],
        'artist': ['田中'],
      },
    );
    expect(extractMetaTagsForDimension(meta, dimension: 'all'), {
      'a',
      'b',
      'c',
      'd',
    });
    expect(extractMetaTagsForDimension(meta, dimension: 'genre'), {'d'});
  });

  test('mapping parent wins across namespace/case/alias and rules', () {
    const lookup = {'funny': '欢乐', '搞笑': '欢乐', 'tanaka': '田中'};
    expect(resolveCanonicalTagWithLookup('female:funny', lookup), '欢乐');
    expect(resolveCanonicalTagWithLookup('Funny', lookup), '欢乐');
    expect(resolveCanonicalTagWithLookup('搞笑', lookup), '欢乐');
    final works = buildTopicWorks(
      [
        _entry(
          '1',
          meta: _meta('1', plainTags: const ['female:funny', 'artist:tanaka']),
        ),
        _entry('2', favoriteTags: const ['Funny']),
        _entry('3', favoriteTags: const ['搞笑']),
      ],
      scope: const TopicScopeConfig(minItemsPerTopic: 1),
      tagLookup: lookup,
    );
    final albums = buildAutoTopics(
      works,
      scope: const TopicScopeConfig(minItemsPerTopic: 1),
    );
    final tagAlbums = albums.where((a) => a.kind == TopicKind.tag).toList();
    expect(tagAlbums.map((a) => a.title), ['欢乐']);
    expect(tagAlbums.single.workCount, 3);
    expect(works.first.author, '田中');
    final rule = evaluateCustomTopic(
      const CustomTopicDefinition(
        id: 'r',
        title: 'R',
        mode: CustomTopicMode.rule,
        includeTags: ['funny'],
      ),
      works,
      tagLookup: lookup,
    );
    expect(rule.workCount, 3);
  });

  test('translation new keys four sections, no duplicates', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'Author / Artist',
      'Tag dimension',
      'All content tags (all)',
      'Genre only (genre)',
    ];
    for (final section in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = decoded[section] as Map<String, dynamic>;
      for (final k in keys) {
        expect(map.containsKey(k), isTrue, reason: '$section $k');
      }
    }
    for (final k in keys) {
      expect(
        RegExp('"${RegExp.escape(k)}"\\s*:').allMatches(raw).length,
        3,
        reason: k,
      );
    }
  });
}
