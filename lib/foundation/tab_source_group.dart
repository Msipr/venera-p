import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/tab_system.dart';

/// Phase 1C-2C: derived comic-source grouping. Pure derivation over the
/// live tab list; never mutates tabs, order, or groupId.
const String otherSourceGroupKey = '__other__';

/// Stable source identity of a tab: intent.sourceKey, falling back to
/// params['sourceKey']. Display names (subtitle/title) are never used.
String? tabStableSourceKey(TabItem tab) {
  final intent = tab.intent;
  final raw = intent?.sourceKey ?? intent?.params['sourceKey']?.toString();
  final key = raw?.trim();
  return (key == null || key.isEmpty) ? null : key;
}

/// Group key for [tab]: its stable source key when that source is known,
/// otherwise [otherSourceGroupKey] (local / unknown / empty / deleted).
String sourceGroupKeyOf(
  TabItem tab, {
  required bool Function(String key) isKnownSource,
}) {
  final key = tabStableSourceKey(tab);
  if (key == null || key == 'local' || !isKnownSource(key)) {
    return otherSourceGroupKey;
  }
  return key;
}

class SourceGroupSection {
  const SourceGroupSection({
    required this.key,
    required this.displayName,
    required this.tabs,
  });

  final String key;
  final String displayName;
  final List<TabItem> tabs;
}

/// Sections in first-appearance order (Other last); tabs keep their
/// original controller order within each section.
List<SourceGroupSection> groupTabsBySource(
  List<TabItem> tabs, {
  required bool Function(String key) isKnownSource,
  String? Function(String key)? sourceNameOf,
  Set<String> pinnedKeys = const {},
}) {
  final byKey = <String, List<TabItem>>{};
  for (final tab in tabs) {
    // Pinned tabs live in their A-generated container, never in the
    // unpinned derivation (and never in Other when uninstalled).
    if (pinnedKeys.contains(tabStableSourceKey(tab))) continue;
    final key = sourceGroupKeyOf(tab, isKnownSource: isKnownSource);
    byKey.putIfAbsent(key, () => []).add(tab);
  }
  // Map preserves insertion (first-appearance) order; Dart sort is not
  // stable, so move Other to the end explicitly instead of sorting.
  final keys = [
    for (final key in byKey.keys)
      if (key != otherSourceGroupKey) key,
    if (byKey.containsKey(otherSourceGroupKey)) otherSourceGroupKey,
  ];
  return [
    for (final key in keys)
      SourceGroupSection(
        key: key,
        displayName: key == otherSourceGroupKey
            ? 'Other'
            : (sourceNameOf?.call(key)?.trim().isNotEmpty == true
                  ? sourceNameOf!(key)!.trim()
                  : key),
        tabs: byKey[key]!,
      ),
  ];
}

/// Tabs visible in source view: sections not in [collapsedKeys], except
/// the section containing [activeTabId] is temporarily expanded locally
/// (the persisted collapsed set itself is never modified here).
List<TabItem> visibleSourceTabs(
  List<SourceGroupSection> sections, {
  required Set<String> collapsedKeys,
  String? activeTabId,
}) {
  final visible = <TabItem>[];
  for (final section in sections) {
    final isActiveSection =
        activeTabId != null && section.tabs.any((t) => t.id == activeTabId);
    if (!collapsedKeys.contains(section.key) || isActiveSection) {
      visible.addAll(section.tabs);
    }
  }
  return visible;
}

/// Phase 1C-2G.3: normalize a pane name to left/right/single; unknown
/// names fall back to 'pane'. Desktop identity always uses desktopId,
/// never the desktop display name.
String normalizeSourcePaneName(String? name) => switch (name) {
  'left' || 'right' || 'single' => name!,
  _ => 'pane',
};

bool isTemporaryDesktopId(String? desktopId) =>
    desktopId == null ||
    desktopId.isEmpty ||
    desktopId.startsWith('_standalone_shell_');

/// Scope key for collapse/view prefs. Formal desktops use their stable
/// desktopId; temporary shells use a per-controller-instance key so two
/// temporary 'left' panes never share state and never pollute the
/// formal namespace.
String sourcePrefsScopeKey({
  required String? desktopId,
  required String? paneName,
  required Object temporaryIdentity,
}) {
  final pane = normalizeSourcePaneName(paneName);
  if (isTemporaryDesktopId(desktopId)) {
    return 'tmp:${identityHashCode(temporaryIdentity)}|$pane';
  }
  return 'desk:$desktopId|$pane';
}

/// Parse a versioned prefs map {version:1, scopes:{desktopId:{pane:value}}}.
/// Any missing/wrong-typed/corrupt input safely falls back to empty.
Map<String, Map<String, dynamic>> parseVersionedSourcePrefs(dynamic raw) {
  final out = <String, Map<String, dynamic>>{};
  if (raw is! Map || raw['version'] != 1 || raw['scopes'] is! Map) {
    return out;
  }
  (raw['scopes'] as Map).forEach((desktop, panes) {
    if (desktop is String && desktop.isNotEmpty && panes is Map) {
      final m = <String, dynamic>{};
      panes.forEach((pane, value) {
        if (pane is String) m[pane] = value;
      });
      out[desktop] = m;
    }
  });
  return out;
}

Map<String, dynamic> encodeVersionedSourcePrefs(
  Map<String, Map<String, dynamic>> scopes,
) => {'version': 1, 'scopes': scopes};

/// Collapsed-state store split by (desktopKey, paneName) scope
/// (Phase 1C-2G.3). Only the user's own collapse choices are stored;
/// temporary expansion of the active section is derived at build time
/// and never written here. Legacy unscoped entry points are retained
/// for old callers/tests and operate on a dedicated legacy scope.
class SourceGroupCollapseStore extends ChangeNotifier {
  SourceGroupCollapseStore._();
  static final SourceGroupCollapseStore instance = SourceGroupCollapseStore._();

  static const String legacyScope = '__legacy__';
  final Map<String, Set<String>> _byScope = {};
  final Map<String, String> _viewModeByScope = {};
  // Phase 1C-2H.3: group-overlay memory for temporary shells only
  // (formal desktops persist it in tabGroupOverlayPrefs). groupId only.
  final Map<String, String> _overlayGroupIdByScope = {};
  // Phase 1C-2H.4: temp-ungrouped records for temporary shells only
  // (formal desktops persist them in tabTempUngroupedPrefs).
  final Map<String, Set<String>> _tempUngroupedByScope = {};
  Set<String> tempUngroupedIn(String scope) =>
      Set.unmodifiable(_tempUngroupedByScope[scope] ?? const {});
  void setTempUngroupedIn(String scope, Set<String> tabIds) {
    if (tabIds.isEmpty) {
      _tempUngroupedByScope.remove(scope);
    } else {
      _tempUngroupedByScope[scope] = {...tabIds};
    }
  }

  String? viewModeIn(String scope) => _viewModeByScope[scope];
  void setViewModeIn(String scope, String mode) =>
      _viewModeByScope[scope] = mode;
  String? overlayGroupIdIn(String scope) => _overlayGroupIdByScope[scope];
  void setOverlayGroupIdIn(String scope, String? groupId) {
    if (groupId == null) {
      _overlayGroupIdByScope.remove(scope);
    } else {
      _overlayGroupIdByScope[scope] = groupId;
    }
  }

  Set<String> get collapsedKeys => _byScope.putIfAbsent(legacyScope, () => {});
  Set<String> collapsedKeysIn(String scope) =>
      Set.unmodifiable(_byScope[scope] ?? const {});
  bool isCollapsed(String key) => collapsedKeys.contains(key);
  bool isCollapsedIn(String scope, String key) =>
      _byScope[scope]?.contains(key) ?? false;

  void toggle(String key) => toggleIn(legacyScope, key);
  void toggleIn(String scope, String key) {
    final set = _byScope.putIfAbsent(scope, () => {});
    if (!set.remove(key)) set.add(key);
    notifyListeners();
  }

  /// Replace a scope's collapsed set (e.g. loaded from persistence).
  void loadScope(String scope, Iterable<String> keys) {
    _byScope[scope] = {...keys};
    notifyListeners();
  }

  void reset() {
    _byScope.clear();
    _viewModeByScope.clear();
    _overlayGroupIdByScope.clear();
    _tempUngroupedByScope.clear();
    notifyListeners();
  }
}

// ---- Phase 1C-2G.4 Pinned Sources (A) + display prefs (B) ----
// A: global ordered sourceKeys. B: per-source display config. C stays
// the 2G.3 desktopId x pane collapse/view prefs. Three independent keys.

bool isPinnableSourceKey(String? key) {
  final k = key?.trim();
  return k != null && k.isNotEmpty && k != 'local' && k != otherSourceGroupKey;
}

