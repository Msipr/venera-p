import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/widgets.dart' show ChangeNotifier;
import 'package:flutter_saf/flutter_saf.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/network/download.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/utils/io.dart';

import 'app.dart';
import 'history.dart';

class LocalComic with HistoryMixin implements Comic {
  @override
  final String id;

  @override
  final String title;

  @override
  final String subtitle;

  @override
  final List<String> tags;

  /// The name of the directory where the comic is stored
  final String directory;

  /// key: chapter id, value: chapter title
  ///
  /// chapter id is the name of the directory in `LocalManager.path/$directory`
  final ComicChapters? chapters;

  bool get hasChapters => chapters != null;

  /// relative path to the cover image
  @override
  final String cover;

  final ComicType comicType;

  final List<String> downloadedChapters;

  final DateTime createdAt;

  const LocalComic({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.tags,
    required this.directory,
    required this.chapters,
    required this.cover,
    required this.comicType,
    required this.downloadedChapters,
    required this.createdAt,
  });

  LocalComic.fromRow(Row row)
    : id = row[0] as String,
      title = row[1] as String,
      subtitle = row[2] as String,
      tags = List.from(jsonDecode(row[3] as String)),
      directory = row[4] as String,
      chapters = ComicChapters.fromJsonOrNull(jsonDecode(row[5] as String)),
      cover = row[6] as String,
      comicType = ComicType(row[7] as int),
      downloadedChapters = List.from(jsonDecode(row[8] as String)),
      createdAt = DateTime.fromMillisecondsSinceEpoch(row[9] as int);

  File get coverFile => File(FilePath.join(baseDir, cover));

  String get baseDir => (directory.contains('/') || directory.contains('\\'))
      ? directory
      : FilePath.join(LocalManager().path, directory);

  @override
  String get description => "";

  @override
  String get sourceKey =>
      comicType == ComicType.local ? "local" : comicType.sourceKey;

  @override
  Map<String, dynamic> toJson() {
    return {
      "title": title,
      "cover": cover,
      "id": id,
      "subTitle": subtitle,
      "tags": tags,
      "description": description,
      "sourceKey": sourceKey,
      "chapters": chapters?.toJson(),
    };
  }

  @override
  int? get maxPage => null;

  void read() {
    var history = HistoryManager().find(id, comicType);
    int? firstDownloadedChapter;
    int? firstDownloadedChapterGroup;
    if (downloadedChapters.isNotEmpty && chapters != null) {
      final chapters = this.chapters!;
      if (chapters.isGrouped) {
        for (int i = 0; i < chapters.groupCount; i++) {
          var group = chapters.getGroupByIndex(i);
          var keys = group.keys.toList();
          for (int j = 0; j < keys.length; j++) {
            var chapterId = keys[j];
            if (downloadedChapters.contains(chapterId)) {
              firstDownloadedChapter = j + 1;
              firstDownloadedChapterGroup = i + 1;
              break;
            }
          }
        }
      } else {
        var keys = chapters.allChapters.keys;
        for (int i = 0; i < keys.length; i++) {
          if (downloadedChapters.contains(keys.elementAt(i))) {
            firstDownloadedChapter = i + 1;
            break;
          }
        }
      }
    }
    App.rootContext.to(
      () => Reader(
        type: comicType,
        cid: id,
        name: title,
        chapters: chapters,
        initialChapter: history?.ep ?? firstDownloadedChapter,
        initialPage: history?.page,
        initialChapterGroup: history?.group ?? firstDownloadedChapterGroup,
        history: history ?? History.fromModel(model: this, ep: 0, page: 0),
        author: subtitle,
        tags: tags,
      ),
    );
  }

  @override
  HistoryType get historyType => comicType;

  @override
  String? get subTitle => subtitle;

  @override
  String? get language => null;

  @override
  String? get favoriteId => null;

  @override
  double? get stars => null;
}

class LocalManager with ChangeNotifier {
  static const int kDatabaseVersion = 2;

  static LocalManager? _instance;

  LocalManager._();

  factory LocalManager() {
    return _instance ??= LocalManager._();
  }

  late Database _db;
  Database get db => _db;

  final Set<String> _pendingChapterUpdates = <String>{};

  /// path to the directory where all the comics are stored
  late String path;

  Directory get directory => Directory(path);

  void _checkNoMedia() {
    if (App.isAndroid) {
      var file = File(FilePath.join(path, '.nomedia'));
      if (!file.existsSync()) {
        file.createSync();
      }
    }
  }

  // return error message if failed
  Future<String?> setNewPath(String newPath) async {
    var newDir = Directory(newPath);
    if (!await newDir.exists()) {
      return "Directory does not exist";
    }
    if (!await newDir.list().isEmpty) {
      return "Directory is not empty";
    }
    try {
      await copyDirectoryIsolate(directory, newDir);
      await File(
        FilePath.join(App.dataPath, 'local_path'),
      ).writeAsString(newPath);
    } catch (e, s) {
      Log.error("IO", e, s);
      return e.toString();
    }
    await directory.deleteContents(recursive: true);
    path = newPath;
    _checkNoMedia();
    return null;
  }

  Future<String> findDefaultPath() async {
    if (App.isAndroid) {
      var external = await getExternalStorageDirectories();
      if (external != null && external.isNotEmpty) {
        return FilePath.join(external.first.path, 'local');
      } else {
        return FilePath.join(App.dataPath, 'local');
      }
    } else if (App.isIOS) {
      var oldPath = FilePath.join(App.dataPath, 'local');
      if (Directory(oldPath).existsSync() &&
          Directory(oldPath).listSync().isNotEmpty) {
        return oldPath;
      } else {
        var directory = await getApplicationDocumentsDirectory();
        return FilePath.join(directory.path, 'local');
      }
    } else {
      return FilePath.join(App.dataPath, 'local');
    }
  }

  Future<void> _checkPathValidation() async {
    var testFile = File(FilePath.join(path, 'venera_test'));
    try {
      testFile.createSync();
      testFile.deleteSync();
    } catch (e) {
      Log.error(
        "IO",
        "Failed to create test file in local path: $e\nUsing default path instead.",
      );
      path = await findDefaultPath();
    }
  }

