/// Cross-source same-work alias mapping (Stage 7B-2). Pure Dart, no
/// UI/DB dependencies; persistence and detail-page wiring land in 7B-3.
///
/// A member key is `'$sourceKey@$comicId'`. Empty keys and keys whose
/// source was uninstalled (`Unknown:*`) are never accepted.
library;

bool isUsableComicKey(String key) {
  final i = key.indexOf('@');
  if (i <= 0 || i >= key.length - 1) return false;
  final sourceKey = key.substring(0, i);
  return sourceKey.isNotEmpty && !sourceKey.startsWith('Unknown:');
}

List<String> _normalizeMembers(Iterable<dynamic> raw) {
  final seen = <String>{};
  final result = <String>[];
  for (final e in raw) {
    final key = '$e'.trim();
    if (isUsableComicKey(key) && seen.add(key)) result.add(key);
  }
  return result;
}

class ComicAliasGroup {
  final String id;
  final String canonicalTitle;
  final List<String> members;
  final int updatedAtMs;

  ComicAliasGroup({
    required this.id,
    required this.canonicalTitle,
    required List<String> members,
    this.updatedAtMs = 0,
  }) : members = List.unmodifiable(_normalizeMembers(members));

  ComicAliasGroup copyWith({
    String? canonicalTitle,
    List<String>? members,
    int? updatedAtMs,
  }) =>
      ComicAliasGroup(
        id: id,
        canonicalTitle: canonicalTitle ?? this.canonicalTitle,
        members: members ?? this.members,
        updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'canonicalTitle': canonicalTitle,
        'members': members,
        'updatedAtMs': updatedAtMs,
      };

  static ComicAliasGroup? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}'.trim();
    final membersRaw = raw['members'];
    if (id.isEmpty || membersRaw is! List) return null;
    final members = _normalizeMembers(membersRaw);
    if (members.length < 2) return null;
    return ComicAliasGroup(
      id: id,
      canonicalTitle: '${raw['canonicalTitle'] ?? ''}',
      members: members,
      updatedAtMs: (raw['updatedAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

List<ComicAliasGroup> parseComicAliasGroups(dynamic raw) {
  if (raw is! List) return const [];
  final result = <ComicAliasGroup>[];
  final seenIds = <String>{};
  for (final e in raw) {
    final g = ComicAliasGroup.fromJson(e);
    if (g != null && seenIds.add(g.id)) result.add(g);
  }
  return result;
}

List<Map<String, dynamic>> comicAliasGroupsToJson(
        List<ComicAliasGroup> groups) =>
    [for (final g in groups) g.toJson()];

/// Bind two keys into one logical work. Same/illegal keys are a no-op.
/// One side grouped -> join that group; two different groups -> merge
/// them (member union); neither grouped -> create a new group.
List<ComicAliasGroup> bindComicAlias(
  List<ComicAliasGroup> groups,
  String keyA,
  String keyB, {
  String? preferredTitle,
  int? nowMs,
}) {
  final a = keyA.trim();
  final b = keyB.trim();
  if (a == b || !isUsableComicKey(a) || !isUsableComicKey(b)) {
    return groups;
  }
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  ComicAliasGroup? groupA;
  ComicAliasGroup? groupB;
  for (final g in groups) {
    if (g.members.contains(a)) groupA = g;
    if (g.members.contains(b)) groupB = g;
  }
  if (groupA != null && identical(groupA, groupB)) return groups;
  final title = (preferredTitle?.trim().isNotEmpty ?? false)
      ? preferredTitle!.trim()
      : (groupA?.canonicalTitle.isNotEmpty ?? false)
          ? groupA!.canonicalTitle
          : (groupB?.canonicalTitle ?? '');
  if (groupA == null && groupB == null) {
    final existingIds = {for (final g in groups) g.id};
    var newId = 'alias:$a';
    var n = 2;
    while (existingIds.contains(newId)) {
      newId = 'alias:$a#$n';
      n++;
    }
    return [
      ...groups,
      ComicAliasGroup(
        id: newId,
        canonicalTitle: title,
        members: [a, b],
        updatedAtMs: now,
      ),
    ];
  }
  final survivor = groupA ?? groupB!;
  final mergedMembers = <String>{
    ...survivor.members,
    if (groupA != null && groupB != null) ...groupB.members,
    a,
    b,
  }.toList();
  return [
    for (final g in groups)
      if (!identical(g, groupA) && !identical(g, groupB)) g,
    survivor.copyWith(
      canonicalTitle: title,
      members: mergedMembers,
      updatedAtMs: now,
    ),
  ];
}

/// Remove one member; a group left with fewer than 2 members dissolves.
List<ComicAliasGroup> unbindComicAlias(
  List<ComicAliasGroup> groups,
  String key, {
  int? nowMs,
}) {
  final k = key.trim();
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  final result = <ComicAliasGroup>[];
  for (final g in groups) {
    if (!g.members.contains(k)) {
      result.add(g);
      continue;
    }
    final rest = g.members.where((m) => m != k).toList();
    if (rest.length >= 2) {
      result.add(g.copyWith(members: rest, updatedAtMs: now));
    }
  }
  return result;
}

List<ComicAliasGroup> renameComicAliasGroup(
  List<ComicAliasGroup> groups,
  String groupId,
  String newTitle, {
  int? nowMs,
}) {
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  return [
    for (final g in groups)
      if (g.id == groupId)
        g.copyWith(canonicalTitle: newTitle.trim(), updatedAtMs: now)
      else
        g,
  ];
}

List<ComicAliasGroup> deleteComicAliasGroup(
        List<ComicAliasGroup> groups, String groupId) =>
    [for (final g in groups) if (g.id != groupId) g];

/// memberKey -> workKey (the group's id). [onlineBindings] maps an
/// existing local key to its online key (OnlineBinding one hop); when
/// that online key belongs to an alias group, the local key resolves
/// transitively to the same workKey.
Map<String, String> buildComicAliasLookup(
  List<ComicAliasGroup> groups, {
  Map<String, String> onlineBindings = const {},
}) {
  final lookup = <String, String>{};
  for (final g in groups) {
    for (final m in g.members) {
      lookup[m] = g.id;
    }
  }
  onlineBindings.forEach((localKey, onlineKey) {
    final local = localKey.trim();
    final online = onlineKey.trim();
    if (!isUsableComicKey(local) || !isUsableComicKey(online)) return;
    if (lookup.containsKey(local)) return;
    lookup[local] = lookup[online] ?? online;
  });
  return lookup;
}
