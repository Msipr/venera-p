import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:venera/foundation/appdata.dart';

/// A user-defined, device-local tab group definition (Phase 1C-1).
///
/// Groups are global definitions shared by both panes; they are not a
/// navigation container. Each tab keeps its own Navigator and references
/// at most one group via `TabItem.groupId` (null = ungrouped, the
/// default). Group data is local-only and never cloud-synced.
class TabGroup {
  const TabGroup({
    required this.id,
    required this.name,
    this.colorValue,
    this.sortOrder = 0,
    this.collapsed = false,
    required this.createdAt,
  });

  final String id;

  /// Duplicate names are allowed; identity is [id].
  final String name;
  final int? colorValue;
  final int sortOrder;

  /// Persisted user preference only. Temporary overview expansion must
  /// never write this field.
  final bool collapsed;

  /// Epoch milliseconds; used only as a stable sort tie-breaker/display.
  final int createdAt;

  TabGroup copyWith({
    String? name,
    int? colorValue,
    bool clearColor = false,
    int? sortOrder,
    bool? collapsed,
  }) {
    return TabGroup(
      id: id,
      name: name ?? this.name,
      colorValue: clearColor ? null : (colorValue ?? this.colorValue),
      sortOrder: sortOrder ?? this.sortOrder,
      collapsed: collapsed ?? this.collapsed,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'colorValue': colorValue,
    'sortOrder': sortOrder,
    'collapsed': collapsed,
    'createdAt': createdAt,
  };

  static TabGroup? tryFromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || id.isEmpty) return null;
    return TabGroup(
      id: id,
      name: raw['name']?.toString() ?? '',
      colorValue: (raw['colorValue'] as num?)?.toInt(),
      sortOrder: (raw['sortOrder'] as num?)?.toInt() ?? 0,
      collapsed: raw['collapsed'] == true,
      createdAt: (raw['createdAt'] as num?)?.toInt() ?? 0,
    );
  }

  /// Stable ordering: (sortOrder, createdAt, id).
  static int compare(TabGroup a, TabGroup b) {
    final byOrder = a.sortOrder.compareTo(b.sortOrder);
    if (byOrder != 0) return byOrder;
    final byCreated = a.createdAt.compareTo(b.createdAt);
    if (byCreated != 0) return byCreated;
    return a.id.compareTo(b.id);
  }
}

/// Singleton holder of all [TabGroup] definitions, shared by both panes
/// and the session manager. Definitions persist in
/// `appdata.settings['tabGroups']`, separate from tab sessions.
class TabGroupManager with ChangeNotifier {
  TabGroupManager._();

  static final TabGroupManager instance = TabGroupManager._();

  final List<TabGroup> _groups = [];
  bool _initialized = false;

  // Narrow business mutex: group-related operations queue behind an
  // in-flight delete transaction instead of being rejected. Normal tab
  // open/close/switch/reading operations never take this lock.
  Future<void> _groupOpQueue = Future<void>.value();

  bool get isInitialized => _initialized;

  List<TabGroup> get groups {
    final sorted = List<TabGroup>.of(_groups)..sort(TabGroup.compare);
    return List.unmodifiable(sorted);
  }

  /// True for legacy `tabGroups` definitions and for custom groups that
  /// exist only in a valid unified `tabGroupsV2` store (Phase 1C-2H.6
  /// unblock), so session restore keeps V2-only custom membership.
  /// AutoSource V2 groups are derived by sourceKey and are never a
  /// TabItem.groupId target, so they are not accepted here.
  bool contains(String? groupId) {
    if (groupId == null) return false;
    if (_groups.any((g) => g.id == groupId)) return true;
    return _validV2CustomGroupIds().contains(groupId);
  }