  Future<void> init() async {
    _db = sqlite3.open('${App.dataPath}/local.db');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS comics (
        id TEXT NOT NULL,
        title TEXT NOT NULL,
        subtitle TEXT NOT NULL,
        tags TEXT NOT NULL,
        directory TEXT NOT NULL,
        chapters TEXT NOT NULL,
        cover TEXT NOT NULL,
        comic_type INTEGER NOT NULL,
        downloadedChapters TEXT NOT NULL,
        created_at INTEGER,
        PRIMARY KEY (id, comic_type)
      );
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS custom_tags (
        source_key TEXT NOT NULL,
        comic_id TEXT NOT NULL,
        tag TEXT NOT NULL,
        category_key TEXT,
        PRIMARY KEY (source_key, comic_id, tag)
      );
    ''');
    // Ensure older databases get the new column
    try {
      _db.execute('ALTER TABLE custom_tags ADD COLUMN category_key TEXT;');
    } catch (e) {
      // ignore if column already exists
    }
    _db.execute('''
      CREATE TABLE IF NOT EXISTS known_tags (
        source_key TEXT NOT NULL,
        tag TEXT NOT NULL,
        PRIMARY KEY (source_key, tag)
      );
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS source_category_dimensions (
        source_key TEXT NOT NULL,
        category_key TEXT NOT NULL,
        dimension TEXT NOT NULL,
        PRIMARY KEY (source_key, category_key)
      );
    ''');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS source_category_cache (
        source_key TEXT PRIMARY KEY,
        data TEXT,
        genre_key TEXT
      );
    ''');
    // Ensure older databases get the new column
    try {
      _db.execute(
        'ALTER TABLE source_category_cache ADD COLUMN genre_key TEXT;',
      );
    } catch (e) {
      // ignore if column already exists
    }
    // Reading and tag statistics tables
    _db.execute('''
      CREATE TABLE IF NOT EXISTS reading_stats (
        source_key TEXT NOT NULL,
        comic_id TEXT NOT NULL,
        total_seconds INTEGER NOT NULL,
        last_read_at INTEGER,
        PRIMARY KEY (source_key, comic_id)
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS reading_sessions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        source_key TEXT NOT NULL,
        comic_id TEXT NOT NULL,
        seconds INTEGER NOT NULL,
        last_read_at INTEGER,
        tags_snapshot TEXT
      );
    ''');

    _db.execute('''
      CREATE INDEX IF NOT EXISTS idx_reading_sessions_source_time
      ON reading_sessions (source_key, last_read_at);
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS tag_stats (
        source_key TEXT NOT NULL,
        tag TEXT NOT NULL,
        total_seconds INTEGER NOT NULL,
        comic_count INTEGER NOT NULL,
        PRIMARY KEY (source_key, tag)
      );
    ''');

