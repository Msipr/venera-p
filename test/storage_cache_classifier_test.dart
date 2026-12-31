import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/storage/storage_cache_classifier.dart';

void main() {
  group('StorageCacheClassifier Tests', () {
    test('1. SQL LIKE escaping unifies properly', () {
      expect(StorageCacheClassifier.escapeSqlLike('normal'), 'normal');
      expect(StorageCacheClassifier.escapeSqlLike('100%_pure/test'), '100/%/_pure//test');
      expect(StorageCacheClassifier.escapeSqlLike('a/b%c_d'), 'a//b/%c/_d');
      expect(StorageCacheClassifier.escapeSqlLike(''), '');
    });

    test('2. Single comic classification with explicit type tag', () {
      // 2a. Explicit comicPage
      final r1 = StorageCacheClassifier.classifySingleComic(
        key: 'page01.jpg@jm@comic_123@ep_1',
        type: StorageCacheType.comicPage,
        targetSourceKey: 'jm',
        targetComicId: 'comic_123',
      );
      expect(r1.category, StorageCacheCategory.readingSlice);
      expect(r1.sourceKey, 'jm');
      expect(r1.comicId, 'comic_123');
      expect(r1.chapterEid, 'ep_1');
      expect(r1.imageKeyOrUrl, 'page01.jpg');
      expect(r1.isComicAttributed, isTrue);
      expect(r1.isSingleEpisodeBranch, isFalse);

      // 2b. Explicit comicPage with @ in imageKey
      final r2 = StorageCacheClassifier.classifySingleComic(
        key: 'https://cdn.com/res@2x/chapter@1/page@01.jpg@jm@comic_123@ep_1',
        type: StorageCacheType.comicPage,
        targetSourceKey: 'jm',
        targetComicId: 'comic_123',
      );
      expect(r2.category, StorageCacheCategory.readingSlice);
      expect(r2.sourceKey, 'jm');
      expect(r2.comicId, 'comic_123');
      expect(r2.chapterEid, 'ep_1');
      expect(r2.imageKeyOrUrl, 'https://cdn.com/res@2x/chapter@1/page@01.jpg');

      // 2c. Explicit thumbnail with @ in url
      final r3 = StorageCacheClassifier.classifySingleComic(
        key: 'https://cdn.com/thumb@small.jpg@jm@comic_123',
        type: StorageCacheType.thumbnail,
        targetSourceKey: 'jm',
        targetComicId: 'comic_123',
      );
      expect(r3.category, StorageCacheCategory.coverThumbnail);
      expect(r3.sourceKey, 'jm');
      expect(r3.comicId, 'comic_123');
      expect(r3.imageKeyOrUrl, 'https://cdn.com/thumb@small.jpg');

      // 2d. Explicit type but mismatched target comic
      final r4 = StorageCacheClassifier.classifySingleComic(
        key: 'page01.jpg@jm@comic_OTHER@ep_1',
        type: StorageCacheType.comicPage,
        targetSourceKey: 'jm',
        targetComicId: 'comic_123',
      );
      expect(r4.category, StorageCacheCategory.unclassified);
      expect(r4.isComicAttributed, isFalse);
    });

    test('3. Single comic classification with legacy type IS NULL (Anchored)', () {
      // 3a. 4-part reading slice
      final r1 = StorageCacheClassifier.classifySingleComic(
        key: 'img_p1.jpg@picacg@pid_999@ep_02',
        type: null,
        targetSourceKey: 'picacg',
        targetComicId: 'pid_999',
      );
      expect(r1.category, StorageCacheCategory.readingSlice);
      expect(r1.sourceKey, 'picacg');
      expect(r1.comicId, 'pid_999');
      expect(r1.chapterEid, 'ep_02');

      // 3b. 3-part cover
      final r2 = StorageCacheClassifier.classifySingleComic(
        key: 'https://img.com/cover.png@picacg@pid_999',
        type: null,
        targetSourceKey: 'picacg',
        targetComicId: 'pid_999',
      );
      expect(r2.category, StorageCacheCategory.coverThumbnail);
      expect(r2.sourceKey, 'picacg');
      expect(r2.comicId, 'pid_999');

      // 3c. Cover with @ in URL does NOT get misclassified as 4-part reading slice
      final r3 = StorageCacheClassifier.classifySingleComic(
        key: 'https://img.com/thumb@2x.png@picacg@pid_999',
        type: null,
        targetSourceKey: 'picacg',
        targetComicId: 'pid_999',
      );
      expect(r3.category, StorageCacheCategory.coverThumbnail);
      expect(r3.sourceKey, 'picacg');
      expect(r3.comicId, 'pid_999');
      expect(r3.imageKeyOrUrl, 'https://img.com/thumb@2x.png');

      // 3d. Single-episode branches ('0' and empty string)
      final r4 = StorageCacheClassifier.classifySingleComic(
        key: 'page_0.jpg@picacg@pid_999@0',
        type: null,
        targetSourceKey: 'picacg',
        targetComicId: 'pid_999',
      );
      expect(r4.category, StorageCacheCategory.readingSlice);
      expect(r4.chapterEid, '0');
      expect(r4.isSingleEpisodeBranch, isTrue);

      final r5 = StorageCacheClassifier.classifySingleComic(
        key: 'page_0.jpg@picacg@pid_999@',
        type: null,
        targetSourceKey: 'picacg',
        targetComicId: 'pid_999',
      );
      expect(r5.category, StorageCacheCategory.readingSlice);
      expect(r5.chapterEid, '');
      expect(r5.isSingleEpisodeBranch, isTrue);

      // 3e. Orphan 2-part and unclassified
      final r6 = StorageCacheClassifier.classifySingleComic(
        key: 'https://img.com/avatar.jpg@null',
        type: null,
        targetSourceKey: 'picacg',
        targetComicId: 'pid_999',
      );
      expect(r6.category, StorageCacheCategory.unclassified);

      final r7 = StorageCacheClassifier.classifySingleComic(
        key: 'https://img.com/preview.jpg@picacg',
        type: null,
        targetSourceKey: 'picacg',
        targetComicId: 'pid_999',
      );
      expect(r7.category, StorageCacheCategory.unclassified);
    });

    test('4. Global classification and anchoring with knownSourceKeys', () {
      final known = {'jm', 'picacg', 'ehentai'};

      // 4a. Reading slice with known source
      final g1 = StorageCacheClassifier.classifyGlobal(
        key: 'slice.webp@jm@12345@ch2',
        type: null,
        knownSourceKeys: known,
      );
      expect(g1.category, StorageCacheCategory.readingSlice);
      expect(g1.sourceKey, 'jm');
      expect(g1.comicId, '12345');
      expect(g1.chapterEid, 'ch2');

      // 4b. Cover with known source
      final g2 = StorageCacheClassifier.classifyGlobal(
        key: 'https://host.com/cover.jpg@ehentai@67890',
        type: null,
        knownSourceKeys: known,
      );
      expect(g2.category, StorageCacheCategory.coverThumbnail);
      expect(g2.sourceKey, 'ehentai');
      expect(g2.comicId, '67890');

      // 4c. Unknown sourceKey with legacy type IS NULL -> Fail-closed unclassified
      final g3 = StorageCacheClassifier.classifyGlobal(
        key: 'slice.webp@unknown_source@12345@ch2',
        type: null,
        knownSourceKeys: known,
      );
      expect(g3.category, StorageCacheCategory.unclassified);

      // 4d. Empty knownSourceKeys with legacy type IS NULL -> Fail-closed unclassified
      final g4 = StorageCacheClassifier.classifyGlobal(
        key: 'slice.webp@jm@12345@ch2',
        type: null,
        knownSourceKeys: {},
      );
      expect(g4.category, StorageCacheCategory.unclassified);
    });

    test('5. parseComicAttribution replaces legacy helper accurately', () {
      final known = {'jm', 'picacg'};

      expect(
        StorageCacheClassifier.parseComicAttribution('slice@jm@100@1', knownSourceKeys: known),
        ('jm', '100'),
      );
      expect(
        StorageCacheClassifier.parseComicAttribution('cover@jm@100', knownSourceKeys: known),
        ('jm', '100'),
      );
      expect(
        StorageCacheClassifier.parseComicAttribution('preview@jm', knownSourceKeys: known),
        isNull,
      );
      expect(
        StorageCacheClassifier.parseComicAttribution('avatar@null', knownSourceKeys: known),
        isNull,
      );
      expect(
        StorageCacheClassifier.parseComicAttribution('slice@unknown@100@1', knownSourceKeys: known),
        isNull,
      );
    });
  });
}
