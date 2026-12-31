import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/app.dart';

class TagAliasGroup {
  final int id;
  final String canonicalName;
  final List<String> members;

  const TagAliasGroup({
    required this.id,
    required this.canonicalName,
    required this.members,
  });

  factory TagAliasGroup.fromRow(
    Map<String, dynamic> row,
    List<String> members,
  ) {
    return TagAliasGroup(
      id: row['id'] as int,
      canonicalName: row['canonical_name'] as String,
      members: members,
    );
  }
}

class TagMappingManager with ChangeNotifier {
  static TagMappingManager? _instance;

  TagMappingManager._();

  factory TagMappingManager() => _instance ??= TagMappingManager._();

  Database? _db;
  bool _initialized = false;
  Future<void>? _initFuture;

  Future<void> init() async {
    if (_initialized && _db != null) {
      return;
    }
    if (_initFuture != null) {
      return _initFuture;
    }
    _initFuture = _doInit();
    try {
      await _initFuture;
    } finally {
      _initFuture = null;
    }
  }

  Future<void> _doInit() async {
    try {
      String path;
      try {
        path = App.dataPath;
      } catch (e) {
        if (kDebugMode) {
          debugPrint('TagMappingManager init skipped: App.dataPath not ready ($e)');
        }
        return;
      }
      _db = sqlite3.open('$path/tag_mapping.db');
      _db!.execute('''
        CREATE TABLE IF NOT EXISTS tag_alias_groups (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          canonical_name TEXT NOT NULL UNIQUE
        );
      ''');
      _db!.execute('''
        CREATE TABLE IF NOT EXISTS tag_alias_members (
          raw_tag TEXT PRIMARY KEY,
          group_id INTEGER NOT NULL,
          FOREIGN KEY (group_id) REFERENCES tag_alias_groups(id)
        );
      ''');
      _initialized = true;
      notifyListeners();
    } catch (e, stack) {
      if (kDebugMode) {
        debugPrint('TagMappingManager init error: $e\n$stack');
      }
    }
  }

