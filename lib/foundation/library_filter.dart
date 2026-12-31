import 'package:venera/foundation/favorites_filter.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/local.dart';

/// Keyword match: every whitespace token must appear in some
/// field (title/subtitle/tags/source), case/OpenCC-insensitive.
bool libraryKeywordMatches(Iterable<String?> fields, String keyword) {
  final tokens = keyword
      .trim()
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .map(normalizeTagKey)
      .toList();
  if (tokens.isEmpty) return true;
  final haystack = fields.whereType<String>().map(normalizeTagKey).join('\n');
  return tokens.every(haystack.contains);
}

List<History> filterHistory(
  List<History> items, {
  String keyword = '',
  String? sourceKey,
}) => [
  for (final h in items)
    if ((sourceKey == null || h.sourceKey == sourceKey) &&
        libraryKeywordMatches([h.title, h.subtitle, h.sourceKey], keyword))
      h,
];

List<LocalComic> filterLocalComics(
  List<LocalComic> items, {
  String keyword = '',
  String? sourceKey,
}) => [
  for (final c in items)
    if ((sourceKey == null || c.sourceKey == sourceKey) &&
        libraryKeywordMatches([
          c.title,
          c.subtitle,
          c.sourceKey,
          ...c.tags,
        ], keyword))
      c,
];

List<String> librarySourceKeys(Iterable<String> keys) =>
    keys.toSet().toList()..sort();