  /// Self-contained mirror of the V2 validity rules in
  /// tab_source_group.dart (`parseValidTabGroupsV2`): importing that
  /// file here would cycle (it imports tab_system, which imports this
  /// file). Returns custom groupIds only when the whole V2 store is
  /// structurally valid; any defect yields an empty set, so dangling
  /// references are still cleaned up exactly as before.
  Set<String> _validV2CustomGroupIds() {
    final raw = appdata.settings['tabGroupsV2'];
    if (raw is! Map || raw['schemaVersion'] != 2) return const {};
    if (raw['groups'] is! List || raw['migration'] is! Map) return const {};
    final migration = raw['migration'] as Map;
    if (migration['schemaVersion'] != 2 ||
        migration['migrationVersion'] != 1) {
      return const {};
    }
    final oldDigest = migration['oldKeysSha256'];
    final sourceDigest = migration['sourceKeysSha256'];
    final sourceCount = migration['sourceCount'];
    if (oldDigest is! String || oldDigest.length != 64) return const {};
    if (sourceDigest is! String || sourceDigest.length != 64) return const {};
    if (sourceCount is! int || sourceCount < 0) return const {};
    if (migration['completedAt'] is! int) return const {};
    final seen = <String>{};
    final customIds = <String>{};
    final pinnedKeys = <String>[];
    for (final entry in raw['groups'] as List) {
      if (entry is! Map) return const {};
      final id = entry['groupId'];
      if (id is! String || id.trim().isEmpty) return const {};
      final groupId = id.trim();
      if (!seen.add(groupId)) return const {};
      final presentation = entry['presentationType'];
      if (presentation != 'section' && presentation != 'cardGroup') {
        return const {};
      }
      switch (entry['originType']) {
        case 'custom':
          customIds.add(groupId);
        case 'autoSource':
          final sk = entry['sourceKey'];
          if (sk is! String) return const {};
          final key = sk.trim();
          if (key.isEmpty || key == 'local' || key == '__other__') {
            return const {};
          }
          if (entry['isPinned'] == true) {
            if (groupId != 'src:$key') return const {};
            pinnedKeys.add(key);
          }
        default:
          return const {};
      }
    }
    if (pinnedKeys.length != sourceCount) return const {};
    final digest = sha256
        .convert(utf8.encode(jsonEncode([...pinnedKeys]..sort())))
        .toString();
    if (digest != sourceDigest) return const {};
    return customIds;
  }

  TabGroup? byId(String? groupId) {
    if (groupId == null) return null;
    for (final g in _groups) {
      if (g.id == groupId) return g;
    }
    return null;
  }

  /// Returns [groupId] if it references an existing group, else null
  /// (dangling-reference cleanup at every restore entry point).
  String? validate(String? groupId) => contains(groupId) ? groupId : null;

  void init() {
    if (_initialized) return;
    _initialized = true;
    reloadFromSettings();
  }

  /// Re-reads definitions from settings (tolerant: bad entries skipped).
  void reloadFromSettings() {
    _groups.clear();
    final raw = appdata.settings['tabGroups'];
    if (raw is List) {
      for (final entry in raw) {
        final group = TabGroup.tryFromJson(entry);
        if (group != null && !_groups.any((g) => g.id == group.id)) {
          _groups.add(group);
        }
      }
    }
  }

  @visibleForTesting
  void resetForTesting() {
    _groups.clear();
    _initialized = false;
    _groupOpQueue = Future<void>.value();
  }

  void _writeSettings() {
    appdata.settings['tabGroups'] = groups.map((g) => g.toJson()).toList();
  }

  /// Runs [op] serialized with other group operations (including the
  /// delete transaction). Errors propagate to the caller; the queue
  /// itself never wedges.
  Future<T> runGroupOperation<T>(Future<T> Function() op) {
    final result = _groupOpQueue.then((_) => op());
    _groupOpQueue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<TabGroup> createGroup(String name, {int? colorValue}) {
    return runGroupOperation(() async {
      init();
      final group = TabGroup(
        id: const Uuid().v4(),
        name: name,
        colorValue: colorValue,
        sortOrder: _groups.isEmpty
            ? 0
            : _groups.map((g) => g.sortOrder).reduce((a, b) => a > b ? a : b) +
                  1,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      );
      _groups.add(group);
      _writeSettings();
      await appdata.saveData(false);
      notifyListeners();
      return group;
    });
  }

  Future<void> updateGroup(TabGroup updated) {
    return runGroupOperation(() async {
      init();
      final index = _groups.indexWhere((g) => g.id == updated.id);
      if (index < 0) return;
      _groups[index] = updated;
      _writeSettings();
      await appdata.saveData(false);
      notifyListeners();
    });
  }

  /// Internal definition removal used by the delete transaction, which
  /// owns persistence and notification. Not a standalone delete API.
  void removeDefinitionInternal(String groupId) {
    _groups.removeWhere((g) => g.id == groupId);
    _writeSettings();
  }

  /// Internal definition restore used by transaction rollback.
  void restoreDefinitionInternal(TabGroup group) {
    if (!_groups.any((g) => g.id == group.id)) {
      _groups.add(group);
    }
    _writeSettings();
  }

  void notifyGroupsChanged() => notifyListeners();
}