List<String> parsePinnedSources(dynamic raw) {
  if (raw is! Map || raw['version'] != 1 || raw['keys'] is! List) return [];
  final out = <String>[];
  for (final e in raw['keys'] as List) {
    if (e is String && isPinnableSourceKey(e) && !out.contains(e.trim())) {
      out.add(e.trim());
    }
  }
  return out;
}

Map<String, dynamic> encodePinnedSources(List<String> keys) => {
  'version': 1,
  'keys': parsePinnedSources({'version': 1, 'keys': keys}),
};

List<String> pinSourceKey(List<String> keys, String key) =>
    (!isPinnableSourceKey(key) || keys.contains(key.trim()))
    ? List.of(keys)
    : [...keys, key.trim()];

List<String> unpinSourceKey(List<String> keys, String key) => [
  for (final k in keys)
    if (k != key.trim()) k,
];

List<String> reorderPinnedSourceKey(
  List<String> keys,
  String key,
  int newIndex,
) {
  final out = List<String>.of(keys);
  final old = out.indexOf(key.trim());
  if (old < 0) return out;
  out.removeAt(old);
  out.insert(newIndex.clamp(0, out.length), key.trim());
  return out;
}

/// Stage I-1: per-group idle policy. Null on a group/prefs record is
/// equivalent to [inherit]; invalid persisted values parse to null.
enum TabIdleGroupPolicy { inherit, exempt, customDays }

TabIdleGroupPolicy? parseTabIdleGroupPolicy(dynamic raw) => switch (raw) {
  'inherit' => TabIdleGroupPolicy.inherit,
  'exempt' => TabIdleGroupPolicy.exempt,
  'customDays' => TabIdleGroupPolicy.customDays,
  _ => null,
};

String? tabIdleGroupPolicyToJson(TabIdleGroupPolicy? policy) => policy?.name;

/// Valid idle-days override is an int in 1..365; anything else is null.
int? parseTabIdleDaysOverride(dynamic raw) =>
    (raw is int && raw >= 1 && raw <= 365) ? raw : null;

class SourceDisplayPrefs {
  const SourceDisplayPrefs({
    this.displayName,
    this.icon,
    this.cover,
    this.layout,
    this.idlePolicy,
    this.idleDaysOverride,
  });
  final String? displayName;
  final String? icon;
  final String? cover;
  final String? layout;
  final TabIdleGroupPolicy? idlePolicy;
  final int? idleDaysOverride;

  SourceDisplayPrefs copyWith({
    String? displayName,
    String? icon,
    String? cover,
    String? layout,
    TabIdleGroupPolicy? idlePolicy,
    int? idleDaysOverride,
    bool clearIdlePolicy = false,
    bool clearIdleDaysOverride = false,
  }) => SourceDisplayPrefs(
    displayName: displayName ?? this.displayName,
    icon: icon ?? this.icon,
    cover: cover ?? this.cover,
    layout: layout ?? this.layout,
    idlePolicy: clearIdlePolicy ? null : (idlePolicy ?? this.idlePolicy),
    idleDaysOverride: clearIdleDaysOverride
        ? null
        : parseTabIdleDaysOverride(idleDaysOverride ?? this.idleDaysOverride),
  );

