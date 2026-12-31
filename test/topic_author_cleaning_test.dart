import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';

ComicMetaRecord _meta({
  required String title,
  int tier = kTierList,
  String? author,
  String? subtitle,
  Map<String, List<String>> tags = const {},
  List<String> plainTags = const [],
}) => ComicMetaRecord(
  sourceKey: 's',
  comicId: title,
  title: title,
  subtitle: subtitle,
  author: author,
  tags: tags,
  plainTags: plainTags,
  sourceTier: tier,
).normalized(nowMs: 1000);

TopicSourceEntry _entry(
  String id, {
  required String title,
  String? favoriteAuthor,
  String? historySubtitle,
  ComicMetaRecord? meta,
}) => TopicSourceEntry(
  sourceKey: 's',
  comicId: id,
  inFavorite: true,
  title: title,
  favoriteAuthor: favoriteAuthor,
  historySubtitle: historySubtitle,
  meta: meta,
);

void main() {
  group('resolveCleanTopicAuthor', () {
    test('high-trust detail meta author wins over dirty favorite author', () {
      final author = resolveCleanTopicAuthor(
        title: '初犬2',
        favoriteAuthor: '[犬] 初犬2 [中国翻訳] [無修正]',
        meta: _meta(
          title: '初犬2',
          tier: kTierDetail,
          author: '田中',
          tags: const {
            'author': ['田中'],
          },
        ),
      );
      expect(author, '田中');
    });

    test('author equal to or containing the title is discarded', () {
      expect(
        resolveCleanTopicAuthor(title: '노란장판남매', favoriteAuthor: '노란장판남매'),
        isNull,
      );
      expect(
        resolveCleanTopicAuthor(
          title: '一生忘れられないセックス',
          historySubtitle: '[鳥居座 (鳥居ヨシツナ)] 一生忘れられないセックス [中国翻訳]',
        ),
        isNull,
      );
      // Low-tier cached meta author gets the same objective check.
      expect(
        resolveCleanTopicAuthor(
          title: '初犬2',
          meta: _meta(
            title: '初犬2',
            tier: kTierFavorite,
            author: '[犬] 初犬2 [中国翻訳] [無修正]',
          ),
        ),
        isNull,
      );
    });

    test('free-form fields never produce an author (strict contract)', () {
      // Even plausible bracket/long names in favorite.author and a
      // clean history subtitle are ignored without namespace backing.
      expect(
        resolveCleanTopicAuthor(
          favoriteAuthor: '鳥居座 (鳥居ヨシツナ)',
          historySubtitle: 'Sato',
        ),
        isNull,
      );
      // The same name declared under an author namespace is kept.
      expect(
        resolveCleanTopicAuthor(
          meta: _meta(
            title: '一生忘れられないセックス',
            tier: kTierDetail,
            tags: const {
              'artist': ['鳥居座 (鳥居ヨシツナ)'],
            },
          ),
        ),
        '鳥居座 (鳥居ヨシツナ)',
      );
    });

    test('favorite author equal to meta subtitle yields to meta author', () {
      final author = resolveCleanTopicAuthor(
        title: 'Campus Story',
        favoriteAuthor: 'Some Subtitle',
        meta: _meta(
          title: 'Campus Story',
          tier: kTierDetail,
          author: '田中',
          subtitle: 'Some Subtitle',
          tags: const {
            'author': ['田中'],
          },
        ),
      );
      expect(author, '田中');
      // Without a high-trust author, a subtitle-equal candidate is
      // not adopted as author at all.
      expect(
        resolveCleanTopicAuthor(
          title: 'Campus Story',
          favoriteAuthor: 'Some Subtitle',
          meta: _meta(
            title: 'Campus Story',
            tier: kTierFavorite,
            subtitle: 'Some Subtitle',
          ),
        ),
        isNull,
      );
    });
  });

  group('works + auto topics consistency', () {
    test('dirty authors create no author topic; clean ones group', () {
      final works = buildTopicWorks([
        _entry('1', title: '初犬2', favoriteAuthor: '[犬] 初犬2 [中国翻訳] [無修正]'),
        _entry('2', title: '初犬3', favoriteAuthor: '[犬] 初犬3 [中国翻訳] [無修正]'),
        _entry(
          '3',
          title: '一生忘れられないセックス',
          meta: _meta(
            title: '一生忘れられないセックス',
            tier: kTierDetail,
            tags: const {
              'artist': ['鳥居座 (鳥居ヨシツナ)'],
            },
          ),
        ),
        _entry(
          '4',
          title: '別の話',
          meta: _meta(
            title: '別の話',
            tier: kTierDetail,
            tags: const {
              'artist': ['鳥居座 (鳥居ヨシツナ)'],
            },
          ),
        ),
      ], scope: const TopicScopeConfig());
      expect(works[0].author, isNull);
      expect(works[1].author, isNull);
      final albums = buildAutoTopics(works, scope: const TopicScopeConfig());
      final authorAlbums = albums.where((a) => a.kind == TopicKind.author);
      expect(authorAlbums.length, 1);
      expect(authorAlbums.single.title, '鳥居座 (鳥居ヨシツナ)');
      expect(authorAlbums.single.workCount, 2);
    });

    test('candidate author matches work author via shared resolver', () {
      final meta = _meta(
        title: '初犬2',
        tier: kTierDetail,
        author: '田中',
        tags: const {
          'author': ['田中'],
        },
      );
      final entry = _entry(
        '1',
        title: '初犬2',
        favoriteAuthor: '[犬] 初犬2 [中国翻訳] [無修正]',
        meta: meta,
      );
      final works = buildTopicWorks([entry], scope: const TopicScopeConfig());
      // Exactly the call TopicRepository makes for candidates.
      final candidate = TopicCandidateComic(
        key: entry.key,
        title: entry.title!,
        author: resolveCleanTopicAuthor(meta: entry.meta),
        sourceKey: entry.sourceKey,
      );
      expect(candidate.author, '田中');
      expect(candidate.author, works.single.author);
      // Repository snapshot (empty stores in tests) stays consistent:
      // every candidate matching a work member shares its author.
      final snapshot = TopicRepository(
        settings: <String, dynamic>{},
      ).loadTopicSnapshot();
      for (final c in snapshot.candidates) {
        for (final w in snapshot.works) {
          if (w.memberKeys.contains(c.key) && w.memberKeys.length == 1) {
            expect(c.author, w.author);
          }
        }
      }
    });
  });
}
