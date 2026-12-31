import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';

/// Local comic optimization: offline detail snapshots + online binding.
///
/// Identity separation (frozen):
/// - local identity: [localComicKey] (`<comicType>@<id>` of the downloaded
///   record) — stable across re-binding, never derived from title/URL.
/// - online identity: `sourceKey + sourceComicId` (+ originalUrl for humans).
/// A binding record links the two; neither identity replaces the other.
///
/// Snapshots are allowlist-filtered: comments, comment users, recommended /
/// similar comics and thumbnails are never written to storage (not merely
/// hidden in UI). Everything is local-only (`localComicDetailsPrefs` is in
/// appdata's local-only key list, saved with `saveData(false)`).
const localComicDetailsPrefsKey = 'localComicDetailsPrefs';
const localComicOptimizationKey = 'localComicOptimization';

bool get localComicOptimizationEnabled {
  try {
    return appdata.settings[localComicOptimizationKey] != false;
  } catch (_) {
    return true;
  }
}

void setLocalComicOptimizationEnabled(bool v) {
  appdata.settings[localComicOptimizationKey] = v;
  appdata.saveData(false);
}

String localComicKey(LocalComic comic) =>
    '${comic.comicType.value}@${comic.id}';

enum OnlineBindingStatus {
  bound,
  accessible,
  unreachable,
  sourceUnavailable,
  unchecked,
}

class OnlineBinding {
  final String sourceKey;
  final String sourceComicId;
  final String? originalUrl;
  final DateTime boundAt;
  final DateTime? lastSyncedAt;
  final OnlineBindingStatus status;

  const OnlineBinding({
    required this.sourceKey,
    required this.sourceComicId,
    this.originalUrl,
    required this.boundAt,
    this.lastSyncedAt,
    this.status = OnlineBindingStatus.unchecked,
  });

  OnlineBinding copyWith({
    String? originalUrl,
    DateTime? lastSyncedAt,
    OnlineBindingStatus? status,
  }) => OnlineBinding(
    sourceKey: sourceKey,
    sourceComicId: sourceComicId,
    originalUrl: originalUrl ?? this.originalUrl,
    boundAt: boundAt,
    lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    status: status ?? this.status,
  );

  Map<String, dynamic> toJson() => {
    'sourceKey': sourceKey,
    'sourceComicId': sourceComicId,
    'originalUrl': originalUrl,
    'boundAt': boundAt.millisecondsSinceEpoch,
    'lastSyncedAt': lastSyncedAt?.millisecondsSinceEpoch,
    'status': status.name,
  };

  static OnlineBinding? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final sk = raw['sourceKey'], id = raw['sourceComicId'];
    if (sk is! String || sk.isEmpty || id is! String || id.isEmpty) {
      return null;
    }
    DateTime? dt(dynamic v) =>
        v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
    return OnlineBinding(
      sourceKey: sk,
      sourceComicId: id,
      originalUrl: raw['originalUrl'] as String?,
      boundAt: dt(raw['boundAt']) ?? DateTime.fromMillisecondsSinceEpoch(0),
      lastSyncedAt: dt(raw['lastSyncedAt']),
      status: OnlineBindingStatus.values.firstWhere(
        (e) => e.name == raw['status'],
        orElse: () => OnlineBindingStatus.unchecked,
      ),
    );
  }
}

/// Allowlist snapshot of a comic's own static metadata. No comments,
/// no recommendations, no thumbnails — by construction.
class LocalDetailSnapshot {
  static const int currentVersion = 1;

  final String localComicId;
  final String title;
  final String? subTitle;
  final String cover;
  final String? description;
  final Map<String, List<String>> tags;
  final String? uploader;
  final String? uploadTime;
  final String? updateTime;
  final double? stars;
  final int? maxPage;
  final String sourceKey;
  final String sourceComicId;
  final String? originalUrl;
  final DateTime lastSyncedAt;
  final int snapshotVersion;

  const LocalDetailSnapshot({
    required this.localComicId,
    required this.title,
    this.subTitle,
    required this.cover,
    this.description,
    this.tags = const {},
    this.uploader,
    this.uploadTime,
    this.updateTime,
    this.stars,
    this.maxPage,
    required this.sourceKey,
    required this.sourceComicId,
    this.originalUrl,
    required this.lastSyncedAt,
    this.snapshotVersion = currentVersion,
  });

