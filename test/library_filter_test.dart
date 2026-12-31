import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/library_filter.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/comic_type.dart';

History h(String title, int type) => History.fromMap({
  'type': type,
  'time': 0,
  'title': title,
  'subtitle': 'auth',
  'cover': '',
  'ep': 1,
  'page': 1,
  'id': title,
  'readEpisode': <String>[],
  'maxPage': null,
  'group': null,
});
LocalComic lc(String title, List<String> tags) => LocalComic(
  id: title,
  title: title,
  subtitle: '',
  tags: tags,
  directory: title,
  chapters: null,
  cover: '',
  comicType: ComicType.local,
  downloadedChapters: const [],
  createdAt: DateTime(2026),
);
void main() {
  test('history keyword + source filter', () {
    final items = [h('Alpha One', 0), h('Alpha Two', 1), h('Beta', 0)];
    expect(filterHistory(items, keyword: 'alpha').length, 2);
    expect(filterHistory(items, keyword: 'alpha auth').length, 2);
    expect(
      filterHistory(items, keyword: 'alpha', sourceKey: 'local').length,
      1,
    );
    expect(filterHistory(items, sourceKey: 'nonexistent'), isEmpty);
  });
  test('local tags keyword + source', () {
    final items = [
      lc('A', ['magic']),
      lc('B', ['school']),
    ];
    expect(filterLocalComics(items, keyword: 'magic').single.title, 'A');
    expect(filterLocalComics(items, sourceKey: 'local').length, 2);
    expect(filterLocalComics(items, sourceKey: 'x'), isEmpty);
  });
}
