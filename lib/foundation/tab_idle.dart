import 'package:venera/foundation/tab_source_group.dart';
import 'package:venera/foundation/tab_system.dart';

/// Phase 1C-2B: idle-tab derivation. Pure functions over the live tab
/// list; never mutates tabs, order, or groupId.
const int defaultIdleTabThresholdDays = 3;
const int idleTabThresholdMs =
    defaultIdleTabThresholdDays * 24 * 60 * 60 * 1000;

int idleThresholdMsForDays(int days) =>
    days.clamp(1, 365) * 24 * 60 * 60 * 1000;

bool isIdleTab(
  TabItem tab, {
  required int nowMs,
  int thresholdMs = idleTabThresholdMs,
}) {
  if (tab.isHome) return false;
  final last = tab.lastActivatedAt;
  if (last == null) return false;
  return nowMs - last >= thresholdMs;
}

List<TabItem> idleTabsOf(
  List<TabItem> tabs, {
  required int nowMs,
  int thresholdMs = idleTabThresholdMs,
}) => tabs
    .where((t) => isIdleTab(t, nowMs: nowMs, thresholdMs: thresholdMs))
    .toList();

// ---- Stage I-1 policy engine ----

/// Immutable inputs for policy evaluation in one pane.
class TabIdlePolicyContext {
  const TabIdlePolicyContext({
    this.enabled = true,
    this.defaultDays = defaultIdleTabThresholdDays,
    this.activeTabId,
    this.exemptTabIds = const {},
    this.groups = const [],
    this.displayPrefs = const {},
    this.applyToAutoGroups = true,
    this.applyToCustomGroups = true,
    this.nullBaselineByTabId = const {},
  });

  final bool enabled;
  final int defaultDays;

  /// Current pane's active tab: always exempt in this pane only.
  final String? activeTabId;
  final Set<String> exemptTabIds;
  final List<UnifiedTabGroup> groups;
  final Map<String, SourceDisplayPrefs> displayPrefs;
  final bool applyToAutoGroups;
  final bool applyToCustomGroups;

  /// Decision A baselines for untimestamped tabs in this pane scope.
  final Map<String, int> nullBaselineByTabId;
}

int _clampDays(int days) => days.clamp(1, 365);

int? _daysForPolicy(
  TabIdleGroupPolicy? policy,
  int? override,
  int defaultDays,
) => switch (policy) {
  TabIdleGroupPolicy.exempt => null,
  TabIdleGroupPolicy.customDays =>
    parseTabIdleDaysOverride(override) ?? _clampDays(defaultDays),
  TabIdleGroupPolicy.inherit || null => _clampDays(defaultDays),
};

/// Effective idle threshold in days, or null when idle does not
/// apply to [tab] under [ctx]. Short-circuit order: master switch,
/// home, active-tab, per-tab exemption, group policy, global default.
/// When applyToCustom/AutoGroups is off, tabs belonging to that group
/// kind are exempt (the rules do not apply to them at all).
int? resolveTabIdleThresholdDays(
  TabItem tab, {
  required TabIdlePolicyContext ctx,
}) {
  if (!ctx.enabled) return null;
  if (tab.isHome) return null;
  if (ctx.activeTabId != null && tab.id == ctx.activeTabId) return null;
  if (ctx.exemptTabIds.contains(tab.id)) return null;

  // Custom group membership via groupId.
  final gid = tab.groupId?.trim();
  if (gid != null && gid.isNotEmpty) {
    for (final g in ctx.groups) {
      if (g.groupId == gid && g.originType == TabGroupOriginType.custom) {
        if (!ctx.applyToCustomGroups) return null;
        return _daysForPolicy(
          g.idlePolicy,
          g.idleDaysOverride,
          ctx.defaultDays,
        );
      }
    }
  }

  // Auto source group: pinned record wins over B display prefs.
  final sourceKey = tabStableSourceKey(tab);
  if (sourceKey != null && isPinnableSourceKey(sourceKey)) {
    if (!ctx.applyToAutoGroups) return null;
    for (final g in ctx.groups) {
      if (g.originType == TabGroupOriginType.autoSource &&
          g.sourceKey == sourceKey) {
        if (g.idlePolicy != null) {
          return _daysForPolicy(
            g.idlePolicy,
            g.idleDaysOverride,
            ctx.defaultDays,
          );
        }
        break;
      }
    }
    final prefs = ctx.displayPrefs[sourceKey];
    if (prefs != null && prefs.idlePolicy != null) {
      return _daysForPolicy(
        prefs.idlePolicy,
        prefs.idleDaysOverride,
        ctx.defaultDays,
      );
    }
  }
  return _clampDays(ctx.defaultDays);
}