  /// Extract only allowlisted fields from online details. `comments`,
  /// `recommend`, `thumbnails`, likes/favorite state are dropped here.
  factory LocalDetailSnapshot.fromDetails(
    String localComicId,
    ComicDetails d, {
    DateTime? now,
  }) => LocalDetailSnapshot(
    localComicId: localComicId,
    title: d.title,
    subTitle: d.subTitle,
    cover: d.cover,
    description: d.description,
    tags: {for (final e in d.tags.entries) e.key: List<String>.from(e.value)},
    uploader: d.uploader,
    uploadTime: d.uploadTime,
    updateTime: d.updateTime,
    stars: d.stars,
    maxPage: d.maxPage,
    sourceKey: d.sourceKey,
    sourceComicId: d.comicId,
    originalUrl: d.url,
    lastSyncedAt: now ?? DateTime.now(),
  );

  /// Merge a fresh snapshot over this one: empty/null fresh fields never
  /// overwrite existing valid local data.
  LocalDetailSnapshot mergeFresh(LocalDetailSnapshot fresh) {
    String pick(String? a, String? b) =>
        (a != null && a.isNotEmpty) ? a : (b ?? '');
    String? pickN(String? a, String? b) => (a != null && a.isNotEmpty) ? a : b;
    return LocalDetailSnapshot(
      localComicId: localComicId,
      title: pick(fresh.title, title),
      subTitle: pickN(fresh.subTitle, subTitle),
      cover: pick(fresh.cover, cover),
      description: pickN(fresh.description, description),
      tags: fresh.tags.isNotEmpty ? fresh.tags : tags,
      uploader: pickN(fresh.uploader, uploader),
      uploadTime: pickN(fresh.uploadTime, uploadTime),
      updateTime: pickN(fresh.updateTime, updateTime),
      stars: fresh.stars ?? stars,
      maxPage: fresh.maxPage ?? maxPage,
      sourceKey: fresh.sourceKey,
      sourceComicId: fresh.sourceComicId,
      originalUrl: pickN(fresh.originalUrl, originalUrl),
      lastSyncedAt: fresh.lastSyncedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'localComicId': localComicId,
    'title': title,
    'subTitle': subTitle,
    'cover': cover,
    'description': description,
    'tags': tags,
    'uploader': uploader,
    'uploadTime': uploadTime,
    'updateTime': updateTime,
    'stars': stars,
    'maxPage': maxPage,
    'sourceKey': sourceKey,
    'sourceComicId': sourceComicId,
    'originalUrl': originalUrl,
    'lastSyncedAt': lastSyncedAt.millisecondsSinceEpoch,
    'snapshotVersion': snapshotVersion,
  };

  static LocalDetailSnapshot? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = raw['localComicId'], title = raw['title'];
    if (id is! String || title is! String) return null;
    final tags = <String, List<String>>{};
    if (raw['tags'] is Map) {
      (raw['tags'] as Map).forEach((k, v) {
        if (v is List) tags['$k'] = v.map((e) => '$e').toList();
      });
    }
    // Deliberately ignores any comments/recommend/thumbnails keys that a
    // foreign/legacy record might contain.
    return LocalDetailSnapshot(
      localComicId: id,
      title: title,
      subTitle: raw['subTitle'] as String?,
      cover: raw['cover'] as String? ?? '',
      description: raw['description'] as String?,
      tags: tags,
      uploader: raw['uploader'] as String?,
      uploadTime: raw['uploadTime'] as String?,
      updateTime: raw['updateTime'] as String?,
      stars: (raw['stars'] as num?)?.toDouble(),
      maxPage: (raw['maxPage'] as num?)?.toInt(),
      sourceKey: raw['sourceKey'] as String? ?? '',
      sourceComicId: raw['sourceComicId'] as String? ?? '',
      originalUrl: raw['originalUrl'] as String?,
      lastSyncedAt: raw['lastSyncedAt'] is num
          ? DateTime.fromMillisecondsSinceEpoch(
              (raw['lastSyncedAt'] as num).toInt(),
            )
          : DateTime.fromMillisecondsSinceEpoch(0),
      snapshotVersion: (raw['snapshotVersion'] as num?)?.toInt() ?? 1,
    );
  }
}