    _db.execute('''
      CREATE TABLE IF NOT EXISTS tag_comic_seen (
        source_key TEXT NOT NULL,
        tag TEXT NOT NULL,
        comic_id TEXT NOT NULL,
        PRIMARY KEY (source_key, tag, comic_id)
      );
    ''');
    final dbVersion =
        _db.select('PRAGMA user_version;').first['user_version'] as int? ?? 0;
    if (dbVersion < kDatabaseVersion) {
      _db.execute('''
        CREATE TABLE IF NOT EXISTS comic_backgrounds (
          id TEXT PRIMARY KEY,
          comic_id TEXT NOT NULL,
          source_key TEXT NOT NULL,
          file_name TEXT NOT NULL,
          cache_file_name TEXT,
          crop_left REAL NOT NULL DEFAULT 0.0,
          crop_top REAL NOT NULL DEFAULT 0.0,
          crop_right REAL NOT NULL DEFAULT 1.0,
          crop_bottom REAL NOT NULL DEFAULT 1.0,
          focal_x REAL NOT NULL DEFAULT 0.5,
          focal_y REAL NOT NULL DEFAULT 0.5,
          scale REAL NOT NULL DEFAULT 1.0,
          is_selected INTEGER NOT NULL DEFAULT 0,
          created_at INTEGER NOT NULL
        );
      ''');

      _db.execute('''
        CREATE INDEX IF NOT EXISTS idx_comic_backgrounds_cid
        ON comic_backgrounds (source_key, comic_id);
      ''');
      _db.execute('PRAGMA user_version = $kDatabaseVersion;');
    } else {
      _db.execute('''
        CREATE INDEX IF NOT EXISTS idx_comic_backgrounds_cid
        ON comic_backgrounds (source_key, comic_id);
      ''');
    }
    if (File(FilePath.join(App.dataPath, 'local_path')).existsSync()) {
      path = File(FilePath.join(App.dataPath, 'local_path')).readAsStringSync();
      if (!directory.existsSync()) {
        path = await findDefaultPath();
      }
    } else {
      path = await findDefaultPath();
    }
    try {
      if (!directory.existsSync()) {
        await directory.create();
      }
    } catch (e, s) {
      Log.error("IO", "Failed to create local folder: $e", s);
    }
    _checkPathValidation();
    _checkNoMedia();
    await ComicSourceManager().ensureInit();
    restoreDownloadingTasks();
  }

  String findValidId(ComicType type) {
    final res = _db.select(
      '''
      SELECT id FROM comics WHERE comic_type = ?
      ORDER BY CAST(id AS INTEGER) DESC
      LIMIT 1;
      ''',
      [type.value],
    );
    if (res.isEmpty) {
      return '1';
    }
    return (int.parse((res.first[0])) + 1).toString();
  }

  Future<void> add(LocalComic comic, [String? id]) async {
    var old = find(id ?? comic.id, comic.comicType);
    var downloaded = comic.downloadedChapters;
    if (old != null) {
      downloaded.addAll(old.downloadedChapters);
    }
    _db.execute(
      'INSERT OR REPLACE INTO comics VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);',
      [
        id ?? comic.id,
        comic.title,
        comic.subtitle,
        jsonEncode(comic.tags),
        comic.directory,
        jsonEncode(comic.chapters),
        comic.cover,
        comic.comicType.value,
        jsonEncode(downloaded),
        comic.createdAt.millisecondsSinceEpoch,
      ],
    );
    notifyListeners();
  }

  Future<void> updateComicTags(
    String id,
    ComicType comicType,
    List<String> tags,
  ) async {
    if (comicType != ComicType.local) {
      return;
    }
    _db.execute('UPDATE comics SET tags = ? WHERE id = ? AND comic_type = ?;', [
      jsonEncode(tags),
      id,
      comicType.value,
    ]);
    notifyListeners();
  }

  List<String> getCustomTags(String sourceKey, String comicId) {
    final res = _db.select(
      'SELECT tag FROM custom_tags WHERE source_key = ? AND comic_id = ? ORDER BY tag;',
      [sourceKey, comicId],
    );
    return res.map((row) => row['tag'] as String).toList();
  }

  List<String> getMergedTags(
    String sourceKey,
    String comicId,
    List<String> originalTags,
  ) {
    final merged = <String>{};
    for (final tag in originalTags) {
      final clean = tag.trim();
      if (clean.isNotEmpty) {
        merged.add(clean);
      }
    }
    for (final tag in getCustomTags(sourceKey, comicId)) {
      final clean = tag.trim();
      if (clean.isNotEmpty) {
        merged.add(clean);
      }
    }
    return merged.toList()..sort();
  }

  Future<void> recordKnownTags(String sourceKey, Iterable<String> tags) async {
    final deduped = <String>{};
    for (final tag in tags) {
      final clean = tag.trim();
      if (clean.isNotEmpty) {
        deduped.add(clean);
      }
    }
    if (deduped.isEmpty) {
      return;
    }
    for (final tag in deduped) {
      _db.execute(
        'INSERT OR IGNORE INTO known_tags(source_key, tag) VALUES (?, ?);',
        [sourceKey, tag],
      );
    }
  }

  Future<void> cacheCategoryData(String sourceKey) async {
    await ComicSourceManager().ensureInit();
    final source = ComicSource.find(sourceKey);
    if (source == null) return;
    final cd = source.categoryData;
    if (cd == null) {
      _db.execute('DELETE FROM source_category_cache WHERE source_key = ?;', [
        sourceKey,
      ]);
      return;
    }
    final parts = [];
    for (final part in cd.categories) {
      final labels = part.categories.map((ci) => ci.label).toList();
      parts.add({'title': part.title, 'labels': labels});
    }
    final data = {'title': cd.title, 'parts': parts};
    // Preserve existing genre_key if present
    final existing = _db.select(
      'SELECT genre_key FROM source_category_cache WHERE source_key = ? LIMIT 1;',
      [sourceKey],
    );
    String? genreKey;
    if (existing.isNotEmpty) {
      genreKey = existing.first['genre_key'] as String?;
    }
    _db.execute(
      'INSERT OR REPLACE INTO source_category_cache(source_key, data, genre_key) VALUES (?, ?, ?);',
      [sourceKey, jsonEncode(data), genreKey],
    );
  }

  String? getGenreKey(String sourceKey) {
    final rows = _db.select(
      'SELECT genre_key FROM source_category_cache WHERE source_key = ? LIMIT 1;',
      [sourceKey],
    );
    if (rows.isEmpty) return null;
    return rows.first['genre_key'] as String?;
  }

  void setGenreKey(String sourceKey, String? genreKey) {
    final existing = _db.select(
      'SELECT 1 FROM source_category_cache WHERE source_key = ? LIMIT 1;',
      [sourceKey],
    );
    if (existing.isEmpty) {
      _db.execute(
        'INSERT INTO source_category_cache(source_key, data, genre_key) VALUES (?, ?, ?);',
        [
          sourceKey,
          jsonEncode({'title': '', 'parts': []}),
          genreKey,
        ],
      );
    } else {
      _db.execute(
        'UPDATE source_category_cache SET genre_key = ? WHERE source_key = ?;',
        [genreKey, sourceKey],
      );
    }
  }

  /// Infer genre key for a source based on a sample ComicDetails.tags map.
  /// Heuristic: pick the namespace whose values overlap most with the source's category labels.
  Future<void> inferAndCacheGenreKey(
    String sourceKey,
    Map<String, List<String>> tagsMap,
  ) async {
    await ComicSourceManager().ensureInit();
    final cached = getCachedCategoryForSource(sourceKey);
    if (cached.isEmpty) return;
    // collect labels
    final parts = cached['parts'] as List? ?? [];
    final labels = <String>{};
    for (final p in parts) {
      if (p is Map && p['labels'] is List) {
        for (final l in List<String>.from(p['labels'])) {
          labels.add(l);
        }
      }
    }
    if (labels.isEmpty) return;
    String? bestKey;
    int bestScore = 0;
    for (final entry in tagsMap.entries) {
      final key = entry.key;
      final values = entry.value;
      var score = 0;
      for (final v in values) {
        if (labels.contains(v)) score++;
      }
      if (score > bestScore) {
        bestScore = score;
        bestKey = key;
      }
    }
    if (bestKey != null && bestScore > 0) {
      setGenreKey(sourceKey, bestKey);
    }
  }

  Map<String, dynamic> getCachedCategoryForSource(String sourceKey) {
    final rows = _db.select(
      'SELECT data FROM source_category_cache WHERE source_key = ? LIMIT 1;',
      [sourceKey],
    );
    if (rows.isEmpty) return {};
    final data = rows.first['data'] as String;
    try {
      return jsonDecode(data) as Map<String, dynamic>;
    } catch (e) {
      return {};
    }
  }

  Map<String, List<Map<String, dynamic>>> getAllCachedCategories() {
    final res = <String, List<Map<String, dynamic>>>{};
    final rows = _db.select(
      'SELECT source_key, data FROM source_category_cache;',
    );
    for (final row in rows) {
      final key = row['source_key'] as String;
      final data = row['data'] as String;
      try {
        final parsed = jsonDecode(data) as Map<String, dynamic>;
        final parts = <Map<String, dynamic>>[];
        if (parsed['parts'] is List) {
          for (final p in parsed['parts']) {
            parts.add({
              'title': p['title'],
              'labels': List<String>.from(p['labels'] ?? []),
            });
          }
        }
        res[key] = parts;
      } catch (e) {
        res[key] = [];
      }
    }
    return res;
  }

  Future<void> refreshAllSourceCategoryCache() async {
    await ComicSourceManager().ensureInit();
    for (final s in ComicSource.all()) {
      await cacheCategoryData(s.key);
    }
  }

  List<String> getKnownTags(String sourceKey) {
    final rows = _db.select(
      'SELECT tag FROM known_tags WHERE source_key = ? ORDER BY tag;',
      [sourceKey],
    );
    final result = <String>{};
    for (final row in rows) {
      final tag = (row['tag'] as String).trim();
      if (tag.isNotEmpty) {
        result.add(tag);
      }
    }
    final customRows = _db.select(
      'SELECT DISTINCT tag FROM custom_tags WHERE source_key = ? ORDER BY tag;',
      [sourceKey],
    );
    for (final row in customRows) {
      final tag = (row['tag'] as String).trim();
      if (tag.isNotEmpty) {
        result.add(tag);
      }
    }
    return result.toList()..sort();
  }

  Future<void> addCustomTags(
    String sourceKey,
    String comicId,
    Iterable<String> tags, {
    String? categoryKey,
  }) async {
    final deduped = <String>{};
    for (final tag in tags) {
      final clean = tag.trim();
      if (clean.isNotEmpty) {
        deduped.add(clean);
      }
    }
    if (deduped.isEmpty) {
      return;
    }
    for (final tag in deduped) {
      _db.execute(
        'INSERT OR IGNORE INTO custom_tags(source_key, comic_id, tag, category_key) VALUES (?, ?, ?, ?);',
        [sourceKey, comicId, tag, categoryKey],
      );
      _db.execute(
        'INSERT OR IGNORE INTO known_tags(source_key, tag) VALUES (?, ?);',
        [sourceKey, tag],
      );
    }
    notifyListeners();
  }

  Future<void> removeCustomTag(
    String sourceKey,
    String comicId,
    String tag,
  ) async {
    _db.execute(
      'DELETE FROM custom_tags WHERE source_key = ? AND comic_id = ? AND tag = ?;',
      [sourceKey, comicId, tag],
    );
    notifyListeners();
  }

  Future<void> setCategoryDimension(
    String sourceKey,
    String categoryKey,
    String dimension,
  ) async {
    _db.execute(
      'INSERT OR REPLACE INTO source_category_dimensions(source_key, category_key, dimension) VALUES (?, ?, ?);',
      [sourceKey, categoryKey, dimension],
    );
    notifyListeners();
  }

  Future<void> deleteDimension(String dimension) async {
    _db.execute(
      "UPDATE source_category_dimensions SET dimension = 'none' WHERE dimension = ?;",
      [dimension],
    );
    notifyListeners();
  }

  Future<void> renameDimension(String oldName, String newName) async {
    _db.execute(
      'UPDATE source_category_dimensions SET dimension = ? WHERE dimension = ?;',
      [newName, oldName],
    );
    notifyListeners();
  }

  String? getCategoryDimension(String sourceKey, String categoryKey) {
    final rows = _db.select(
      'SELECT dimension FROM source_category_dimensions WHERE source_key = ? AND category_key = ? LIMIT 1;',
      [sourceKey, categoryKey],
    );
    if (rows.isEmpty) return null;
    return rows.first['dimension'] as String?;
  }

  Map<String, String> getCategoryDimensions(String sourceKey) {
    final rows = _db.select(
      'SELECT category_key, dimension FROM source_category_dimensions WHERE source_key = ? ORDER BY category_key;',
      [sourceKey],
    );
    final result = <String, String>{};
    for (final row in rows) {
      final categoryKey = row['category_key'] as String?;
      final dimension = row['dimension'] as String?;
      if (categoryKey != null && dimension != null) {
        result[categoryKey] = dimension;
      }
    }
    return result;
  }

  List<String> getAllDefinedDimensions() {
    final rows = _db.select(
      'SELECT DISTINCT dimension FROM source_category_dimensions WHERE dimension NOT IN (?, ?, ?) ORDER BY dimension COLLATE NOCASE;',
      ['none', 'genre', 'region'],
    );
    return rows
        .map((row) => row['dimension'] as String)
        .where((value) => value.trim().isNotEmpty)
        .toList();
  }

  List<String> getCustomTagsForCategory(
    String sourceKey,
    String comicId,
    String? categoryKey,
  ) {
    final res = categoryKey == null
        ? _db.select(
            'SELECT tag FROM custom_tags WHERE source_key = ? AND comic_id = ? AND category_key IS NULL ORDER BY tag;',
            [sourceKey, comicId],
          )
        : _db.select(
            'SELECT tag FROM custom_tags WHERE source_key = ? AND comic_id = ? AND category_key = ? ORDER BY tag;',
            [sourceKey, comicId, categoryKey],
          );
    return res.map((row) => row['tag'] as String).toList();
  }

  bool isTypeCategoryField(String key, String title) {
    final normalizedKey = key.toLowerCase();
    final normalizedTitle = title.toLowerCase();
    const keywords = [
      '类',
      'type',
      '标',
      'tag',
      '题',
      'genre',
      '分',
      'cat',
      '主题',
      'theme',
      '风格',
    ];
    for (final keyword in keywords) {
      if (normalizedKey.contains(keyword) ||
          normalizedTitle.contains(keyword)) {
        return true;
      }
    }
    return false;
  }

  Map<String, List<String>> getCategorizedTagsForStats(
    String sourceKey,
    String comicId,
    Map<String, List<String>> tagsMap,
  ) {
    final merged = <String, List<String>>{};
    for (final entry in tagsMap.entries) {
      final key = entry.key.trim();
      if (key.isEmpty) continue;
      final values = <String>[];
      for (final tag in entry.value) {
        final clean = tag.trim();
        if (clean.isNotEmpty) values.add(clean);
      }
      if (values.isNotEmpty) {
        merged[key] = values;
      }
    }

    final genreKey = getGenreKey(sourceKey);
    final fallbackKey = genreKey != null && genreKey.trim().isNotEmpty
        ? genreKey.trim()
        : (merged.keys.isNotEmpty ? merged.keys.first : 'genre');

    final rows = _db.select(
      'SELECT tag, category_key FROM custom_tags WHERE source_key = ? AND comic_id = ? ORDER BY tag;',
      [sourceKey, comicId],
    );
    for (final row in rows) {
      final tag = (row['tag'] as String?)?.trim() ?? '';
      if (tag.isEmpty) continue;
      final categoryKey = (row['category_key'] as String?)?.trim();
      final key = categoryKey != null && categoryKey.isNotEmpty
          ? categoryKey
          : fallbackKey;
      final list = merged.putIfAbsent(key, () => <String>[]);
      if (!list.contains(tag)) {
        list.add(tag);
      }
    }
    return merged;
  }

  static List<String> mergeStatTags(
    Map<String, List<String>> tagsMap, {
    String? genreKey,
    Iterable<String>? customTags,
  }) {
    final selected = <String>{};
    final values = genreKey == null
        ? tagsMap.values.expand((v) => v)
        : tagsMap[genreKey] ?? const <String>[];
    for (final String t in values) {
      final clean = t.trim();
      if (clean.isNotEmpty) selected.add(clean);
    }
    for (final String tag in customTags ?? const <String>[]) {
      final clean = tag.trim();
      if (clean.isNotEmpty) selected.add(clean);
    }
    return selected.toList()..sort();
  }

  /// Return the tags that should be used for statistics for a given comic.
  /// For non-local sources, this returns values from the genre namespace only,
  /// plus custom tags whose `category_key` equals the genre key.
  /// For local comics (source_key == 'local'), return the flattened tags list.
  Future<List<String>> getTagsForStats(
    String sourceKey,
    String comicId,
    Map<String, List<String>> tagsMap,
  ) async {
    if (sourceKey == 'local') {
      // For local comics, tagsMap may be empty or namespace-less. Flatten all values.
      final res = <String>{};
      for (final v in tagsMap.values) {
        for (final t in v) {
          final clean = t.trim();
          if (clean.isNotEmpty) res.add(clean);
        }
      }
      return res.toList()..sort();
    }

    String? genreKey = getGenreKey(sourceKey);
    if (genreKey == null) {
      // try to infer from this comic's tags and await it so subsequent code can use the cached result
      await inferAndCacheGenreKey(sourceKey, tagsMap);
      genreKey = getGenreKey(sourceKey);
    }

    final rows = _db.select(
      'SELECT tag FROM custom_tags WHERE source_key = ? AND comic_id = ? AND (category_key = ? OR category_key IS NULL) ORDER BY tag;',
      [sourceKey, comicId, genreKey],
    );
    final customTags = rows.map((row) => row['tag'] as String).toList();
    return mergeStatTags(tagsMap, genreKey: genreKey, customTags: customTags);
  }

  void remove(String id, ComicType comicType) async {
    _db.execute('DELETE FROM comics WHERE id = ? AND comic_type = ?;', [
      id,
      comicType.value,
    ]);
    _db.execute(
      'DELETE FROM custom_tags WHERE comic_id = ? AND source_key = ?;',
      [id, comicType.sourceKey],
    );
    notifyListeners();
  }

  void removeComic(LocalComic comic) {
    remove(comic.id, comic.comicType);
    notifyListeners();
  }

  List<LocalComic> getComics(LocalSortType sortType) {
    var res = _db.select('''
      SELECT * FROM comics
      ORDER BY
        ${sortType.value == 'name' ? 'title' : 'created_at'}
        ${sortType.value == 'time_asc' ? 'ASC' : 'DESC'}
      ;
    ''');
    return res.map((row) => LocalComic.fromRow(row)).toList();
  }

  LocalComic? find(String id, ComicType comicType) {
    if (path.isEmpty) return null;
    try {
      final res = _db.select(
        'SELECT * FROM comics WHERE id = ? AND comic_type = ?;',
        [id, comicType.value],
      );
      if (res.isEmpty) {
        return null;
      }
      return LocalComic.fromRow(res.first);
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    super.dispose();
    _db.dispose();
  }

  List<LocalComic> getRecent() {
    if (path.isEmpty) return const [];
    try {
      final res = _db.select('''
        SELECT * FROM comics
        ORDER BY created_at DESC
        LIMIT 20;
      ''');
      return res.map((row) => LocalComic.fromRow(row)).toList();
    } catch (_) {
      return const [];
    }
  }

  int get count {
    final res = _db.select('''
      SELECT COUNT(*) FROM comics;
    ''');
    return res.first[0] as int;
  }

  /// Find a local comic by its stored relative cover value (bare file
  /// name or relative path), for resolving cover references that lost
  /// their comic identity (favorites/history/tabs storing just the
  /// file name).
  LocalComic? findByCover(String cover) {
    if (path.isEmpty || cover.isEmpty) return null;
    try {
      final esc = cover
          .replaceAll(r'\', r'\\')
          .replaceAll('%', r'\%')
          .replaceAll('_', r'\_');
      final res = _db.select(
        "SELECT * FROM comics WHERE cover = ? OR cover LIKE ? ESCAPE '\\' LIMIT 3;",
        [cover, '%/$esc'],
      );
      // Ambiguous (e.g. many cover.jpg): refuse rather than show
      // another comic's cover.
      if (res.length != 1) return null;
      return LocalComic.fromRow(res.first);
    } catch (_) {
      return null;
    }
  }

  LocalComic? findByName(String name) {
    final res = _db.select(
      '''
      SELECT * FROM comics
      WHERE title = ? OR directory = ?;
    ''',
      [name, name],
    );
    if (res.isEmpty) {
      return null;
    }
    return LocalComic.fromRow(res.first);
  }

  List<LocalComic> search(String keyword) {
    final res = _db.select(
      '''
      SELECT * FROM comics
      WHERE title LIKE ? OR tags LIKE ? OR subtitle LIKE ?
      ORDER BY created_at DESC;
    ''',
      ['%$keyword%', '%$keyword%', '%$keyword%'],
    );
    return res.map((row) => LocalComic.fromRow(row)).toList();
  }

  Future<List<String>> getImages(String id, ComicType type, Object ep) async {
    if (ep is! String && ep is! int) {
      throw "Invalid ep";
    }
    var comic = find(id, type) ?? (throw "Comic Not Found");
    var directory = Directory(comic.baseDir);
    if (comic.hasChapters) {
      var cid = ep is int
          ? comic.chapters!.ids.elementAt(ep - 1)
          : (ep as String);
      cid = getChapterDirectoryName(cid);
      directory = Directory(FilePath.join(directory.path, cid));
    }
    var files = <File>[];
    await for (var entity in directory.list()) {
      if (entity is File) {
        // Do not exclude comic.cover, since it may be the first page of the chapter.
        // A file with name starting with 'cover.' is not a comic page.
        if (entity.name.startsWith('cover.')) {
          continue;
        }
        //Hidden file in some file system
        if (entity.name.startsWith('.')) {
          continue;
        }
        if (!isImportableImage(entity.path)) continue;
        files.add(entity);
      }
    }
    files.sort((a, b) {
      var ai = int.tryParse(a.name.split('.').first);
      var bi = int.tryParse(b.name.split('.').first);
      if (ai != null && bi != null) {
        return ai.compareTo(bi);
      }
      return a.name.compareTo(b.name);
    });
    return files.map((e) => "file://${e.path}").toList();
  }

  bool isDownloaded(
    String id,
    ComicType type, [
    int? ep,
    ComicChapters? chapters,
  ]) {
    var comic = find(id, type);
    if (comic == null) return false;
    if (comic.chapters == null || ep == null) return true;
    if (chapters != null) {
      if (comic.chapters?.length != chapters.length) {
        // update
        final updateKey = '${comic.id}@${comic.comicType.value}';
        if (!_pendingChapterUpdates.contains(updateKey)) {
          _pendingChapterUpdates.add(updateKey);
          Future.microtask(() async {
            try {
              await add(
                LocalComic(
                  id: comic.id,
                  title: comic.title,
                  subtitle: comic.subtitle,
                  tags: comic.tags,
                  directory: comic.directory,
                  chapters: chapters,
                  cover: comic.cover,
                  comicType: comic.comicType,
                  downloadedChapters: comic.downloadedChapters,
                  createdAt: comic.createdAt,
                ),
              );
            } finally {
              _pendingChapterUpdates.remove(updateKey);
            }
          });
        }
      }
    }
    return comic.downloadedChapters.contains(
      (chapters ?? comic.chapters)!.ids.elementAtOrNull(ep - 1),
    );
  }

  List<DownloadTask> downloadingTasks = [];

  bool isDownloading(String id, ComicType type) {
    return downloadingTasks.any(
      (element) => element.id == id && element.comicType == type,
    );
  }

  Future<Directory> findValidDirectory(
    String id,
    ComicType type,
    String name,
  ) async {
    var comic = find(id, type);
    if (comic != null) {
      return Directory(FilePath.join(path, comic.directory));
    }
    const comicDirectoryMaxLength = 80;
    if (name.length > comicDirectoryMaxLength) {
      name = name.substring(0, comicDirectoryMaxLength);
    }
    var dir = findValidDirectoryName(path, name);
    return Directory(FilePath.join(path, dir)).create().then((value) => value);
  }

  void completeTask(DownloadTask task) {
    add(task.toLocalComic());
    downloadingTasks.remove(task);
    notifyListeners();
    saveCurrentDownloadingTasks();
    downloadingTasks.firstOrNull?.resume();
  }

  void removeTask(DownloadTask task) {
    downloadingTasks.remove(task);
    notifyListeners();
    saveCurrentDownloadingTasks();
  }

  void moveToFirst(DownloadTask task) {
    if (downloadingTasks.first != task) {
      var shouldResume = !downloadingTasks.first.isPaused;
      downloadingTasks.first.pause();
      downloadingTasks.remove(task);
      downloadingTasks.insert(0, task);
      notifyListeners();
      saveCurrentDownloadingTasks();
      if (shouldResume) {
        downloadingTasks.first.resume();
      }
    }
  }

  Future<void> saveCurrentDownloadingTasks() async {
    var tasks = downloadingTasks.map((e) => e.toJson()).toList();
    await File(
      FilePath.join(App.dataPath, 'downloading_tasks.json'),
    ).writeAsString(jsonEncode(tasks));
  }

  void restoreDownloadingTasks() {
    var file = File(FilePath.join(App.dataPath, 'downloading_tasks.json'));
    if (file.existsSync()) {
      try {
        var tasks = jsonDecode(file.readAsStringSync());
        for (var e in tasks) {
          var task = DownloadTask.fromJson(e);
          if (task != null) {
            downloadingTasks.add(task);
          }
        }
      } catch (e) {
        file.delete();
        Log.error("LocalManager", "Failed to restore downloading tasks: $e");
      }
    }
  }

  void addTask(DownloadTask task) {
    downloadingTasks.add(task);
    notifyListeners();
    saveCurrentDownloadingTasks();
    downloadingTasks.first.resume();
  }

  /// Checks whether a comic's directory can be safely deleted recursively.
  /// Returns the resolved directory if safe, or `null` if deletion is rejected.
  static Directory? safeComicDeletionDir(String rootPath, LocalComic c) {
    final rawDir = c.directory;
    if (rawDir.trim().isEmpty) {
      Log.warning(
        "LocalManager",
        "Rejected comic directory deletion: directory path is empty (id: ${c.id})",
      );
      return null;
    }

    if (rawDir == '.') {
      Log.warning(
        "LocalManager",
        "Rejected comic directory deletion: directory path is '.' (id: ${c.id})",
      );
      return null;
    }

    final segments = p.split(rawDir);
    if (segments.contains('..') || segments.contains('.')) {
      Log.warning(
        "LocalManager",
        "Rejected comic directory deletion: directory path contains '..' or '.' segments (id: ${c.id})",
      );
      return null;
    }

    final targetPath = (rawDir.contains('/') || rawDir.contains('\\'))
        ? rawDir
        : p.join(rootPath, rawDir);
    final normalizedTarget = p.canonicalize(targetPath);
    final normalizedRoot = p.canonicalize(rootPath);

    if (!p.isWithin(normalizedRoot, normalizedTarget) ||
        normalizedTarget == normalizedRoot) {
      Log.warning(
        "LocalManager",
        "Rejected comic directory deletion: path is not strictly within root (id: ${c.id})",
      );
      return null;
    }

    final dir = Directory(targetPath);
    if (!dir.existsSync()) {
      return null;
    }

    String resolvedRoot;
    try {
      resolvedRoot = p.canonicalize(
        Directory(rootPath).resolveSymbolicLinksSync(),
      );
    } catch (_) {
      resolvedRoot = normalizedRoot;
    }

    try {
      final realPath = p.canonicalize(dir.resolveSymbolicLinksSync());
      if (!p.isWithin(resolvedRoot, realPath) || realPath == resolvedRoot) {
        Log.warning(
          "LocalManager",
          "Rejected comic directory deletion: resolved path is not strictly within root (id: ${c.id})",
        );
        return null;
      }
      return Directory(realPath);
    } catch (e) {
      Log.warning(
        "LocalManager",
        "Rejected comic directory deletion: failed to resolve symbolic links (id: ${c.id}): $e",
      );
      return null;
    }
  }


  Future<void> renameComic(LocalComic c, String title) async {
    title = title.trim();
    if (title.isEmpty) throw 'Title cannot be empty';
    _db.execute('UPDATE comics SET title = ? WHERE id = ? AND comic_type = ?;',
        [title, c.id, c.comicType.value]);
    notifyListeners();
  }

  static const importImageExts = {
    'jpg','jpeg','png','gif','webp','bmp','avif','heic','heif','tif','tiff'
  };
  static bool isImportableImage(String path) =>
      importImageExts.contains(path.split('.').last.toLowerCase());

  Future<void> _importQueue = Future.value();

  /// Serialized: concurrent imports cannot race for directory/id.
  Future<LocalComic> importImages({
    required String title,
    required List<String> sourcePaths,
    int coverIndex = 0,
    void Function(int done, int total)? onProgress,
  }) {
    final run = _importQueue.then((_) => _importImages(
        title: title, sourcePaths: sourcePaths,
        coverIndex: coverIndex, onProgress: onProgress));
    _importQueue = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<LocalComic> _importImages({
    required String title,
    required List<String> sourcePaths,
    int coverIndex = 0,
    void Function(int done, int total)? onProgress,
  }) async {
    title = title.trim();
    if (title.isEmpty) throw 'Title cannot be empty';
    final unsupported =
        sourcePaths.where((e) => !isImportableImage(e)).toList();
    if (unsupported.isNotEmpty) {
      throw 'Unsupported image format: ${unsupported.map((e) => e.split('/').last).join(', ')}';
    }
    if (sourcePaths.isEmpty) throw 'No importable images';
    // Clean stale interrupted imports (hidden staging dirs).
    try {
      await for (final e in Directory(path).list()) {
        if (e is Directory && e.name.startsWith('.importing_')) {
          await e.deleteIgnoreError(recursive: true);
        }
      }
    } catch (_) {}
    final staging = Directory(FilePath.join(path,
        '.importing_${DateTime.now().microsecondsSinceEpoch}'));
    await staging.create(recursive: true);
    Directory? finalDir;
    try {
      String? cover;
      final ci = coverIndex.clamp(0, sourcePaths.length - 1);
      for (var i = 0; i < sourcePaths.length; i++) {
        final ext = sourcePaths[i].split('.').last.toLowerCase();
        await File(sourcePaths[i])
            .copy(FilePath.join(staging.path, '${i + 1}.$ext'));
        if (i == ci) {
          cover = 'cover.$ext';
          await File(sourcePaths[i])
              .copy(FilePath.join(staging.path, cover));
        }
        onProgress?.call(i + 1, sourcePaths.length);
      }
      // Reserve final name atomically-ish: rename fails/retries on clash.
      for (var attempt = 0;; attempt++) {
        final dirName = attempt == 0
            ? findValidDirectoryName(path, title)
            : findValidDirectoryName(path, '$title($attempt)');
        final candidate = Directory(FilePath.join(path, dirName));
        if (await candidate.exists() &&
            !(await candidate.list().isEmpty)) {
          continue;
        }
        if (await candidate.exists()) await candidate.delete();
        finalDir = await staging.rename(candidate.path);
        final comic = LocalComic(
          id: findValidId(ComicType.local), title: title, subtitle: '',
          tags: const [], directory: dirName, chapters: null,
          cover: cover!, comicType: ComicType.local,
          downloadedChapters: const [], createdAt: DateTime.now(),
        );
        await add(comic);
        return comic;
      }
    } catch (e) {
      await staging.deleteIgnoreError(recursive: true);
      if (finalDir != null) {
        await finalDir.deleteIgnoreError(recursive: true);
      }
      rethrow;
    }
  }

  Directory chapterDir(LocalComic c, String? chapterId) {
    if (chapterId == null) return Directory(c.baseDir);
    final dir = Directory(
        FilePath.join(c.baseDir, getChapterDirectoryName(chapterId)));
    final root = p.canonicalize(c.baseDir);
    final target = p.canonicalize(dir.path);
    if (!p.isWithin(root, target)) return Directory(c.baseDir);
    return dir;
  }

  Future<void> _recoverRenumberTemps(Directory dir) async {
    try {
      await for (final e in dir.list()) {
        if (e is! File || !e.name.startsWith('.renumber_')) continue;
        final m = RegExp(r'^\.renumber_\d+_(\d+)\.(.+)$')
            .firstMatch(e.name);
        if (m == null) continue;
        final dest = File(FilePath.join(
            dir.path, '${int.parse(m.group(1)!) + 1}.${m.group(2)}'));
        if (!await dest.exists()) {
          try { await e.rename(dest.path); } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// Page files in reading order for one chapter (null = no chapters).
  /// Same caliber as Reader getImages.
  Future<List<File>> listPageFiles(LocalComic c, [String? chapterId]) async {
    final dir = chapterDir(c, chapterId);
    if (!await dir.exists()) return const [];
    await _recoverRenumberTemps(dir);
    final files = <File>[];
    await for (final e in dir.list()) {
      if (e is File && !e.name.startsWith('.') &&
          !e.name.startsWith('cover.') && isImportableImage(e.path)) {
        files.add(e);
      }
    }
    files.sort((a, b) {
      final ai = int.tryParse(a.name.split('.').first);
      final bi = int.tryParse(b.name.split('.').first);
      if (ai != null && bi != null) return ai.compareTo(bi);
      return a.name.compareTo(b.name);
    });
    return files;
  }

  bool _isSafePageFile(LocalComic c, File f) {
    final root = p.canonicalize(c.baseDir);
    final target = p.canonicalize(f.path);
    return p.isWithin(root, target) && !f.name.startsWith('cover.');
  }

  void _afterPagesChanged(LocalComic c, String? chapterId,
      List<File> oldPages, List<int> survivingOldIndices,
      Map<String, String> renamed) {
    // Cover pointing at a page file follows it; removed cover is
    // replaced by a copy of the first surviving page.
    try {
      final coverRel = c.cover.replaceAll('\\', '/');
      final chapterPrefix = chapterId == null
          ? ''
          : '${getChapterDirectoryName(chapterId)}/';
      if (coverRel.startsWith(chapterPrefix)) {
        final coverName = coverRel.substring(chapterPrefix.length);
        if (!coverName.contains('/') &&
            oldPages.any((e) => e.name == coverName)) {
          final oldIdx =
              oldPages.indexWhere((e) => e.name == coverName);
          String? newCover;
          final pos = survivingOldIndices.indexOf(oldIdx);
          if (pos >= 0) {
            final oldPath = oldPages[oldIdx].path;
            final newPath = renamed[oldPath];
            if (newPath != null) {
              newCover = '$chapterPrefix${p.basename(newPath)}';
            }
          } else if (survivingOldIndices.isNotEmpty) {
            final firstOld = oldPages[survivingOldIndices.first];
            final firstNew = renamed[firstOld.path] ?? firstOld.path;
            final ext = firstNew.split('.').last.toLowerCase();
            final destName = 'cover.$ext';
            File(firstNew).copySync(FilePath.join(
                chapterDir(c, chapterId).path, destName));
            newCover = '$chapterPrefix$destName';
          }
          if (newCover != null && newCover != coverRel) {
            _db.execute(
                'UPDATE comics SET cover = ? WHERE id = ? AND comic_type = ?;',
                [newCover, c.id, c.comicType.value]);
          }
        }
      }
    } catch (_) {}
    // Reading progress follows the same page.
    try {
      final history = HistoryManager().find(c.id, c.comicType);
      if (history == null || history.page < 1) return;
      if (c.hasChapters) {
        if (history.group != null || chapterId == null) return;
        final ids = c.chapters!.ids.toList();
        if (history.ep != ids.indexOf(chapterId) + 1) return;
      }
      final oldIdx = history.page - 1;
      if (oldIdx < 0 || oldIdx >= oldPages.length) {
        history.page = survivingOldIndices.length;
      } else {
        final pos = survivingOldIndices.indexOf(oldIdx);
        history.page = pos >= 0
            ? pos + 1
            : survivingOldIndices.where((e) => e < oldIdx).length + 1;
        if (history.page > survivingOldIndices.length) {
          history.page = survivingOldIndices.length;
        }
      }
      if (history.page < 1) history.page = 1;
      HistoryManager().addHistory(history);
    } catch (_) {}
  }

  /// Remove selected pages only; staged to trash, renumbered with
  /// rollback, trash deleted and verified.
  Future<int> removePages(LocalComic c, String? chapterId,
      List<File> selected) async {
    final pages = await listPageFiles(c, chapterId);
    final targets = selected.where((f) => _isSafePageFile(c, f) &&
        pages.any((e) => p.equals(e.path, f.path))).toList();
    if (targets.isEmpty) return 0;
    if (targets.length >= pages.length) {
      throw 'Cannot remove all pages';
    }
    final targetPaths = targets.map((e) => e.path).toSet();
    final surviving = <File>[];
    final survivingIdx = <int>[];
    for (var i = 0; i < pages.length; i++) {
      if (!targetPaths.contains(pages[i].path)) {
        surviving.add(pages[i]);
        survivingIdx.add(i);
      }
    }
    final trash = <File>[];
    try {
      for (var i = 0; i < targets.length; i++) {
        final ext = targets[i].path.split('.').last.toLowerCase();
        final t = File(FilePath.join(targets[i].parent.path,
            '.trash_${DateTime.now().microsecondsSinceEpoch}_$i.$ext'));
        await targets[i].rename(t.path);
        trash.add(t);
      }
      final renamed = await _renumberPages(c, chapterId, surviving);
      _afterPagesChanged(c, chapterId, pages, survivingIdx, renamed);
      var failed = 0;
      for (final t in trash) {
        try { await t.delete(); } catch (_) { failed++; }
        if (await t.exists()) failed++;
      }
      notifyListeners();
      if (failed > 0) {
        throw 'Pages removed but $failed file(s) could not be deleted';
      }
      return targets.length;
    } catch (e) {
      // Restore trash if renumbering did not complete.
      for (var i = 0; i < trash.length; i++) {
        if (await trash[i].exists() &&
            !await File(targets[i].path).exists()) {
          try { await trash[i].rename(targets[i].path); } catch (_) {}
        }
      }
      rethrow;
    }
  }

  Future<void> reorderPages(LocalComic c, String? chapterId,
      List<File> ordered) async {
    final pages = await listPageFiles(c, chapterId);
    if (ordered.length != pages.length ||
        !ordered.every((f) => pages.any((e) => p.equals(e.path, f.path)))) {
      throw 'Page list mismatch';
    }
    final survivingIdx =
        ordered.map((f) => pages.indexWhere((e) => p.equals(e.path, f.path))).toList();
    final renamed = await _renumberPages(c, chapterId, ordered);
    _afterPagesChanged(c, chapterId, pages, survivingIdx, renamed);
    notifyListeners();
  }

  /// Two-phase renumber with full rollback on any failure.
  /// Returns old path -> new path.
  Future<Map<String, String>> _renumberPages(LocalComic c,
      String? chapterId, [List<File>? ordered]) async {
    final pages = ordered ?? await listPageFiles(c, chapterId);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final temps = <File?>[];
    final finals = <File?>[];
    try {
      for (var i = 0; i < pages.length; i++) {
        final ext = pages[i].path.split('.').last.toLowerCase();
        final tmp = File(FilePath.join(
            pages[i].parent.path, '.renumber_${stamp}_$i.$ext'));
        await pages[i].rename(tmp.path);
        temps.add(tmp);
        finals.add(null);
      }
      final renamed = <String, String>{};
      for (var i = 0; i < temps.length; i++) {
        final ext = temps[i]!.path.split('.').last.toLowerCase();
        final dest =
            File(FilePath.join(temps[i]!.parent.path, '${i + 1}.$ext'));
        await temps[i]!.rename(dest.path);
        finals[i] = dest;
        temps[i] = null;
        renamed[pages[i].path] = dest.path;
      }
      return renamed;
    } catch (e) {
      // Roll back finals and temps to original names.
      for (var i = 0; i < pages.length; i++) {
        final current = i < finals.length ? finals[i] : null;
        final temp = i < temps.length ? temps[i] : null;
        final src = current ?? temp;
        if (src != null && await src.exists() &&
            !await File(pages[i].path).exists()) {
          try { await src.rename(pages[i].path); } catch (_) {}
        }
      }
      rethrow;
    }
  }

  void deleteComic(LocalComic c, [bool removeFileOnDisk = true]) {
    if (removeFileOnDisk) {
      var dir = safeComicDeletionDir(path, c);
      if (dir != null) {
        dir.deleteIgnoreError(recursive: true);
      }
    }
    // Deleting a local comic means that it's no longer available, thus both favorite and history should be deleted.
    if (c.comicType == ComicType.local) {
      if (HistoryManager().find(c.id, c.comicType) != null) {
        HistoryManager().remove(c.id, c.comicType);
      }
      var folders = LocalFavoritesManager().find(c.id, c.comicType);
      for (var f in folders) {
        LocalFavoritesManager().deleteComicWithId(f, c.id, c.comicType);
      }
    }
    remove(c.id, c.comicType);
    notifyListeners();
  }

  void deleteComicChapters(LocalComic c, List<String> chapters) {
    if (chapters.isEmpty) {
      return;
    }
    var newDownloadedChapters = c.downloadedChapters
        .where((e) => !chapters.contains(e))
        .toList();
    if (newDownloadedChapters.isNotEmpty) {
      _db.execute(
        'UPDATE comics SET downloadedChapters = ? WHERE id = ? AND comic_type = ?;',
        [jsonEncode(newDownloadedChapters), c.id, c.comicType.value],
      );
    } else {
      _db.execute('DELETE FROM comics WHERE id = ? AND comic_type = ?;', [
        c.id,
        c.comicType.value,
      ]);
    }
    var shouldRemovedDirs = <Directory>[];
    for (var chapter in chapters) {
      var dir = Directory(
        FilePath.join(c.baseDir, getChapterDirectoryName(chapter)),
      );
      if (dir.existsSync()) {
        shouldRemovedDirs.add(dir);
      }
    }
    if (shouldRemovedDirs.isNotEmpty) {
      _deleteDirectories(shouldRemovedDirs);
    }
    notifyListeners();
  }

  void batchDeleteComics(
    List<LocalComic> comics, [
    bool removeFileOnDisk = true,
    bool removeFavoriteAndHistory = true,
  ]) {
    if (comics.isEmpty) {
      return;
    }

    var shouldRemovedDirs = <Directory>[];
    _db.execute('BEGIN TRANSACTION;');
    try {
      for (var c in comics) {
        if (removeFileOnDisk) {
          var dir = safeComicDeletionDir(path, c);
          if (dir != null && dir.existsSync()) {
            shouldRemovedDirs.add(dir);
          }
        }
        _db.execute('DELETE FROM comics WHERE id = ? AND comic_type = ?;', [
          c.id,
          c.comicType.value,
        ]);
      }
    } catch (e, s) {
      Log.error("LocalManager", "Failed to batch delete comics: $e", s);
      _db.execute('ROLLBACK;');
      return;
    }
    _db.execute('COMMIT;');

    var comicIDs = comics.map((e) => ComicID(e.comicType, e.id)).toList();

    if (removeFavoriteAndHistory) {
      LocalFavoritesManager().batchDeleteComicsInAllFolders(comicIDs);
      HistoryManager().batchDeleteHistories(comicIDs);
    }

    notifyListeners();

    if (removeFileOnDisk) {
      _deleteDirectories(shouldRemovedDirs);
    }
  }

  /// Deletes the directories in a separate isolate to avoid blocking the UI thread.
  static void _deleteDirectories(List<Directory> directories) {
    Isolate.run(() async {
      await SAFTaskWorker().init();
      for (var dir in directories) {
        try {
          if (dir.existsSync()) {
            await dir.delete(recursive: true);
          }
        } catch (e) {
          continue;
        }
      }
    });
  }

  static String getChapterDirectoryName(String name) {
    var builder = StringBuffer();
    for (var i = 0; i < name.length; i++) {
      var char = name[i];
      if (char == '/' ||
          char == '\\' ||
          char == ':' ||
          char == '*' ||
          char == '?' ||
          char == '"' ||
          char == '<' ||
          char == '>' ||
          char == '|') {
        builder.write('_');
      } else {
        builder.write(char);
      }
    }
    var result = builder.toString();
    if (result.isEmpty || result == '.' || result == '..') {
      result = result.replaceAll('.', '_');
      if (result.isEmpty) result = '_';
    }
    return result;
  }
}

enum LocalSortType {
  name("name"),
  timeAsc("time_asc"),
  timeDesc("time_desc");

  final String value;

  const LocalSortType(this.value);

  static LocalSortType fromString(String value) {
    for (var type in values) {
      if (type.value == value) {
        return type;
      }
    }
    return name;
  }
}
