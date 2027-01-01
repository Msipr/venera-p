import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/pages/comic_source_page.dart';

ComicSource _source(
  String key, {
  List<String> exploreTitles = const [],
  String? categoryKey,
  String? favoriteKey,
}) {
  return ComicSource(
    key,
    key,
    null,
    categoryKey == null
        ? null
        : CategoryData(
            title: categoryKey,
            categories: const [],
            enableRankingPage: false,
            key: categoryKey,
          ),
    null,
    favoriteKey == null
        ? null
        : FavoriteData(
            key: favoriteKey,
            title: favoriteKey,
            multiFolder: false,
            loadComic: null,
            loadNext: null,
          ),
    [
      for (final title in exploreTitles)
        ExplorePageData(
          title,
          ExplorePageType.multiPageComicList,
          null,
          null,
          null,
          null,
        ),
    ],
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    '/tmp/$key.js',
    '',
    '1.0.0',
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    false,
    false,
    null,
    null,
  );
}

void main() {
  group('pruneRemovedSourcePages', () {
    test(
      'deleting one source keeps entries of a source that failed to parse',
      () {
        // Three sources were configured. "broken" failed to parse at
        // startup, so it is absent from remainingSources; deleting
        // "removed" must not prune "broken"'s saved display config.
        final removed = _source(
          'removed',
          exploreTitles: ['Removed Explore'],
          categoryKey: 'removed-cat',
          favoriteKey: 'removed-fav',
        );
        final healthy = _source(
          'healthy',
          exploreTitles: ['Healthy Explore'],
          categoryKey: 'healthy-cat',
          favoriteKey: 'healthy-fav',
        );

        final result = pruneRemovedSourcePages(
          removedSource: removed,
          remainingSources: [healthy],
          explorePages: [
            'Removed Explore',
            'Healthy Explore',
            'Broken Explore',
          ],
          categories: ['removed-cat', 'healthy-cat', 'broken-cat'],
          favorites: ['removed-fav', 'healthy-fav', 'broken-fav'],
        );

        expect(result.explorePages, ['Healthy Explore', 'Broken Explore']);
        expect(result.categories, ['healthy-cat', 'broken-cat']);
        expect(result.favorites, ['healthy-fav', 'broken-fav']);
      },
    );

    test('entries shared with a remaining source are kept', () {
      final removed = _source(
        'removed',
        exploreTitles: ['Shared Explore', 'Only Removed'],
        categoryKey: 'shared-cat',
        favoriteKey: 'shared-fav',
      );
      final duplicate = _source(
        'duplicate',
        exploreTitles: ['Shared Explore'],
        categoryKey: 'shared-cat',
        favoriteKey: 'shared-fav',
      );

      final result = pruneRemovedSourcePages(
        removedSource: removed,
        remainingSources: [duplicate],
        explorePages: ['Shared Explore', 'Only Removed'],
        categories: ['shared-cat'],
        favorites: ['shared-fav'],
      );

      expect(result.explorePages, ['Shared Explore']);
      expect(result.categories, ['shared-cat']);
      expect(result.favorites, ['shared-fav']);
    });

    test('normal deletion removes only the deleted source entries', () {
      final removed = _source(
        'removed',
        exploreTitles: ['A', 'B'],
        categoryKey: 'removed-cat',
      );
      final other = _source('other', exploreTitles: ['C']);

      final result = pruneRemovedSourcePages(
        removedSource: removed,
        remainingSources: [other],
        explorePages: ['A', 'C', 'B', 'C'],
        categories: ['removed-cat', 'other-cat'],
        favorites: ['other-fav'],
      );

      expect(result.explorePages, ['C']);
      expect(result.categories, ['other-cat']);
      expect(result.favorites, ['other-fav']);
    });
  });
}