class LocalComicDetailRecord {
  final LocalDetailSnapshot? snapshot;
  final OnlineBinding? binding;
  const LocalComicDetailRecord({this.snapshot, this.binding});

  Map<String, dynamic> toJson() => {
    'snapshot': snapshot?.toJson(),
    'binding': binding?.toJson(),
  };

  static LocalComicDetailRecord fromJson(dynamic raw) {
    if (raw is! Map) return const LocalComicDetailRecord();
    return LocalComicDetailRecord(
      snapshot: LocalDetailSnapshot.fromJson(raw['snapshot']),
      binding: OnlineBinding.fromJson(raw['binding']),
    );
  }
}

/// In-memory store + persistence callback (injectable for tests).
class LocalComicDetailsStore {
  LocalComicDetailsStore({void Function(Map<String, dynamic>)? onPersist})
    : _onPersist = onPersist;

  final void Function(Map<String, dynamic>)? _onPersist;
  final Map<String, LocalComicDetailRecord> _records = {};

  void load(dynamic raw) {
    _records.clear();
    if (raw is Map) {
      raw.forEach((k, v) {
        _records['$k'] = LocalComicDetailRecord.fromJson(v);
      });
    }
  }

  Map<String, dynamic> toMap() => {
    for (final e in _records.entries) e.key: e.value.toJson(),
  };

  LocalComicDetailRecord? recordFor(String localKey) => _records[localKey];

  /// Zero-side-effect read of all online bindings as
  /// `'$sourceKey@$id' -> '${binding.sourceKey}@${binding.sourceComicId}'`
  /// for cross-source alias lookup (Stage 7B-3A). Local keys store the
  /// numeric comic type (`'<comicTypeInt>@<id>'`); type 0 is `local`,
  /// other types resolve via [ComicType.sourceKey]. Illegal keys and
  /// uninstalled sources (`Unknown:*`) are filtered out.
  Map<String, String> get onlineBindingKeys {
    final result = <String, String>{};
    for (final e in _records.entries) {
      final binding = e.value.binding;
      if (binding == null) continue;
      final i = e.key.indexOf('@');
      if (i <= 0 || i >= e.key.length - 1) continue;
      final typeValue = int.tryParse(e.key.substring(0, i));
      if (typeValue == null) continue;
      final id = e.key.substring(i + 1);
      final sourceKey = typeValue == 0
          ? 'local'
          : ComicType(typeValue).sourceKey;
      if (sourceKey.isEmpty || sourceKey.startsWith('Unknown:')) continue;
      if (binding.sourceKey.isEmpty ||
          binding.sourceKey.startsWith('Unknown:') ||
          binding.sourceComicId.isEmpty) {
        continue;
      }
      result['$sourceKey@$id'] =
          '${binding.sourceKey}@${binding.sourceComicId}';
    }
    return result;
  }

  /// Find a saved snapshot by online identity (binding or
  /// snapshot source), for instant display on entry.
  (String, LocalComicDetailRecord)? recordForOnline(
    String sourceKey,
    String sourceComicId,
  ) {
    for (final e in _records.entries) {
      final b = e.value.binding;
      final snap = e.value.snapshot;
      if (snap == null) continue;
      if ((b != null &&
              b.sourceKey == sourceKey &&
              b.sourceComicId == sourceComicId) ||
          (snap.sourceKey == sourceKey &&
              snap.sourceComicId == sourceComicId)) {
        return (e.key, e.value);
      }
    }
    return null;
  }

  void _put(String key, LocalComicDetailRecord r) {
    _records[key] = r;
    _onPersist?.call(toMap());
  }

  void saveSnapshot(
    String key,
    LocalDetailSnapshot snap, {
    bool replace = false,
  }) {
    final old = _records[key];
    final merged = replace ? snap : (old?.snapshot?.mergeFresh(snap) ?? snap);
    _put(key, LocalComicDetailRecord(snapshot: merged, binding: old?.binding));
  }

  void setBinding(String key, OnlineBinding? binding) {
    final old = _records[key];
    _put(
      key,
      LocalComicDetailRecord(snapshot: old?.snapshot, binding: binding),
    );
  }

  void updateBinding(String key, OnlineBinding binding) =>
      setBinding(key, binding);
}