  Map<String, dynamic> toJson() => {
    if (displayName != null) 'displayName': displayName,
    if (icon != null) 'icon': icon,
    if (cover != null) 'cover': cover,
    if (layout != null) 'layout': layout,
    if (idlePolicy != null) 'idlePolicy': tabIdleGroupPolicyToJson(idlePolicy),
    if (parseTabIdleDaysOverride(idleDaysOverride) != null)
      'idleDaysOverride': idleDaysOverride,
  };
  static SourceDisplayPrefs? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    String? str(String k) =>
        raw[k] is String && (raw[k] as String).trim().isNotEmpty
        ? (raw[k] as String).trim()
        : null;
    return SourceDisplayPrefs(
      displayName: str('displayName'),
      icon: str('icon'),
      cover: str('cover'),
      layout: str('layout'),
      idlePolicy: parseTabIdleGroupPolicy(raw['idlePolicy']),
      idleDaysOverride: parseTabIdleDaysOverride(raw['idleDaysOverride']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SourceDisplayPrefs &&
      other.displayName == displayName &&
      other.icon == icon &&
      other.cover == cover &&
      other.layout == layout &&
      other.idlePolicy == idlePolicy &&
      other.idleDaysOverride == idleDaysOverride;

  @override
  int get hashCode => Object.hash(
    displayName,
    icon,
    cover,
    layout,
    idlePolicy,
    idleDaysOverride,
  );
}

Map<String, SourceDisplayPrefs> parseSourceDisplayPrefs(dynamic raw) {
  if (raw is! Map || raw['version'] != 1 || raw['sources'] is! Map) return {};
  final out = <String, SourceDisplayPrefs>{};
  (raw['sources'] as Map).forEach((k, v) {
    if (k is String && isPinnableSourceKey(k)) {
      final prefs = SourceDisplayPrefs.fromJson(v);
      if (prefs != null) out[k.trim()] = prefs;
    }
  });
  return out;
}

Map<String, dynamic> encodeSourceDisplayPrefs(
  Map<String, SourceDisplayPrefs> prefs,
) => {
  'version': 1,
  'sources': {for (final e in prefs.entries) e.key: e.value.toJson()},
};

enum PinnedSourceState { loaded, unavailable, undetermined }

class PinnedSourceContainer {
  const PinnedSourceContainer({
    required this.key,
    required this.state,
    required this.displayName,
    required this.tabs,
    this.displayPrefs,
  });
  final String key;
  final PinnedSourceState state;
  final String displayName;
  final List<TabItem> tabs;
  final SourceDisplayPrefs? displayPrefs;
}

/// Containers are generated from A's ordered key list (never only from
/// existing tabs), then associated with loaded source / tabs / B prefs.
/// A pinned tab keeps its container even when the source is unknown
/// (uninstalled): it never falls into Other. Manager-not-initialized
/// is undetermined, never unavailable.
List<PinnedSourceContainer> buildPinnedContainers({
  required List<String> pinnedKeys,
  required List<TabItem> tabs,
  required bool Function(String key) isKnownSource,
  required bool managerInitialized,
  String? Function(String key)? sourceNameOf,
  Map<String, SourceDisplayPrefs> displayPrefs = const {},
}) {
  return [
    for (final key in parsePinnedSources(encodePinnedSources(pinnedKeys)))
      PinnedSourceContainer(
        key: key,
        state: isKnownSource(key)
            ? PinnedSourceState.loaded
            : managerInitialized
            ? PinnedSourceState.unavailable
            : PinnedSourceState.undetermined,
        displayName:
            displayPrefs[key]?.displayName ??
            (sourceNameOf?.call(key)?.trim().isNotEmpty == true
                ? sourceNameOf!(key)!.trim()
                : key),
        tabs: [
          for (final t in tabs)
            if (tabStableSourceKey(t) == key) t,
        ],
        displayPrefs: displayPrefs[key],
      ),
  ];
}

// ---- Phase 1C-2H.1 unified Tab Group V2 model + migration ----
// V2 (tabGroupsV2) is the sole write target. Old keys tabPinnedSources
// and tabGroups are retained read-only for one version, never dual
// written. Membership is runtime-derived only: custom via
// TabItem.groupId, autoSource via stable sourceKey. No memberTabIds
// persistence table exists.

const String tabGroupsV2Key = 'tabGroupsV2';
const int tabGroupsV2SchemaVersion = 2;
const int tabGroupsV2MigrationVersion = 1;

enum TabGroupOriginType { autoSource, custom }

enum TabGroupPresentationType { section, cardGroup }

class UnifiedTabGroup {
  const UnifiedTabGroup({
    required this.groupId,
    required this.originType,
    this.presentationType = TabGroupPresentationType.section,
    this.isPinned = false,
    this.sourceKey,
    this.sortOrder = 0,
    this.createdAt = 0,
    this.nameOverride,
    this.colorValue,
    this.idlePolicy,
    this.idleDaysOverride,
  });

  final String groupId;
  final TabGroupOriginType originType;
  final TabGroupPresentationType presentationType;

  /// Only meaningful for autoSource; custom groups are inherently
  /// persistent and never carry isPinned=true.
  final bool isPinned;
  final String? sourceKey;
  final int sortOrder;
  final int createdAt;

  /// Group-level name override. For custom groups this holds the group
  /// name; for pinned autoSource it overrides B/source name.
  final String? nameOverride;
  final int? colorValue;
  final TabIdleGroupPolicy? idlePolicy;
  final int? idleDaysOverride;

  static String pinnedGroupId(String sourceKey) => 'src:${sourceKey.trim()}';

  UnifiedTabGroup copyWith({
    TabGroupPresentationType? presentationType,
    bool? isPinned,
    int? sortOrder,
    String? nameOverride,
    bool clearNameOverride = false,
    TabIdleGroupPolicy? idlePolicy,
    int? idleDaysOverride,
    bool clearIdlePolicy = false,
    bool clearIdleDaysOverride = false,
  }) => UnifiedTabGroup(
    groupId: groupId,
    originType: originType,
    presentationType: presentationType ?? this.presentationType,
    isPinned:
        originType == TabGroupOriginType.autoSource &&
        (isPinned ?? this.isPinned),
    sourceKey: sourceKey,
    sortOrder: sortOrder ?? this.sortOrder,
    createdAt: createdAt,
    nameOverride: clearNameOverride
        ? null
        : (nameOverride ?? this.nameOverride),
    colorValue: colorValue,
    idlePolicy: clearIdlePolicy ? null : (idlePolicy ?? this.idlePolicy),
    idleDaysOverride: clearIdleDaysOverride
        ? null
        : parseTabIdleDaysOverride(idleDaysOverride ?? this.idleDaysOverride),
  );

  bool get isPersistent => originType == TabGroupOriginType.custom || isPinned;

  Map<String, dynamic> toJson() => {
    'groupId': groupId,
    'originType': originType.name,
    'presentationType': presentationType.name,
    'isPinned': originType == TabGroupOriginType.autoSource && isPinned,
    'sourceKey': sourceKey,
    'sortOrder': sortOrder,
    'createdAt': createdAt,
    'nameOverride': nameOverride,
    'colorValue': colorValue,
    if (idlePolicy != null) 'idlePolicy': tabIdleGroupPolicyToJson(idlePolicy),
    if (parseTabIdleDaysOverride(idleDaysOverride) != null)
      'idleDaysOverride': idleDaysOverride,
  };

  /// Strict parse: unknown enums / bad identity return null (entry is
  /// invalid, never guessed). Custom isPinned is normalized to false.
  static UnifiedTabGroup? tryFromJson(dynamic raw) {
    if (raw is! Map) return null;
    final groupId = raw['groupId'];
    if (groupId is! String || groupId.trim().isEmpty) return null;
    final origin = switch (raw['originType']) {
      'autoSource' => TabGroupOriginType.autoSource,
      'custom' => TabGroupOriginType.custom,
      _ => null,
    };
    if (origin == null) return null;
    final presentation = switch (raw['presentationType']) {
      'section' => TabGroupPresentationType.section,
      'cardGroup' => TabGroupPresentationType.cardGroup,
      _ => null,
    };
    if (presentation == null) return null;
    String? sourceKey;
    if (origin == TabGroupOriginType.autoSource) {
      final sk = raw['sourceKey'];
      if (sk is! String || !isPinnableSourceKey(sk)) return null;
      sourceKey = sk.trim();
      // Pinned autoSource identity is deterministic.
      if (raw['isPinned'] == true &&
          groupId.trim() != pinnedGroupId(sourceKey)) {
        return null;
      }
    }
    int intOf(String k) => raw[k] is num ? (raw[k] as num).toInt() : 0;
    final name = raw['nameOverride'];
    return UnifiedTabGroup(
      groupId: groupId.trim(),
      originType: origin,
      presentationType: presentation,
      isPinned:
          origin == TabGroupOriginType.autoSource && raw['isPinned'] == true,
      sourceKey: sourceKey,
      sortOrder: intOf('sortOrder'),
      createdAt: intOf('createdAt'),
      nameOverride: name is String && name.trim().isNotEmpty
          ? name.trim()
          : null,
      colorValue: raw['colorValue'] is num
          ? (raw['colorValue'] as num).toInt()
          : null,
      idlePolicy: parseTabIdleGroupPolicy(raw['idlePolicy']),
      idleDaysOverride: parseTabIdleDaysOverride(raw['idleDaysOverride']),
    );
  }

  static int compare(UnifiedTabGroup a, UnifiedTabGroup b) {
    final byOrder = a.sortOrder.compareTo(b.sortOrder);
    if (byOrder != 0) return byOrder;
    final byCreated = a.createdAt.compareTo(b.createdAt);
    if (byCreated != 0) return byCreated;
    return a.groupId.compareTo(b.groupId);
  }

  @override
  bool operator ==(Object other) =>
      other is UnifiedTabGroup &&
      other.groupId == groupId &&
      other.originType == originType &&
      other.presentationType == presentationType &&
      other.isPinned == isPinned &&
      other.sourceKey == sourceKey &&
      other.sortOrder == sortOrder &&
      other.createdAt == createdAt &&
      other.nameOverride == nameOverride &&
      other.colorValue == colorValue &&
      other.idlePolicy == idlePolicy &&
      other.idleDaysOverride == idleDaysOverride;

  @override
  int get hashCode => Object.hash(
    groupId,
    originType,
    presentationType,
    isPinned,
    sourceKey,
    sortOrder,
    createdAt,
    nameOverride,
    colorValue,
    idlePolicy,
    idleDaysOverride,
  );

  /// Name priority: nameOverride > B displayName > source name >
  /// sourceKey (custom falls back to groupId only if unnamed).
  String displayName({String? bDisplayName, String? sourceName}) {
    for (final candidate in [nameOverride, bDisplayName, sourceName]) {
      if (candidate != null && candidate.trim().isNotEmpty) {
        return candidate.trim();
      }
    }
    return sourceKey ?? groupId;
  }
}

class TabGroupsV2Data {
  const TabGroupsV2Data({required this.groups, required this.migration});
  final List<UnifiedTabGroup> groups;
  final Map<String, dynamic> migration;

  Map<String, dynamic> toJson() => {
    'schemaVersion': tabGroupsV2SchemaVersion,
    'groups': [for (final g in groups) g.toJson()],
    'migration': migration,
  };
}

/// Canonical JSON: map keys sorted recursively, list order preserved,
/// primitives as-is. Digests are SHA-256 over UTF-8 of this encoding;
/// no timestamps/random values enter digest inputs.
String canonicalJson(dynamic value) {
  if (value is Map) {
    final keys = value.keys.map((k) => k.toString()).toList()..sort();
    return '{${keys.map((k) => '${jsonEncode(k)}:${canonicalJson(value[k])}').join(',')}}';
  }
  if (value is List) return '[${value.map(canonicalJson).join(',')}]';
  return jsonEncode(value);
}

String sha256OfCanonical(dynamic value) =>
    sha256.convert(utf8.encode(canonicalJson(value))).toString();

/// Normalized old-key digest input: custom groups normalized to
/// identity fields in stable (sortOrder, createdAt, id) order, pinned
/// keys in original list order. Same old data => same digest.
Map<String, dynamic> normalizedOldKeysForDigest({
  required dynamic oldTabGroups,
  required dynamic oldPinnedSources,
}) {
  final customs = parseLegacyCustomGroups(oldTabGroups);
  return {
    'tabGroups': [
      for (final g in customs)
        {
          'id': g.groupId,
          'name': g.nameOverride ?? '',
          'colorValue': g.colorValue,
          'sortOrder': g.sortOrder,
          'createdAt': g.createdAt,
        },
    ],
    'tabPinnedSources': parsePinnedSources(oldPinnedSources),
  };
}

/// Legacy custom groups (old tabGroups list) in stable relative order.
/// Identity (id) is preserved verbatim; bad/duplicate entries skipped.
List<UnifiedTabGroup> parseLegacyCustomGroups(dynamic raw) {
  final out = <UnifiedTabGroup>[];
  if (raw is List) {
    for (final entry in raw) {
      if (entry is! Map) continue;
      final id = entry['id'];
      if (id is! String || id.trim().isEmpty) continue;
      if (out.any((g) => g.groupId == id.trim())) continue;
      out.add(
        UnifiedTabGroup(
          groupId: id.trim(),
          originType: TabGroupOriginType.custom,
          nameOverride: entry['name']?.toString(),
          colorValue: entry['colorValue'] is num
              ? (entry['colorValue'] as num).toInt()
              : null,
          sortOrder: entry['sortOrder'] is num
              ? (entry['sortOrder'] as num).toInt()
              : 0,
          createdAt: entry['createdAt'] is num
              ? (entry['createdAt'] as num).toInt()
              : 0,
        ),
      );
    }
  }
  out.sort(UnifiedTabGroup.compare);
  return out;
}

/// Build V2 from old keys. Scheme A: custom first in original relative
/// order, pinned sources appended in original list order, whole
/// persistent sequence renumbered step 10. Deterministic for same input
/// except migration.completedAt (excluded from digests).
TabGroupsV2Data buildTabGroupsV2FromLegacy({
  required dynamic oldTabGroups,
  required dynamic oldPinnedSources,
  required int completedAtMs,
}) {
  final customs = parseLegacyCustomGroups(oldTabGroups);
  final pinnedKeys = parsePinnedSources(oldPinnedSources);
  final groups = <UnifiedTabGroup>[];
  var order = 10;
  for (final g in customs) {
    groups.add(
      UnifiedTabGroup(
        groupId: g.groupId,
        originType: TabGroupOriginType.custom,
        presentationType: TabGroupPresentationType.section,
        sortOrder: order,
        createdAt: g.createdAt,
        nameOverride: g.nameOverride,
        colorValue: g.colorValue,
      ),
    );
    order += 10;
  }
  // A legacy custom id may collide with a pinned src:KEY id;
  // custom identity wins (scheme A order) and that pinned record is
  // skipped, otherwise the built V2 would contain duplicate groupIds
  // and migration could never validate/retry successfully.
  final customIds = {for (final g in customs) g.groupId};
  final includedPinnedKeys = [
    for (final key in pinnedKeys)
      if (!customIds.contains(UnifiedTabGroup.pinnedGroupId(key))) key,
  ];
  for (final key in includedPinnedKeys) {
    groups.add(
      UnifiedTabGroup(
        groupId: UnifiedTabGroup.pinnedGroupId(key),
        originType: TabGroupOriginType.autoSource,
        presentationType: TabGroupPresentationType.section,
        isPinned: true,
        sourceKey: key,
        sortOrder: order,
        createdAt: 0,
      ),
    );
    order += 10;
  }
  final oldDigest = sha256OfCanonical(
    normalizedOldKeysForDigest(
      oldTabGroups: oldTabGroups,
      oldPinnedSources: oldPinnedSources,
    ),
  );
  final sourceDigest = sha256OfCanonical([...includedPinnedKeys]..sort());
  return TabGroupsV2Data(
    groups: groups,
    migration: {
      'schemaVersion': tabGroupsV2SchemaVersion,
      'migrationVersion': tabGroupsV2MigrationVersion,
      'oldKeysSha256': oldDigest,
      'sourceKeysSha256': sourceDigest,
      'sourceCount': includedPinnedKeys.length,
      'completedAt': completedAtMs,
    },
  );
}

/// Full V2 validity: structure + schema/migration versions + marker +
/// dual digests recomputed from the groups themselves. Key existence
/// alone never proves validity. When old keys are supplied and V2 was
/// migrated from them, old digest must also match; callers that accept
/// a valid V2 as-is (post-migration edits) validate without old keys.
TabGroupsV2Data? parseValidTabGroupsV2(dynamic raw) {
  if (raw is! Map) return null;
  if (raw['schemaVersion'] != tabGroupsV2SchemaVersion) return null;
  if (raw['groups'] is! List || raw['migration'] is! Map) return null;
  final migration = Map<String, dynamic>.from(raw['migration'] as Map);
  if (migration['schemaVersion'] != tabGroupsV2SchemaVersion) return null;
  if (migration['migrationVersion'] != tabGroupsV2MigrationVersion) {
    return null;
  }
  final oldDigest = migration['oldKeysSha256'];
  final sourceDigest = migration['sourceKeysSha256'];
  final sourceCount = migration['sourceCount'];
  if (oldDigest is! String || oldDigest.length != 64) return null;
  if (sourceDigest is! String || sourceDigest.length != 64) return null;
  if (sourceCount is! int || sourceCount < 0) return null;
  if (migration['completedAt'] is! int) return null;
  final groups = <UnifiedTabGroup>[];
  for (final entry in raw['groups'] as List) {
    final g = UnifiedTabGroup.tryFromJson(entry);
    if (g == null) return null;
    if (groups.any((e) => e.groupId == g.groupId)) return null;
    groups.add(g);
  }
  final pinnedKeys = [
    for (final g in groups)
      if (g.originType == TabGroupOriginType.autoSource && g.isPinned)
        g.sourceKey!,
  ];
  if (pinnedKeys.length != sourceCount) return null;
  if (sha256OfCanonical([...pinnedKeys]..sort()) != sourceDigest) return null;
  groups.sort(UnifiedTabGroup.compare);
  return TabGroupsV2Data(groups: groups, migration: migration);
}

enum TabGroupsV2MigrationOutcome { alreadyValid, migrated, failed }

Future<TabGroupsV2MigrationOutcome>? _tabGroupsV2MigrationInFlight;

/// Ensure V2 exists and is valid. Valid V2 wins and is never
/// renumbered/overwritten by old keys. Missing/invalid V2 rebuilds
/// from old keys read-only. Writes go through saveData(false) Persist
/// Gate (ordinary overwrite, NOT atomic), then the actual appdata.json
/// on disk is re-read and fully re-validated before completion is
/// acknowledged. Failure keeps old keys and allows deterministic
/// retry. Concurrent calls share one in-flight migration.
Future<TabGroupsV2MigrationOutcome> ensureTabGroupsV2Migrated({
  int Function()? nowMsProvider,
  @visibleForTesting Future<void> Function()? debugAfterWriteHook,
}) {
  final inFlight = _tabGroupsV2MigrationInFlight;
  if (inFlight != null) return inFlight;
  final future = _ensureTabGroupsV2Migrated(
    nowMsProvider: nowMsProvider,
    debugAfterWriteHook: debugAfterWriteHook,
  );
  // Concurrent callers share the real outcome (alreadyValid / failed
  // must not be misreported as migrated).
  late final Future<TabGroupsV2MigrationOutcome> shared;
  shared = future.whenComplete(() {
    if (identical(_tabGroupsV2MigrationInFlight, shared)) {
      _tabGroupsV2MigrationInFlight = null;
    }
  });
  _tabGroupsV2MigrationInFlight = shared;
  return shared;
}

Future<TabGroupsV2MigrationOutcome> _ensureTabGroupsV2Migrated({
  int Function()? nowMsProvider,
  Future<void> Function()? debugAfterWriteHook,
}) async {
  if (parseValidTabGroupsV2(appdata.settings[tabGroupsV2Key]) != null) {
    return TabGroupsV2MigrationOutcome.alreadyValid;
  }
  final built = buildTabGroupsV2FromLegacy(
    oldTabGroups: appdata.settings['tabGroups'],
    oldPinnedSources: appdata.settings['tabPinnedSources'],
    completedAtMs:
        nowMsProvider?.call() ?? DateTime.now().millisecondsSinceEpoch,
  );
  final previousV2 = appdata.settings[tabGroupsV2Key];
  appdata.settings[tabGroupsV2Key] = built.toJson();
  try {
    await appdata.saveData(false);
    await debugAfterWriteHook?.call();
    // Re-read the actual file on disk; memory/save return is not proof.
    final file = File('${App.dataPath}/appdata.json');
    final decoded = jsonDecode(await file.readAsString());
    final diskV2 = decoded is Map && decoded['settings'] is Map
        ? (decoded['settings'] as Map)[tabGroupsV2Key]
        : null;
    final parsed = parseValidTabGroupsV2(diskV2);
    if (parsed == null ||
        parsed.migration['oldKeysSha256'] != built.migration['oldKeysSha256'] ||
        parsed.migration['sourceKeysSha256'] !=
            built.migration['sourceKeysSha256'] ||
        parsed.migration['sourceCount'] != built.migration['sourceCount']) {
      // Unverified V2 must not be treated as valid in memory either.
      appdata.settings[tabGroupsV2Key] = previousV2;
      return TabGroupsV2MigrationOutcome.failed;
    }
    return TabGroupsV2MigrationOutcome.migrated;
  } catch (_) {
    // Old keys untouched; next call retries deterministically.
    appdata.settings[tabGroupsV2Key] = previousV2;
    return TabGroupsV2MigrationOutcome.failed;
  }
}

/// Runtime-derived members of [group] among [tabs] (current pane only).
/// Custom via TabItem.groupId, autoSource via stable sourceKey.
List<TabItem> unifiedGroupMembers(UnifiedTabGroup group, List<TabItem> tabs) {
  return switch (group.originType) {
    TabGroupOriginType.custom => [
      for (final t in tabs)
        if (t.groupId == group.groupId) t,
    ],
    TabGroupOriginType.autoSource => [
      for (final t in tabs)
        if (tabStableSourceKey(t) == group.sourceKey) t,
    ],
  };
}

// ---- Phase 1C-2H.2 organization views/forms + V2 mutations ----
// Three views x {nonpinned auto, pinned section, pinned cardGroup,
// custom section, custom cardGroup, Other}. Persistent groups
// (custom + pinned autoSource) keep their locked presentationType in
// every view; nonpinned auto / Other follow the view (normal=flat,
// sourceSections=section, sourceGroups=cardGroup). Membership is
// unique by priority custom > pinned/nonpinned autoSource > Other
// (tempUngrouped, 2H.4, sits between custom and autoSource).

enum TabOrganizationView { normal, sourceSections, sourceGroups }

enum OrganizedGroupKind { custom, pinnedAuto, nonpinnedAuto, other, flat }

enum OrganizedGroupForm { section, cardGroup, flat }

const String flatGroupKey = '__flat__';

TabGroupPresentationType? lockedPresentationOf(UnifiedTabGroup? group) =>
    (group != null && group.isPersistent) ? group.presentationType : null;

/// Effective form for one entry in [view]. [locked] is the persistent
/// group's presentationType, or null for nonpinned auto / Other.
OrganizedGroupForm organizedFormFor({
  required TabOrganizationView view,
  required TabGroupPresentationType? locked,
}) {
  if (locked != null) {
    return locked == TabGroupPresentationType.cardGroup
        ? OrganizedGroupForm.cardGroup
        : OrganizedGroupForm.section;
  }
  return switch (view) {
    TabOrganizationView.normal => OrganizedGroupForm.flat,
    TabOrganizationView.sourceSections => OrganizedGroupForm.section,
    TabOrganizationView.sourceGroups => OrganizedGroupForm.cardGroup,
  };
}

class OrganizedTabGroup {
  const OrganizedTabGroup({
    required this.key,
    required this.kind,
    required this.form,
    required this.displayName,
    required this.tabs,
    this.group,
    this.sourceKey,
    this.pinnedState,
  });

  /// Stable UI identity: custom groupId, auto sourceKey,
  /// [otherSourceGroupKey], or [flatGroupKey].
  final String key;
  final OrganizedGroupKind kind;
  final OrganizedGroupForm form;
  final String displayName;

  /// Real members in the current pane, controller order. Persistent
  /// groups are retained with an empty list (incl. dual-pane).
  final List<TabItem> tabs;
  final UnifiedTabGroup? group;
  final String? sourceKey;
  final PinnedSourceState? pinnedState;

  bool get isPersistent => group != null;
  bool get isCustom => kind == OrganizedGroupKind.custom;
  bool get isPinned => kind == OrganizedGroupKind.pinnedAuto;
}

/// Organize [tabs] (one pane) against persistent [groups].
/// Order: persistent by sortOrder, then nonpinned auto in
/// first-appearance order, Other last; normal view appends one flat
/// entry (original order) instead of nonpinned/Other containers.
/// A pinned tab never falls into Other, even if its source is gone.
/// Orphan groupId (no such custom group) is ignored, never guessed.
List<OrganizedTabGroup> organizeTabGroups({
  required List<TabItem> tabs,
  required List<UnifiedTabGroup> groups,
  required TabOrganizationView view,
  required bool Function(String key) isKnownSource,
  required bool managerInitialized,
  String? Function(String key)? sourceNameOf,
  Map<String, SourceDisplayPrefs> displayPrefs = const {},
  Set<String> tempUngroupedTabIds = const {},
  List<String> autoSortOrder = const [],
}) {
  final persistent = [
    for (final g in groups)
      if (g.isPersistent) g,
  ]..sort(UnifiedTabGroup.compare);
  final customById = <String, UnifiedTabGroup>{};
  final pinnedByKey = <String, UnifiedTabGroup>{};
  for (final g in persistent) {
    if (g.originType == TabGroupOriginType.custom) {
      customById.putIfAbsent(g.groupId, () => g);
    } else if (g.sourceKey != null) {
      pinnedByKey.putIfAbsent(g.sourceKey!, () => g);
    }
  }
  final members = <String, List<TabItem>>{
    for (final g in persistent) g.groupId: [],
  };
  final nonpinnedOrder = <String>[];
  final nonpinned = <String, List<TabItem>>{};
  final other = <TabItem>[];
  final flat = <TabItem>[];
  for (final tab in tabs) {
    final custom = tab.groupId == null ? null : customById[tab.groupId];
    if (custom != null) {
      members[custom.groupId]!.add(tab);
      continue;
    }
    // B rule (2H.4): a temp-ungrouped tab is shown ungrouped (flat in
    // normal view, Other in source views) even when its source has a
    // pinned/nonpinned auto group, until the record is cleared.
    if (tempUngroupedTabIds.contains(tab.id)) {
      if (view == TabOrganizationView.normal) {
        flat.add(tab);
      } else {
        other.add(tab);
      }
      continue;
    }
    final key = tabStableSourceKey(tab);
    final pinned = key == null ? null : pinnedByKey[key];
    if (pinned != null) {
      members[pinned.groupId]!.add(tab);
      continue;
    }
    if (view == TabOrganizationView.normal) {
      flat.add(tab);
      continue;
    }
    if (key == null || key == 'local' || !isKnownSource(key)) {
      other.add(tab);
    } else {
      if (!nonpinned.containsKey(key)) nonpinnedOrder.add(key);
      nonpinned.putIfAbsent(key, () => []).add(tab);
    }
  }
  String autoName(String key) {
    final b = displayPrefs[key]?.displayName;
    if (b != null && b.trim().isNotEmpty) return b.trim();
    final s = sourceNameOf?.call(key);
    if (s != null && s.trim().isNotEmpty) return s.trim();
    return key;
  }

  final out = <OrganizedTabGroup>[];
  for (final g in persistent) {
    final isCustom = g.originType == TabGroupOriginType.custom;
    out.add(
      OrganizedTabGroup(
        key: isCustom ? g.groupId : g.sourceKey!,
        kind: isCustom
            ? OrganizedGroupKind.custom
            : OrganizedGroupKind.pinnedAuto,
        form: organizedFormFor(view: view, locked: g.presentationType),
        displayName: g.displayName(
          bDisplayName: isCustom
              ? null
              : displayPrefs[g.sourceKey]?.displayName,
          sourceName: isCustom ? null : sourceNameOf?.call(g.sourceKey!),
        ),
        tabs: members[g.groupId]!,
        group: g,
        sourceKey: g.sourceKey,
        pinnedState: isCustom
            ? null
            : isKnownSource(g.sourceKey!)
            ? PinnedSourceState.loaded
            : managerInitialized
            ? PinnedSourceState.unavailable
            : PinnedSourceState.undetermined,
      ),
    );
  }
  if (view == TabOrganizationView.normal) {
    if (flat.isNotEmpty) {
      out.add(
        OrganizedTabGroup(
          key: flatGroupKey,
          kind: OrganizedGroupKind.flat,
          form: OrganizedGroupForm.flat,
          displayName: '',
          tabs: flat,
        ),
      );
    }
    return out;
  }
  // Phase 1C-2I: unpinned auto order comes from the independent
  // local sort pref (tabAutoGroupSortPrefs), never from V2 records:
  // recorded keys sort by pref index, unrecorded keys keep
  // first-appearance order after them. Other always stays last.
  final orderedNonpinned = [...nonpinnedOrder]
    ..sort((a, b) {
      final ia = autoSortOrder.indexOf(a);
      final ib = autoSortOrder.indexOf(b);
      if (ia >= 0 && ib >= 0) return ia.compareTo(ib);
      if (ia >= 0) return -1;
      if (ib >= 0) return 1;
      return nonpinnedOrder.indexOf(a).compareTo(nonpinnedOrder.indexOf(b));
    });
  for (final key in orderedNonpinned) {
    out.add(
      OrganizedTabGroup(
        key: key,
        kind: OrganizedGroupKind.nonpinnedAuto,
        form: organizedFormFor(view: view, locked: null),
        displayName: autoName(key),
        tabs: nonpinned[key]!,
        sourceKey: key,
      ),
    );
  }
  if (other.isNotEmpty) {
    out.add(
      OrganizedTabGroup(
        key: otherSourceGroupKey,
        kind: OrganizedGroupKind.other,
        form: organizedFormFor(view: view, locked: null),
        displayName: 'Other',
        tabs: other,
      ),
    );
  }
  return out;
}

/// Persistent groups for display. Valid V2 is the sole authority.
/// Missing/invalid V2 (startup migration not yet done or failed)
/// falls back safely to the old behavior: pinned containers derived
/// from old tabPinnedSources as section-form, no custom containers.
/// Old keys are never written.
List<UnifiedTabGroup> overviewPersistentGroups({
  required dynamic v2Raw,
  required dynamic oldPinnedSources,
}) {
  final valid = parseValidTabGroupsV2(v2Raw);
  if (valid != null) return valid.groups;
  final keys = parsePinnedSources(oldPinnedSources);
  return [
    for (final (i, key) in keys.indexed)
      UnifiedTabGroup(
        groupId: UnifiedTabGroup.pinnedGroupId(key),
        originType: TabGroupOriginType.autoSource,
        presentationType: TabGroupPresentationType.section,
        isPinned: true,
        sourceKey: key,
        sortOrder: (i + 1) * 10,
      ),
  ];
}

// ---- Phase 1C-2H.3 group overlay memory ----
// Per-(desktopId, pane) memory of the last opened group overlay,
// stored as groupId only in the local-only tabGroupOverlayPrefs key
// (versioned scopes, same shape as collapse/view prefs). No member
// tab ids, search text, or scroll state is ever persisted. Outside
// tap / close button keep the memory (next overview open returns to
// the overlay, incl. after restart); explicit back and dissolve /
// unpin clear it.

const String tabGroupOverlayPrefsKey = 'tabGroupOverlayPrefs';

/// Overlay identity of an organized entry: the persistent groupId for
/// custom / pinned, the would-be pinned id `src:KEY` for nonpinned
/// auto (so pinning inside the overlay keeps the same identity), and
/// [otherSourceGroupKey] for Other. Never called for the flat entry.
String overlayGroupIdOf(OrganizedTabGroup entry) =>
    entry.group?.groupId ??
    (entry.kind == OrganizedGroupKind.other
        ? otherSourceGroupKey
        : UnifiedTabGroup.pinnedGroupId(entry.key));

/// Remembered overlay groupId for one (desktopId, pane), or null for
/// missing/corrupt input.
String? groupOverlayMemoryIn(
  dynamic raw, {
  required String desktopId,
  required String paneName,
}) {
  final value = parseVersionedSourcePrefs(raw)[desktopId]?[paneName];
  return (value is String && value.trim().isNotEmpty) ? value.trim() : null;
}

/// New encoded prefs with [groupId] set (or cleared when null) for one
/// (desktopId, pane); other scopes are preserved verbatim.
Map<String, dynamic> encodeGroupOverlayMemory(
  dynamic raw, {
  required String desktopId,
  required String paneName,
  required String? groupId,
}) {
  final scopes = parseVersionedSourcePrefs(raw);
  if (groupId == null) {
    scopes[desktopId]?.remove(paneName);
    if (scopes[desktopId]?.isEmpty ?? false) scopes.remove(desktopId);
  } else {
    scopes.putIfAbsent(desktopId, () => {})[paneName] = groupId;
  }
  return encodeVersionedSourcePrefs(scopes);
}

/// Resolve a remembered overlay [groupId] against the current pane.
/// Organization runs in sourceGroups view so membership (unique
/// priority custom > pinned/nonpinned auto > Other) and retention do
/// not depend on the main view's form: empty custom / pinned groups
/// resolve (restore allowed), dissolved custom / nonexistent groups
/// return null (caller falls back to the main overview).
OrganizedTabGroup? resolveGroupOverlayEntry({
  required List<TabItem> tabs,
  required List<UnifiedTabGroup> groups,
  required String groupId,
  required bool Function(String key) isKnownSource,
  required bool managerInitialized,
  String? Function(String key)? sourceNameOf,
  Map<String, SourceDisplayPrefs> displayPrefs = const {},
  Set<String> tempUngroupedTabIds = const {},
}) {
  final organized = organizeTabGroups(
    tabs: tabs,
    groups: groups,
    view: TabOrganizationView.sourceGroups,
    isKnownSource: isKnownSource,
    managerInitialized: managerInitialized,
    sourceNameOf: sourceNameOf,
    displayPrefs: displayPrefs,
    tempUngroupedTabIds: tempUngroupedTabIds,
  );
  for (final entry in organized) {
    if (overlayGroupIdOf(entry) == groupId) return entry;
  }
  return null;
}

// ---- Phase 1C-2H.4 drag attribution + temp-ungrouped (B rule) ----
// Dragging a tab out of a group (to the ungrouped area / outside the
// group overlay) clears its custom groupId and records it as
// temp-ungrouped for this (desktopId, pane): it renders ungrouped
// (priority custom > tempUngrouped > autoSource > Other) and only
// re-enters source auto-classification when the record is cleared
// (view-mode switch, tab close, drag into a group, explicit clear).
// Records persist in the local-only tabTempUngroupedPrefs key
// (versioned scopes, same shape as overlay memory) so they survive
// restart / session restore. There is NO reliable hydration-
// completion signal in the tab lifecycle (_suppressHydration only
// suppresses topology notifications during batch/restore work), so
// records are never cleaned up merely because a tab is currently
// missing; a possibly-stale record is retained until close / switch
// / explicit clear. Records never follow a tab across panes.

const String tabTempUngroupedPrefsKey = 'tabTempUngroupedPrefs';

/// Temp-ungrouped tab ids for one (desktopId, pane); corrupt input
/// safely falls back to empty.
Set<String> tempUngroupedTabIdsIn(
  dynamic raw, {
  required String desktopId,
  required String paneName,
}) {
  final value = parseVersionedSourcePrefs(raw)[desktopId]?[paneName];
  if (value is! List) return {};
  return {
    for (final e in value)
      if (e is String && e.trim().isNotEmpty) e.trim(),
  };
}

/// New encoded prefs with one (desktopId, pane) scope transformed by
/// [update]; other scopes are preserved verbatim. Empty scopes are
/// removed.
Map<String, dynamic> encodeTempUngroupedUpdate(
  dynamic raw, {
  required String desktopId,
  required String paneName,
  required Set<String> Function(Set<String> current) update,
}) {
  final scopes = parseVersionedSourcePrefs(raw);
  final next = update(
    tempUngroupedTabIdsIn(raw, desktopId: desktopId, paneName: paneName),
  );
  if (next.isEmpty) {
    scopes[desktopId]?.remove(paneName);
    if (scopes[desktopId]?.isEmpty ?? false) scopes.remove(desktopId);
  } else {
    scopes.putIfAbsent(desktopId, () => {})[paneName] = next.toList()..sort();
  }
  return encodeVersionedSourcePrefs(scopes);
}

enum TabDropOutcome {
  /// Drop into a custom group: set TabItem.groupId, clear temp record.
  assignCustom,

  /// Drop into a same-source auto group: clear groupId + temp record,
  /// membership re-derives from the tab's unchanged sourceKey.
  derivedAuto,

  /// Drop into the ungrouped area: clear groupId, add temp record.
  tempUngroup,

  /// Drop into a different-source auto group: rejected, nothing
  /// changes (sourceKey is never rewritten).
  rejectedCrossSource,

  /// Nothing to change (e.g. already-ungrouped local tab to Other).
  noOp,
}

/// Pure drop attribution for [tab] onto [target] (an organized entry,
/// or null for the ungrouped area / outside-overlay landing).
TabDropOutcome evaluateTabDrop({
  required TabItem tab,
  required OrganizedTabGroup? target,
  required bool Function(String key) isKnownSource,
  Set<String> pinnedSourceKeys = const {},
}) {
  if (target != null && target.isCustom) {
    return TabDropOutcome.assignCustom;
  }
  if (target != null &&
      (target.kind == OrganizedGroupKind.pinnedAuto ||
          target.kind == OrganizedGroupKind.nonpinnedAuto)) {
    return tabStableSourceKey(tab) == target.sourceKey
        ? TabDropOutcome.derivedAuto
        : TabDropOutcome.rejectedCrossSource;
  }
  // Ungrouped landing (Other / flat / outside overlay / drop strip).
  final key = tabStableSourceKey(tab);
  final wouldBeGrouped =
      tab.groupId != null ||
      (key != null &&
          key != 'local' &&
          (isKnownSource(key) || pinnedSourceKeys.contains(key)));
  return wouldBeGrouped ? TabDropOutcome.tempUngroup : TabDropOutcome.noOp;
}

extension TabGroupsV2Mutations on TabGroupsV2Data {
  /// Replace groups, keeping migration provenance but recomputing the
  /// pinned source count/digest so post-edit V2 stays fully valid
  /// (otherwise next startup would remigrate from old keys and lose
  /// the edit). oldKeysSha256/completedAt are preserved verbatim.
  TabGroupsV2Data withGroups(List<UnifiedTabGroup> next) {
    final sorted = [...next]..sort(UnifiedTabGroup.compare);
    final pinnedKeys = [
      for (final g in sorted)
        if (g.originType == TabGroupOriginType.autoSource && g.isPinned)
          g.sourceKey!,
    ];
    return TabGroupsV2Data(
      groups: sorted,
      migration: {
        ...migration,
        'sourceKeysSha256': sha256OfCanonical([...pinnedKeys]..sort()),
        'sourceCount': pinnedKeys.length,
      },
    );
  }

  int get _nextSortOrder => groups.isEmpty
      ? 10
      : groups.map((g) => g.sortOrder).reduce((a, b) => a > b ? a : b) + 10;

  UnifiedTabGroup? groupById(String groupId) {
    for (final g in groups) {
      if (g.groupId == groupId) return g;
    }
    return null;
  }

  bool isSourcePinned(String sourceKey) => groups.any(
    (g) =>
        g.originType == TabGroupOriginType.autoSource &&
        g.isPinned &&
        g.sourceKey == sourceKey.trim(),
  );

  /// Create an empty custom group appended after existing persistent
  /// groups. Duplicate id is a no-op (never overwrites).
  TabGroupsV2Data createCustomGroup({
    required String groupId,
    required String name,
    TabGroupPresentationType presentationType =
        TabGroupPresentationType.section,
    required int createdAt,
  }) {
    final id = groupId.trim();
    if (id.isEmpty || groupById(id) != null) return this;
    return withGroups([
      ...groups,
      UnifiedTabGroup(
        groupId: id,
        originType: TabGroupOriginType.custom,
        presentationType: presentationType,
        sortOrder: _nextSortOrder,
        createdAt: createdAt,
        nameOverride: name.trim().isEmpty ? null : name.trim(),
      ),
    ]);
  }

  /// Rename a persistent group. Pinned: writes group-level
  /// nameOverride only (B prefs untouched); empty clears the override
  /// back to B/source name. Custom: writes its name; empty is a
  /// no-op so a custom group never loses its name accidentally.
  TabGroupsV2Data renameGroup(String groupId, String name) {
    final g = groupById(groupId);
    if (g == null || !g.isPersistent) return this;
    final trimmed = name.trim();
    if (g.originType == TabGroupOriginType.custom && trimmed.isEmpty) {
      return this;
    }
    return withGroups([
      for (final e in groups)
        if (e.groupId == groupId)
          trimmed.isEmpty
              ? e.copyWith(clearNameOverride: true)
              : e.copyWith(nameOverride: trimmed)
        else
          e,
    ]);
  }

  /// Convert section <-> cardGroup for pinned/custom, keeping
  /// isPinned and membership untouched.
  TabGroupsV2Data convertGroupPresentation(
    String groupId,
    TabGroupPresentationType presentationType,
  ) {
    final g = groupById(groupId);
    if (g == null || !g.isPersistent) return this;
    return withGroups([
      for (final e in groups)
        if (e.groupId == groupId)
          e.copyWith(presentationType: presentationType)
        else
          e,
    ]);
  }

  /// Pin a source: materialize its autoSource record with the
  /// caller's current form. Already pinned is a no-op (form/name of
  /// the existing record are kept).
  TabGroupsV2Data pinSource(
    String sourceKey, {
    required TabGroupPresentationType presentationType,
    required int createdAt,
  }) {
    final key = sourceKey.trim();
    if (!isPinnableSourceKey(key) || isSourcePinned(key)) return this;
    // Phase 1C-2I mirror-risk guard: a converted custom group may
    // legitimately occupy the src:KEY identity (merge into auto).
    // Pinning then would create a duplicate groupId, making the
    // whole V2 invalid in both parseValidTabGroupsV2 and the
    // tab_group.dart mirror; refuse instead of corrupting the store.
    if (groupById(UnifiedTabGroup.pinnedGroupId(key)) != null) return this;
    return withGroups([
      ...groups,
      UnifiedTabGroup(
        groupId: UnifiedTabGroup.pinnedGroupId(key),
        originType: TabGroupOriginType.autoSource,
        presentationType: presentationType,
        isPinned: true,
        sourceKey: key,
        sortOrder: _nextSortOrder,
        createdAt: createdAt,
      ),
    ]);
  }

  /// Unpin = dissolve autoSource: remove its record only. Tabs, B
  /// prefs and collapse prefs are untouched; the source re-derives
  /// as nonpinned auto (or Other if unknown) afterwards.
  TabGroupsV2Data unpinSource(String sourceKey) {
    final key = sourceKey.trim();
    if (!isSourcePinned(key)) return this;
    return withGroups([
      for (final g in groups)
        if (!(g.originType == TabGroupOriginType.autoSource &&
            g.isPinned &&
            g.sourceKey == key))
          g,
    ]);
  }

  /// Dissolve a custom group record. Member-tab handling (keep =
  /// ungroup current-pane members, or close current-pane members) is
  /// the caller's explicit choice; this only removes the record.
  TabGroupsV2Data dissolveCustomGroup(String groupId) {
    final g = groupById(groupId);
    if (g == null || g.originType != TabGroupOriginType.custom) return this;
    return withGroups([
      for (final e in groups)
        if (e.groupId != groupId) e,
    ]);
  }

  /// Move a persistent group one step among persistent groups by
  /// swapping sortOrder with its neighbour (renumbering step 10
  /// first if sortOrders tie, preserving current order).
  TabGroupsV2Data movePersistentGroup(String groupId, int delta) {
    final persistent = [
      for (final g in groups)
        if (g.isPersistent) g,
    ]..sort(UnifiedTabGroup.compare);
    final i = persistent.indexWhere((g) => g.groupId == groupId);
    final j = i + delta;
    if (i < 0 || j < 0 || j >= persistent.length) return this;
    var orders = [for (final g in persistent) g.sortOrder];
    if (orders.toSet().length != orders.length) {
      orders = [for (var k = 0; k < persistent.length; k++) (k + 1) * 10];
    }
    final tmp = orders[i];
    orders[i] = orders[j];
    orders[j] = tmp;
    final orderById = {
      for (final (k, g) in persistent.indexed) g.groupId: orders[k],
    };
    return withGroups([
      for (final g in groups)
        orderById.containsKey(g.groupId)
            ? g.copyWith(sortOrder: orderById[g.groupId])
            : g,
    ]);
  }
}

/// Writable V2 for a user mutation: valid V2 as-is, otherwise a
/// deterministic rebuild from old keys (customs + pinned, scheme A)
/// so the first write materializes V2 instead of touching old keys.
TabGroupsV2Data writableTabGroupsV2({
  required dynamic v2Raw,
  required dynamic oldTabGroups,
  required dynamic oldPinnedSources,
  required int nowMs,
}) {
  return parseValidTabGroupsV2(v2Raw) ??
      buildTabGroupsV2FromLegacy(
        oldTabGroups: oldTabGroups,
        oldPinnedSources: oldPinnedSources,
        completedAtMs: nowMs,
      );
}

// ---- Phase 1C-2I whole-group drag: zones, insertion, merge, sort ----
// Two sort zones: persistent (pinned auto + custom, sortOrder inside
// tabGroupsV2) and unpinned auto (independent local sort pref below).
// A group never reorders across zones: an edge drop on the other zone
// snaps to the source zone boundary. Center drop merges (matrix
// below). Membership is never faked: auto membership derives from
// the tab's unchanged sourceKey, custom membership is TabItem.groupId;
// merging into an auto group therefore converts that auto group to a
// custom group (preserving its name/form/identity) and assigns real
// groupIds to the current pane's members only.

const String tabAutoGroupSortPrefsKey = 'tabAutoGroupSortPrefs';

/// Ordered sourceKeys for unpinned auto groups from the local-only
/// sort pref {version:1, order:list}. Corrupt input -> empty
/// (first-appearance order). Duplicates / non-pinnable keys dropped.
List<String> parseAutoGroupSortOrder(dynamic raw) {
  if (raw is! Map || raw['version'] != 1 || raw['order'] is! List) {
    return [];
  }
  final out = <String>[];
  for (final e in raw['order'] as List) {
    if (e is String && isPinnableSourceKey(e) && !out.contains(e.trim())) {
      out.add(e.trim());
    }
  }
  return out;
}

Map<String, dynamic> encodeAutoGroupSortOrder(List<String> order) => {
  'version': 1,
  'order': parseAutoGroupSortOrder({'version': 1, 'order': order}),
};

/// New sort-pref order after an unpinned-zone reorder commit: the
/// previewed visible order first, then previously recorded keys that
/// are not currently visible (source temporarily absent) in their
/// recorded relative order, so a reorder never forgets them.
List<String> mergeAutoGroupSortOrder({
  required List<String> previewVisibleOrder,
  required List<String> previousOrder,
}) => [
  ...parseAutoGroupSortOrder({'version': 1, 'order': previewVisibleOrder}),
  for (final k in previousOrder)
    if (!previewVisibleOrder.contains(k)) k,
];

enum GroupSortZone { persistent, unpinnedAuto, other }

GroupSortZone groupSortZoneOf(OrganizedTabGroup entry) => switch (entry.kind) {
  OrganizedGroupKind.custom ||
  OrganizedGroupKind.pinnedAuto => GroupSortZone.persistent,
  OrganizedGroupKind.nonpinnedAuto => GroupSortZone.unpinnedAuto,
  OrganizedGroupKind.other || OrganizedGroupKind.flat => GroupSortZone.other,
};

/// Stable drag identity of an entry: custom groupId, or src:KEY
/// for auto (pinned record id == would-be id for nonpinned, so the
/// identity survives pin/unpin/convert). Other/flat are not draggable.
String groupDragIdOf(OrganizedTabGroup entry) =>
    entry.group?.groupId ?? UnifiedTabGroup.pinnedGroupId(entry.key);

bool isGroupDraggable(OrganizedTabGroup entry) =>
    groupSortZoneOf(entry) != GroupSortZone.other;

enum GroupDropMode {
  /// Edge zone, same zone: insert before/after target.
  insertBefore,
  insertAfter,

  /// Center zone: merge source into target.
  merge,

  /// Edge zone, other zone: snap to the source zone boundary
  /// (end of persistent / start of unpinned), never cross zones.
  snapToZoneBoundary,

  /// Other/flat target or self: no placement.
  rejected,
}

/// Pure edge/center attribution. [fraction] is the pointer position
/// along the target's main drag axis (x for card form, y for section
/// form), 0..1. Edge zones are [0, edge) and (1-edge, 1].
GroupDropMode evaluateGroupDrop({
  required OrganizedTabGroup source,
  required OrganizedTabGroup target,
  required double fraction,
  double edgeFraction = 0.3,
}) {
  if (!isGroupDraggable(source) || !isGroupDraggable(target)) {
    return GroupDropMode.rejected;
  }
  if (groupDragIdOf(source) == groupDragIdOf(target)) {
    return GroupDropMode.rejected;
  }
  final f = fraction.clamp(0.0, 1.0);
  if (f >= edgeFraction && f <= 1 - edgeFraction) return GroupDropMode.merge;
  if (groupSortZoneOf(source) != groupSortZoneOf(target)) {
    return GroupDropMode.snapToZoneBoundary;
  }
  return f < edgeFraction
      ? GroupDropMode.insertBefore
      : GroupDropMode.insertAfter;
}

/// In-memory preview order (drag identities) for one drop mode over
/// the current display order [orderedIds] with per-id [zoneOf].
/// The source occupies its preview slot (the REAL placeholder);
/// nothing is persisted until drop commits this order once.
/// Cancel simply discards the preview, restoring [orderedIds].
List<String> groupReorderPreview({
  required List<String> orderedIds,
  required Map<String, GroupSortZone> zoneOf,
  required String sourceId,
  required String targetId,
  required GroupDropMode mode,
}) {
  if (!orderedIds.contains(sourceId) || !orderedIds.contains(targetId)) {
    return List.of(orderedIds);
  }
  final ids = [...orderedIds]..remove(sourceId);
  switch (mode) {
    case GroupDropMode.insertBefore:
      ids.insert(ids.indexOf(targetId), sourceId);
    case GroupDropMode.insertAfter:
      ids.insert(ids.indexOf(targetId) + 1, sourceId);
    case GroupDropMode.snapToZoneBoundary:
      final zone = zoneOf[sourceId];
      if (zone == GroupSortZone.persistent) {
        // End of the persistent zone: after its last member.
        var at = 0;
        for (var i = 0; i < ids.length; i++) {
          if (zoneOf[ids[i]] == GroupSortZone.persistent) at = i + 1;
        }
        ids.insert(at, sourceId);
      } else {
        // Start of the unpinned zone: before its first member.
        var at = ids.length;
        for (var i = 0; i < ids.length; i++) {
          if (zoneOf[ids[i]] == GroupSortZone.unpinnedAuto) {
            at = i;
            break;
          }
        }
        ids.insert(at, sourceId);
      }
    case GroupDropMode.merge:
    case GroupDropMode.rejected:
      return List.of(orderedIds);
  }
  return ids;
}

/// Merge matrix (2I): every draggable pair merges; the result is
/// always custom. custom+custom keeps the target identity;
/// auto+custom converts the source's current-pane members to the
/// target custom; custom+auto and auto+auto convert the target auto
/// to custom preserving its name/form (and src:KEY identity).
enum GroupMergeOutcome {
  customIntoCustom,
  autoIntoCustom,
  customIntoAutoConverted,
  autoIntoAutoConverted,
  rejected,
}

GroupMergeOutcome evaluateGroupMerge({
  required OrganizedTabGroup source,
  required OrganizedTabGroup target,
}) {
  if (!isGroupDraggable(source) || !isGroupDraggable(target)) {
    return GroupMergeOutcome.rejected;
  }
  if (groupDragIdOf(source) == groupDragIdOf(target)) {
    return GroupMergeOutcome.rejected;
  }
  if (target.isCustom) {
    return source.isCustom
        ? GroupMergeOutcome.customIntoCustom
        : GroupMergeOutcome.autoIntoCustom;
  }
  return source.isCustom
      ? GroupMergeOutcome.customIntoAutoConverted
      : GroupMergeOutcome.autoIntoAutoConverted;
}

extension TabGroupsV2DragMutations on TabGroupsV2Data {
  /// Commit a persistent-zone reorder once: renumber sortOrder
  /// step 10 in [orderedGroupIds] order. Persistent groups missing
  /// from the list (e.g. hidden by a caller filter) keep their
  /// relative order after the listed ones; nothing is dropped.
  TabGroupsV2Data reorderPersistentGroups(List<String> orderedGroupIds) {
    final persistent = [
      for (final g in groups)
        if (g.isPersistent) g,
    ]..sort(UnifiedTabGroup.compare);
    final byId = {for (final g in persistent) g.groupId: g};
    final ordered = <UnifiedTabGroup>[
      for (final id in orderedGroupIds)
        if (byId.containsKey(id)) byId.remove(id)!,
      ...byId.values,
    ];
    final orderById = {
      for (final (i, g) in ordered.indexed) g.groupId: (i + 1) * 10,
    };
    return withGroups([
      for (final g in groups)
        orderById.containsKey(g.groupId)
            ? g.copyWith(sortOrder: orderById[g.groupId])
            : g,
    ]);
  }

  /// Record-level merge. Returns the new data plus the result custom
  /// groupId the caller assigns to real member tabs (current pane
  /// for auto members; all live panes for a dissolved custom source,
  /// so other-pane members are not orphaned). The source record
  /// (custom or pinned auto) is removed; a target auto is converted
  /// to custom preserving name/form and, when free, its src:KEY
  /// identity (overlay memory therefore stays valid). Digest/count
  /// are recomputed by withGroups, keeping parseValidTabGroupsV2 and
  /// the tab_group.dart mirror consistent after unpin/merge.
  ({TabGroupsV2Data data, String resultGroupId}) mergeGroupRecords({
    required OrganizedTabGroup source,
    required OrganizedTabGroup target,
    required int createdAt,
    bool retainSourceRecord = false,
  }) {
    final outcome = evaluateGroupMerge(source: source, target: target);
    if (outcome == GroupMergeOutcome.rejected) {
      return (data: this, resultGroupId: groupDragIdOf(target));
    }
    final sourceRecordId = source.group?.groupId;
    if (target.isCustom) {
      final resultId = target.group!.groupId;
      return (
        data: withGroups([
          for (final g in groups)
            if (retainSourceRecord || g.groupId != sourceRecordId) g,
        ]),
        resultGroupId: resultId,
      );
    }
    // Target auto -> custom conversion (Stage A.1): always mint an
    // independent converted identity, releasing src:KEY so the
    // source can be pinned again and coexist. Deterministic dedup
    // against ALL existing groupIds; no timestamp assumption.
    final targetRecord = target.group; // pinned record or null
    final key = target.sourceKey!.trim();
    final existingIds = groups.map((g) => g.groupId).toSet();
    var resultId = 'custom:converted:$key';
    var suffix = 2;
    while (existingIds.contains(resultId)) {
      resultId = 'custom:converted:$key:${suffix++}';
    }
    final converted = UnifiedTabGroup(
      groupId: resultId,
      originType: TabGroupOriginType.custom,
      presentationType: target.form == OrganizedGroupForm.cardGroup
          ? TabGroupPresentationType.cardGroup
          : TabGroupPresentationType.section,
      // End of the persistent zone when the target was unpinned
      // (it visually sat after every persistent group); a pinned
      // target keeps its exact sortOrder slot.
      sortOrder: targetRecord?.sortOrder ?? _nextSortOrder,
      createdAt: targetRecord?.createdAt ?? createdAt,
      nameOverride: target.displayName.trim().isEmpty
          ? target.sourceKey
          : target.displayName.trim(),
      colorValue: targetRecord?.colorValue,
      idlePolicy: targetRecord?.idlePolicy,
      idleDaysOverride: targetRecord?.idleDaysOverride,
    );
    return (
      data: withGroups([
        for (final g in groups)
          if ((retainSourceRecord || g.groupId != sourceRecordId) &&
              g.groupId != targetRecord?.groupId)
            g,
        converted,
      ]),
      resultGroupId: resultId,
    );
  }
}

/// Persist V2 through saveData(false) Persist Gate coalescing.
/// Sole write target; old keys and B/C prefs are never written here.
void writeTabGroupsV2(TabGroupsV2Data data) {
  appdata.settings[tabGroupsV2Key] = data.toJson();
  appdata.saveData(false);
}