bool isTabIdleWithPolicy(
  TabItem tab, {
  required TabIdlePolicyContext ctx,
  required int nowMs,
}) {
  final days = resolveTabIdleThresholdDays(tab, ctx: ctx);
  if (days == null) return false;
  final effectiveLast = tab.lastActivatedAt ?? ctx.nullBaselineByTabId[tab.id];
  if (effectiveLast == null) return false;
  return nowMs - effectiveLast >= idleThresholdMsForDays(days);
}

List<TabItem> idleTabsWithPolicy(
  List<TabItem> tabs, {
  required TabIdlePolicyContext ctx,
  required int nowMs,
}) => [
  for (final t in tabs)
    if (isTabIdleWithPolicy(t, ctx: ctx, nowMs: nowMs)) t,
];

/// Untimestamped tabs that idle policy applies to but that are not
/// idle yet (decision B unlock targets for this pane).
List<TabItem> untimestampedEligibleTabsOf(
  List<TabItem> tabs, {
  required TabIdlePolicyContext ctx,
  required int nowMs,
}) => [
  for (final t in tabs)
    if (t.lastActivatedAt == null &&
        resolveTabIdleThresholdDays(t, ctx: ctx) != null &&
        !isTabIdleWithPolicy(t, ctx: ctx, nowMs: nowMs))
      t,
];

// ---- Stage I-3 idle time buckets x source ----

/// Idle-age buckets, ordered oldest first. Boundaries: age >= 30
/// days, 7 <= age < 30 days, age < 7 days. Every tab falls into
/// exactly one bucket.
enum IdleTimeBucket { over30Days, days7To30, under7Days }

IdleTimeBucket idleTimeBucketForAgeDays(int ageDays) => ageDays >= 30
    ? IdleTimeBucket.over30Days
    : ageDays >= 7
    ? IdleTimeBucket.days7To30
    : IdleTimeBucket.under7Days;

/// Whole days since the tab was last activated (decision-A baseline
/// for untimestamped tabs). Missing/future timestamps read as 0.
int idleAgeDaysOf(
  TabItem tab, {
  required TabIdlePolicyContext ctx,
  required int nowMs,
}) {
  final effectiveLast = tab.lastActivatedAt ?? ctx.nullBaselineByTabId[tab.id];
  if (effectiveLast == null || nowMs <= effectiveLast) return 0;
  return (nowMs - effectiveLast) ~/ (24 * 60 * 60 * 1000);
}

/// Group idle tabs by time bucket, then by source key (tabs without
/// a stable source key land in 'Other'). Buckets iterate oldest
/// first; inside a bucket sources order by their oldest tab, and
/// tabs inside a source sort by idle age descending (stable for
/// equal ages via original index).
Map<IdleTimeBucket, Map<String, List<TabItem>>> groupIdleTabsByTimeAndSource(
  List<TabItem> tabs, {
  required TabIdlePolicyContext ctx,
  required int nowMs,
}) {
  final byBucket = <IdleTimeBucket, Map<String, List<(int, TabItem)>>>{};
  for (final (index, tab) in tabs.indexed) {
    final age = idleAgeDaysOf(tab, ctx: ctx, nowMs: nowMs);
    final bucket = idleTimeBucketForAgeDays(age);
    final source = tabStableSourceKey(tab) ?? 'Other';
    byBucket.putIfAbsent(bucket, () => {}).putIfAbsent(source, () => []).add((
      index,
      tab,
    ));
  }
  int ageOf(TabItem t) => idleAgeDaysOf(t, ctx: ctx, nowMs: nowMs);
  final out = <IdleTimeBucket, Map<String, List<TabItem>>>{};
  for (final bucket in IdleTimeBucket.values) {
    final sources = byBucket[bucket];
    if (sources == null || sources.isEmpty) continue;
    final entries = sources.entries.toList();
    for (final e in entries) {
      e.value.sort((a, b) {
        final byAge = ageOf(b.$2).compareTo(ageOf(a.$2));
        return byAge != 0 ? byAge : a.$1.compareTo(b.$1);
      });
    }
    entries.sort((a, b) {
      final byAge = ageOf(b.value.first.$2).compareTo(ageOf(a.value.first.$2));
      return byAge != 0 ? byAge : a.key.compareTo(b.key);
    });
    out[bucket] = {
      for (final e in entries) e.key: [for (final p in e.value) p.$2],
    };
  }
  return out;
}