LocalComicDetailsStore? _store;
LocalComicDetailsStore localComicDetailsStore() {
  if (_store != null) return _store!;
  final store = LocalComicDetailsStore(
    onPersist: (map) {
      appdata.settings[localComicDetailsPrefsKey] = map;
      appdata.saveData(false);
    },
  );
  try {
    store.load(appdata.settings[localComicDetailsPrefsKey]);
  } catch (_) {
    // Corrupt prefs must never brick local comics.
  }
  return _store = store;
}

enum SaveDetailResult {
  saved,
  noOnlineIdentity,
  sourceUnavailable,
  loadFailed,
  disabled,
}

typedef DetailLoader =
    Future<Res<ComicDetails>> Function(String sourceKey, String sourceComicId);

Future<Res<ComicDetails>> _defaultLoader(String sourceKey, String id) async {
  final source = ComicSource.find(sourceKey);
  if (source?.loadComicInfo == null) {
    return Res.error('source unavailable');
  }
  return source!.loadComicInfo!(id);
}

/// Origin identity retained by a downloaded comic, if any. Pure-local
/// imports (ComicType.local) have none — never guess from title.
OnlineBinding? originBindingOf(LocalComic comic) {
  if (comic.comicType == ComicType.local) return null;
  return OnlineBinding(
    sourceKey: comic.sourceKey,
    sourceComicId: comic.id,
    boundAt: comic.createdAt,
  );
}

/// One-tap save/update of the detail snapshot for a downloaded comic.
/// Idempotent; failure keeps the previous snapshot untouched.
Future<SaveDetailResult> saveLocalComicDetail(
  LocalComic comic, {
  DetailLoader loader = _defaultLoader,
  LocalComicDetailsStore? store,
  bool? enabled,
}) async {
  if (!(enabled ?? localComicOptimizationEnabled)) {
    return SaveDetailResult.disabled;
  }
  final s = store ?? localComicDetailsStore();
  final key = localComicKey(comic);
  final binding = s.recordFor(key)?.binding ?? originBindingOf(comic);
  if (binding == null) return SaveDetailResult.noOnlineIdentity;
  if (ComicSource.find(binding.sourceKey)?.loadComicInfo == null &&
      loader == _defaultLoader) {
    s.updateBinding(
      key,
      binding.copyWith(status: OnlineBindingStatus.sourceUnavailable),
    );
    return SaveDetailResult.sourceUnavailable;
  }
  Res<ComicDetails> res;
  try {
    res = await loader(binding.sourceKey, binding.sourceComicId);
  } catch (_) {
    s.updateBinding(
      key,
      binding.copyWith(status: OnlineBindingStatus.unreachable),
    );
    return SaveDetailResult.loadFailed;
  }
  if (res.error || res.dataOrNull == null) {
    s.updateBinding(
      key,
      binding.copyWith(status: OnlineBindingStatus.unreachable),
    );
    return SaveDetailResult.loadFailed;
  }
  final snap = LocalDetailSnapshot.fromDetails(key, res.dataOrNull!);
  s.saveSnapshot(key, snap);
  s.updateBinding(
    key,
    binding.copyWith(
      originalUrl: snap.originalUrl,
      lastSyncedAt: snap.lastSyncedAt,
      status: OnlineBindingStatus.accessible,
    ),
  );
  return SaveDetailResult.saved;
}