  bool _ensureDbReady() {
    if (_db != null) return true;
    try {
      String path;
      try {
        path = App.dataPath;
      } catch (e) {
        if (kDebugMode) {
          debugPrint('TagMappingManager _ensureDbReady skipped: App.dataPath not ready ($e)');
        }
        return false;
      }
      _db = sqlite3.open('$path/tag_mapping.db');
      _db!.execute('''
        CREATE TABLE IF NOT EXISTS tag_alias_groups (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          canonical_name TEXT NOT NULL UNIQUE
        );
      ''');
      _db!.execute('''
        CREATE TABLE IF NOT EXISTS tag_alias_members (
          raw_tag TEXT PRIMARY KEY,
          group_id INTEGER NOT NULL,
          FOREIGN KEY (group_id) REFERENCES tag_alias_groups(id)
        );
      ''');
      _initialized = true;
      return true;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('TagMappingManager _ensureDbReady error: $e');
      }
      return false;
    }
  }

  Future<void> ensureInitialized() async {
    if (!_initialized || _db == null) {
      await init();
    }
  }

  Future<int> createGroup(String canonicalName) async {
    await ensureInitialized();
    if (_db == null && !_ensureDbReady()) return -1;
    final clean = canonicalName.trim();
    if (clean.isEmpty) {
      return -1;
    }
    final existing = _db!.select(
      'SELECT id FROM tag_alias_groups WHERE canonical_name = ? LIMIT 1;',
      [clean],
    );
    if (existing.isNotEmpty) {
      return existing.first['id'] as int;
    }
    _db!.execute('INSERT INTO tag_alias_groups(canonical_name) VALUES (?);', [
      clean,
    ]);
    final id =
        _db!.select('SELECT last_insert_rowid() as id;').first['id'] as int;
    addMember(id, clean);
    notifyListeners();
    return id;
  }

  Future<void> renameGroup(int groupId, String newCanonicalName) async {
    await ensureInitialized();
    if (_db == null && !_ensureDbReady()) return;
    final clean = newCanonicalName.trim();
    if (clean.isEmpty) {
      return;
    }
    _db!.execute(
      'UPDATE tag_alias_groups SET canonical_name = ? WHERE id = ?;',
      [clean, groupId],
    );
    addMember(groupId, clean);
    notifyListeners();
  }

  Future<void> addMember(int groupId, String rawTag) async {
    await ensureInitialized();
    if (_db == null && !_ensureDbReady()) return;
    final clean = rawTag.trim();
    if (clean.isEmpty) {
      return;
    }
    final existing = _db!.select(
      'SELECT group_id FROM tag_alias_members WHERE raw_tag = ? LIMIT 1;',
      [clean],
    );
    if (existing.isNotEmpty) {
      final oldGroupId = existing.first['group_id'] as int;
      if (oldGroupId == groupId) {
        return;
      }
      _db!.execute('DELETE FROM tag_alias_members WHERE raw_tag = ?;', [clean]);
    }
    _db!.execute(
      'INSERT OR REPLACE INTO tag_alias_members(raw_tag, group_id) VALUES (?, ?);',
      [clean, groupId],
    );
    notifyListeners();
  }

  Future<void> removeMember(String rawTag) async {
    await ensureInitialized();
    if (_db == null && !_ensureDbReady()) return;
    final clean = rawTag.trim();
    if (clean.isEmpty) {
      return;
    }
    _db!.execute('DELETE FROM tag_alias_members WHERE raw_tag = ?;', [clean]);
    notifyListeners();
  }

  Future<void> deleteGroup(int groupId) async {
    await ensureInitialized();
    if (_db == null && !_ensureDbReady()) return;
    final rows = _db!.select(
      'SELECT raw_tag FROM tag_alias_members WHERE group_id = ?;',
      [groupId],
    );
    for (final row in rows) {
      final rawTag = row['raw_tag'] as String;
      if (rawTag.isNotEmpty) {
        _db!.execute('DELETE FROM tag_alias_members WHERE raw_tag = ?;', [
          rawTag,
        ]);
      }
    }
    _db!.execute('DELETE FROM tag_alias_groups WHERE id = ?;', [groupId]);
    notifyListeners();
  }

  List<TagAliasGroup> getAllGroups() {
    if (_db == null && !_ensureDbReady()) return [];
    try {
      final groups = _db!.select(
        'SELECT * FROM tag_alias_groups ORDER BY canonical_name;',
      );
      final result = <TagAliasGroup>[];
      for (final group in groups) {
        final members = _db!.select(
          'SELECT raw_tag FROM tag_alias_members WHERE group_id = ? ORDER BY raw_tag;',
          [group['id'] as int],
        );
        result.add(
          TagAliasGroup.fromRow(
            group,
            members.map((row) => row['raw_tag'] as String).toList(),
          ),
        );
      }
      return result;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('TagMappingManager getAllGroups error: $e');
      }
      return [];
    }
  }

  Future<void> clear() async {
    await ensureInitialized();
    if (_db == null && !_ensureDbReady()) return;
    _db!.execute('DELETE FROM tag_alias_members;');
    _db!.execute('DELETE FROM tag_alias_groups;');
    notifyListeners();
  }

  String? resolveCanonicalTag(String rawTag) {
    if (_db == null && !_ensureDbReady()) return null;
    try {
      final res = _db!.select(
        'SELECT group_id FROM tag_alias_members WHERE raw_tag = ? LIMIT 1;',
        [rawTag],
      );
      if (res.isEmpty) {
        return null;
      }
      final groupId = res.first['group_id'] as int;
      final group = _db!.select(
        'SELECT canonical_name FROM tag_alias_groups WHERE id = ? LIMIT 1;',
        [groupId],
      );
      if (group.isEmpty) {
        return null;
      }
      return group.first['canonical_name'] as String;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('TagMappingManager resolveCanonicalTag error: $e');
      }
      return null;
    }
  }

  Map<String, String> buildLookup() {
    if (_db == null && !_ensureDbReady()) return {};
    try {
      final lookup = <String, String>{};
      for (final row in _db!.select(
        'SELECT raw_tag, group_id FROM tag_alias_members;',
      )) {
        final rawTag = row['raw_tag'] as String;
        final groupId = row['group_id'] as int;
        final group = _db!.select(
          'SELECT canonical_name FROM tag_alias_groups WHERE id = ? LIMIT 1;',
          [groupId],
        );
        if (group.isEmpty) {
          continue;
        }
        lookup[rawTag] = group.first['canonical_name'] as String;
      }
      return lookup;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('TagMappingManager buildLookup error: $e');
      }
      return {};
    }
  }

  Map<String, dynamic> toJson() {
    final groups = getAllGroups();
    return {
      'groups': groups
          .map(
            (g) => {
              'id': g.id,
              'canonical_name': g.canonicalName,
              'members': g.members,
            },
          )
          .toList(),
    };
  }
}

Map<String, dynamic> buildMergedTagStats(
  Iterable<Map<String, dynamic>> rows,
  Map<String, String> lookup,
) {
  final merged = <String, Map<String, int>>{};
  for (final row in rows) {
    final rawTag = (row['tag'] as String).trim();
    final resolved = lookup[rawTag] ?? rawTag;
    final bucket = merged.putIfAbsent(
      resolved,
      () => {'total_seconds': 0, 'comic_count': 0},
    );
    bucket['total_seconds'] =
        (bucket['total_seconds'] as int) +
        ((row['total_seconds'] as int?) ?? 0);
    bucket['comic_count'] =
        (bucket['comic_count'] as int) + ((row['comic_count'] as int?) ?? 0);
  }
  return {
    'items': merged.entries
        .map(
          (entry) => {
            'tag': entry.key,
            'total_seconds': entry.value['total_seconds'],
            'comic_count': entry.value['comic_count'],
          },
        )
        .toList(),
  };
}
