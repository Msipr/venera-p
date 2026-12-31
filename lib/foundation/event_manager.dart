import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ffi' as ffi;

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import 'app.dart';
import 'appdata.dart';

class EventRecord {
  final String id;
  final int time;
  final String type;
  final String? comicId;
  final int? comicType;
  final String? chapterId;
  final int? page;
  final String? sessionId;
  final Map<String, dynamic>? metadata;

  EventRecord({
    required this.id,
    required this.time,
    required this.type,
    this.comicId,
    this.comicType,
    this.chapterId,
    this.page,
    this.sessionId,
    this.metadata,
  });

  static Map<String, dynamic> _safeMetadataFromDb(Object? raw) {
    if (raw == null) return const <String, dynamic>{};
    if (raw is String) {
      final value = raw.trim();
      if (value.isEmpty) return const <String, dynamic>{};
      try {
        final parsed = jsonDecode(value);
        if (parsed is Map) {
          return Map<String, dynamic>.from(parsed);
        }
        return <String, dynamic>{'_value': parsed};
      } catch (_) {
        return const <String, dynamic>{};
      }
    }
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    return <String, dynamic>{'_value': raw};
  }

  factory EventRecord.fromRow(Row row) {
    // Row access by column name; tolerate missing/null values
    String id = row['id'] as String;
    int time = row['time'] as int;
    String type = row['type'] as String;
    String? comicId = row['comic_id'] as String?;
    int? comicType = row['comic_type'] as int?;
    String? chapterId = row['chapter_id'] as String?;
    int? page = row['page'] as int?;
    String? sessionId = row['session_id'] as String?;

    final rawMetadata = row['metadata'];
    final metadata = _safeMetadataFromDb(rawMetadata);

    return EventRecord(
      id: id,
      time: time,
      type: type,
      comicId: comicId,
      comicType: comicType,
      chapterId: chapterId,
      page: page,
      sessionId: sessionId,
      metadata: metadata.isEmpty ? null : metadata,
    );
  }
}

class EventManager with ChangeNotifier {
  static EventManager? cache;

  factory EventManager() => cache ??= EventManager._create();

  EventManager._create();

  late Database _db;

  bool isInitialized = false;

  Future<void> init() async {
    if (isInitialized) return;
    _db = sqlite3.open("${App.dataPath}/events.db");
    _db.execute("""
      create table if not exists events (
        id text primary key,
        time int,
        type text,
        comic_id text,
        comic_type int,
        chapter_id text,
        page int,
        session_id text,
        metadata text
      );
    """);
    _db.execute("create index if not exists idx_events_time on events(time);");
    _db.execute(
      "create index if not exists idx_events_type_time on events(type, time);",
    );
    isInitialized = true;
    notifyListeners();
  }

  static const _insertEventSql = """
        insert or replace into events (id, time, type, comic_id, comic_type, chapter_id, page, session_id, metadata)
        values (?, ?, ?, ?, ?, ?, ?, ?, ?);
      """;

  static Future<void> _addEventAsync(int dbAddr, List args) {
    return Isolate.run(() {
      var db = sqlite3.fromPointer(ffi.Pointer.fromAddress(dbAddr));
      db.execute(_insertEventSql, args);
    });
  }

  bool _haveAsyncTask = false;

  bool get eventsEnabled => appdata.settings['eventsEnabled'] != false;

  Future<void> recordEvent(
    String type, {
    String? comicId,
    int? comicType,
    String? chapterId,
    int? page,
    String? sessionId,
    Map<String, dynamic>? metadata,
  }) async {
    if (!eventsEnabled) return;
    await init();
    while (_haveAsyncTask) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    _haveAsyncTask = true;
    var id =
        '${DateTime.now().millisecondsSinceEpoch}-${math.Random().nextInt(1 << 32)}';
    var time = DateTime.now().millisecondsSinceEpoch;
    String? meta = metadata == null ? null : jsonEncode(metadata);
    try {
      await _addEventAsync(_db.handle.address, [
        id,
        time,
        type,
        comicId,
        comicType,
        chapterId,
        page,
        sessionId,
        meta,
      ]);
    } finally {
      _haveAsyncTask = false;
      notifyListeners();
    }
  }

  // Convenience wrappers
  Future<void> recordReadingStart(
    String sessionId, {
    required String cid,
    int? comicType,
    String? sourceKey,
    String? title,
    String? cover,
    int? chapter,
    int? page,
  }) async {
    final metadata = <String, dynamic>{};
    if (sourceKey != null && sourceKey.isNotEmpty) {
      metadata['sourceKey'] = sourceKey;
    }
    if (title != null && title.isNotEmpty) {
      metadata['title'] = title;
    }
    if (cover != null && cover.isNotEmpty) {
      metadata['cover'] = cover;
    }
    await recordEvent(
      'READING_START',
      comicId: cid,
      comicType: comicType,
      chapterId: chapter?.toString(),
      page: page,
      sessionId: sessionId,
      metadata: metadata.isEmpty ? null : metadata,
    );
  }

  Future<void> recordReadingEnd(
    String sessionId, {
    required String cid,
    int? comicType,
    String? sourceKey,
    String? title,
    String? cover,
    int? chapter,
    int? page,
    int? effectiveSeconds,
  }) async {
    final metadata = <String, dynamic>{};
    if (sourceKey != null && sourceKey.isNotEmpty) {
      metadata['sourceKey'] = sourceKey;
    }
    if (title != null && title.isNotEmpty) {
      metadata['title'] = title;
    }
    if (cover != null && cover.isNotEmpty) {
      metadata['cover'] = cover;
    }
    if (effectiveSeconds != null && effectiveSeconds >= 0) {
      // Real foreground effective seconds (excludes background time);
      // aggregators prefer this over end-start wall clock.
      metadata['effectiveSeconds'] = effectiveSeconds;
    }
    await recordEvent(
      'READING_END',
      comicId: cid,
      comicType: comicType,
      chapterId: chapter?.toString(),
      page: page,
      sessionId: sessionId,
      metadata: metadata.isEmpty ? null : metadata,
    );
  }

  /// Read-only: fetch events ordered by time descending with limit/offset.
  Future<List<EventRecord>> getEvents({
    int limit = 50,
    int offset = 0,
    String? type,
  }) async {
    await init();
    if (limit < 0) limit = 0;
    if (offset < 0) offset = 0;

    try {
      final String sql;
      final List<Object?> params;
      if (type != null) {
        sql = '''
          SELECT id, time, type, comic_id, comic_type, chapter_id, page, session_id, metadata
          FROM events
          WHERE type = ?
          ORDER BY time DESC
          LIMIT ? OFFSET ?;
        ''';
        params = [type, limit, offset];
      } else {
        sql = '''
          SELECT id, time, type, comic_id, comic_type, chapter_id, page, session_id, metadata
          FROM events
          ORDER BY time DESC
          LIMIT ? OFFSET ?;
        ''';
        params = [limit, offset];
      }
      final stmt = _db.prepare(sql);
      final ResultSet rs = stmt.select(params);
      List<EventRecord> out = [];
      for (final row in rs) {
        try {
          out.add(EventRecord.fromRow(row));
        } catch (e) {
          // tolerate malformed row: skip but continue
        }
      }
      stmt.dispose();
      return out;
    } catch (e) {
      // In case of any DB error, return empty list (do not throw to UI)
      return <EventRecord>[];
    }
  }
}