/// Build a full [ComicDetails] for a local/downloaded comic from the
/// local record merged with any saved snapshot, so local comics open
/// the same detail page as online comics (offline, no error page).
/// Snapshot fields win when present; local chapters/cover are the
/// fallback. Comments/recommendations are never synthesized.
ComicDetails buildLocalComicDetails(
  LocalComic comic, {
  LocalComicDetailRecord? record,
}) {
  final snap = record?.snapshot;
  final binding = record?.binding ?? originBindingOf(comic);
  Map<String, List<String>> tags;
  if (snap != null && snap.tags.isNotEmpty) {
    tags = snap.tags;
  } else {
    tags = {};
    for (final t in comic.tags) {
      final i = t.indexOf(':');
      if (i > 0) {
        tags.putIfAbsent(t.substring(0, i), () => []).add(t.substring(i + 1));
      } else if (t.isNotEmpty) {
        tags.putIfAbsent('tag', () => []).add(t);
      }
    }
  }
  String localCover;
  try {
    localCover = Uri.file(comic.coverFile.path).toString();
  } catch (_) {
    localCover = comic.cover;
  }
  final cover = (snap?.cover.isNotEmpty ?? false) ? snap!.cover : localCover;
  return ComicDetails.fromJson({
    'title': snap?.title ?? comic.title,
    'subtitle':
        snap?.subTitle ?? (comic.subtitle.isEmpty ? null : comic.subtitle),
    'cover': cover,
    'description': snap?.description ?? '',
    'tags': tags,
    'chapters': comic.chapters?.toJson(),
    'sourceKey': comic.sourceKey,
    'comicId': comic.id,
    'uploader': snap?.uploader,
    'uploadTime': snap?.uploadTime,
    'updateTime': snap?.updateTime,
    'url': snap?.originalUrl ?? binding?.originalUrl,
    'stars': snap?.stars,
    'maxPage': snap?.maxPage,
  });
}

/// ComicDetails from a saved snapshot alone (instant display
/// before online refresh; chapters come from the local record
/// when available via [buildLocalComicDetails]).
ComicDetails buildSnapshotComicDetails(LocalDetailSnapshot snap) =>
    ComicDetails.fromJson({
      'title': snap.title,
      'subtitle': snap.subTitle,
      'cover': snap.cover,
      'description': snap.description ?? '',
      'tags': snap.tags,
      'sourceKey': snap.sourceKey,
      'comicId': snap.sourceComicId,
      'uploader': snap.uploader,
      'uploadTime': snap.uploadTime,
      'updateTime': snap.updateTime,
      'url': snap.originalUrl,
      'stars': snap.stars,
      'maxPage': snap.maxPage,
    });

/// Parse an online URL into (sourceKey, comicId) via sources' idMatcher.
/// Returns null when no installed source recognises it — a bare URL is
/// never treated as a completed binding.
({String sourceKey, String comicId})? parseOnlineComicUrl(
  String url, {
  Iterable<ComicSource>? sources,
}) {
  for (final source in sources ?? ComicSource.all()) {
    final matcher = source.idMatcher;
    if (matcher == null) continue;
    final m = matcher.firstMatch(url);
    if (m == null) continue;
    final id = m.groupCount >= 1 ? m.group(1) : null;
    if (id != null && id.isNotEmpty) {
      return (sourceKey: source.key, comicId: id);
    }
  }
  return null;
}

/// Manually edit local detail description/tags (imported comics without
/// online detail). Tags text: one namespace per line, `namespace: a, b`
/// or plain comma-separated tags. Creates/updates the local snapshot;
/// never touches online identity or files.
void saveManualLocalDetail(
  LocalComic comic, {
  required String description,
  required String tagsText,
}) {
  final key = localComicKey(comic);
  final store = localComicDetailsStore();
  final existing = store.recordFor(key)?.snapshot;
  final tags = <String, List<String>>{};
  for (final line in tagsText.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    final i = trimmed.indexOf(':');
    final ns = i > 0 ? trimmed.substring(0, i).trim() : 'tag';
    final rest = i > 0 ? trimmed.substring(i + 1) : trimmed;
    final values = rest
        .split(RegExp(r'[,，]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (values.isNotEmpty) tags.putIfAbsent(ns, () => []).addAll(values);
  }
  String cover;
  try {
    cover = Uri.file(comic.coverFile.path).toString();
  } catch (_) {
    cover = comic.cover;
  }
  store.saveSnapshot(
    key,
    LocalDetailSnapshot(
      localComicId: key,
      title: existing?.title ?? comic.title,
      subTitle: existing?.subTitle,
      cover: (existing?.cover.isNotEmpty ?? false) ? existing!.cover : cover,
      description: description.trim().isEmpty ? null : description.trim(),
      tags: tags,
      uploader: existing?.uploader,
      uploadTime: existing?.uploadTime,
      updateTime: existing?.updateTime,
      stars: existing?.stars,
      maxPage: existing?.maxPage,
      sourceKey: existing?.sourceKey ?? comic.sourceKey,
      sourceComicId: existing?.sourceComicId ?? comic.id,
      originalUrl: existing?.originalUrl,
      lastSyncedAt: DateTime.now(),
    ),
    replace: true,
  );
}
