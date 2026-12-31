/// Album-style topic engine + versioned JSON contract (Stage 7B-2).
/// Pure Dart, no UI/DB dependencies; shared by the 7B-3 topic UI /
/// core reading and the 7B-AI LLM organizer.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/topic/comic_alias_store.dart';
import 'package:venera/foundation/topic/tag_extraction.dart';

enum TopicParticipationLayer { favorite, readHistory, detailViewed, listPassBy }

enum TopicKind { tag, author, custom, smart }

enum TopicReadProgress { unread, reading, finished }

enum TopicFrequentSource { events, sessions }

enum CustomTopicMode { rule, curated }

enum TitleCleanSurface { coreHome, topic, favorites, search, globalOther }

bool isPlaceholderComicTitle(
  String? title, {
  String? comicId,
  String? sourceKey,
}) {
  final value = title?.trim() ?? '';
  if (value.isEmpty) return true;
  final id = comicId?.trim() ?? '';
  final source = sourceKey?.trim() ?? '';
  if (id.isNotEmpty && value == id) return true;
  if (id.isNotEmpty && source.isNotEmpty && value == '$source@$id') return true;
  final lower = value.toLowerCase();
  return lower.startsWith('http://') || lower.startsWith('https://');
}

class TitleCleanConfig {
  final bool enabled;
  final bool stripMatchedTags;
  final bool stripMatchedAuthor;
  final List<String> customStripTerms;
  final List<String> customKeepTerms;
  final bool applyToCoreHome;
  final bool applyToTopic;
  final bool applyToFavorites;
  final bool applyToSearch;
  final bool applyToGlobal;
  const TitleCleanConfig({
    this.enabled = true,
    this.stripMatchedTags = true,
    this.stripMatchedAuthor = true,
    this.customStripTerms = const [],
    this.customKeepTerms = const [],
    this.applyToCoreHome = true,
    this.applyToTopic = true,
    this.applyToFavorites = false,
    this.applyToSearch = false,
    this.applyToGlobal = false,
  });
  bool appliesTo(TitleCleanSurface surface) =>
      enabled &&
      switch (surface) {
        TitleCleanSurface.coreHome => applyToCoreHome,
        TitleCleanSurface.topic => applyToTopic,
        TitleCleanSurface.favorites => applyToFavorites,
        TitleCleanSurface.search => applyToSearch,
        TitleCleanSurface.globalOther => applyToGlobal,
      };
  @override
  bool operator ==(Object other) =>
      other is TitleCleanConfig &&
      enabled == other.enabled &&
      stripMatchedTags == other.stripMatchedTags &&
      stripMatchedAuthor == other.stripMatchedAuthor &&
      _listEq(customStripTerms, other.customStripTerms) &&
      _listEq(customKeepTerms, other.customKeepTerms) &&
      applyToCoreHome == other.applyToCoreHome &&
      applyToTopic == other.applyToTopic &&
      applyToFavorites == other.applyToFavorites &&
      applyToSearch == other.applyToSearch &&
      applyToGlobal == other.applyToGlobal;
  @override
  int get hashCode => Object.hash(
    enabled,
    stripMatchedTags,
    stripMatchedAuthor,
    Object.hashAll(customStripTerms),
    Object.hashAll(customKeepTerms),
    applyToCoreHome,
    applyToTopic,
    applyToFavorites,
    applyToSearch,
    applyToGlobal,
  );
  static bool _listEq(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  TitleCleanConfig copyWith({
    bool? enabled,
    bool? stripMatchedTags,
    bool? stripMatchedAuthor,
    List<String>? customStripTerms,
    List<String>? customKeepTerms,
    bool? applyToCoreHome,
    bool? applyToTopic,
    bool? applyToFavorites,
    bool? applyToSearch,
    bool? applyToGlobal,
  }) => TitleCleanConfig(
    enabled: enabled ?? this.enabled,
    stripMatchedTags: stripMatchedTags ?? this.stripMatchedTags,
    stripMatchedAuthor: stripMatchedAuthor ?? this.stripMatchedAuthor,
    customStripTerms: customStripTerms ?? this.customStripTerms,
    customKeepTerms: customKeepTerms ?? this.customKeepTerms,
    applyToCoreHome: applyToCoreHome ?? this.applyToCoreHome,
    applyToTopic: applyToTopic ?? this.applyToTopic,
    applyToFavorites: applyToFavorites ?? this.applyToFavorites,
    applyToSearch: applyToSearch ?? this.applyToSearch,
    applyToGlobal: applyToGlobal ?? this.applyToGlobal,
  );
  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'stripMatchedTags': stripMatchedTags,
    'stripMatchedAuthor': stripMatchedAuthor,
    'customStripTerms': customStripTerms,
    'customKeepTerms': customKeepTerms,
    'applyToCoreHome': applyToCoreHome,
    'applyToTopic': applyToTopic,
    'applyToFavorites': applyToFavorites,
    'applyToSearch': applyToSearch,
    'applyToGlobal': applyToGlobal,
  };
  static TitleCleanConfig fromJson(dynamic raw) {
    if (raw is! Map) return const TitleCleanConfig();
    List<String> strings(dynamic v) => v is List
        ? [
            for (final e in v)
              if ('$e'.trim().isNotEmpty) '$e'.trim(),
          ]
        : const [];
    return TitleCleanConfig(
      enabled: raw['enabled'] != false,
      stripMatchedTags: raw['stripMatchedTags'] != false,
      stripMatchedAuthor: raw['stripMatchedAuthor'] != false,
      customStripTerms: strings(raw['customStripTerms']),
      customKeepTerms: strings(raw['customKeepTerms']),
      applyToCoreHome: raw['applyToCoreHome'] != false,
      applyToTopic: raw['applyToTopic'] != false,
      applyToFavorites: raw['applyToFavorites'] == true,
      applyToSearch: raw['applyToSearch'] == true,
      applyToGlobal: raw['applyToGlobal'] == true,
    );
  }
}

String _normTitleTerm(String v) =>
    v.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

/// Display-only title cleaning: strips leading/trailing bracket blocks
/// matching keep/strip/author/tag rules. Core text untouched.
String cleanDisplayTitle(
  String rawTitle, {
  String? author,
  Iterable<String> tags = const [],
  required TitleCleanConfig config,
  TitleCleanSurface? surface,
}) {
  if (!config.enabled ||
      (surface != null && !config.appliesTo(surface)) ||
      rawTitle.trim().isEmpty) {
    return rawTitle;
  }
  const openers = {'[': ']', '(': ')', '【': '】', '（': '）'};
  // Parse leading blocks
  var rest = rawTitle.trim();
  final leading = <({String raw, String inner})>[];
  while (rest.isNotEmpty && openers.containsKey(rest[0])) {
    final open = rest[0];
    final close = openers[open]!;
    var depth = 0;
    var end = -1;
    for (var i = 0; i < rest.length; i++) {
      if (rest[i] == open) {
        depth++;
      } else if (rest[i] == close) {
        depth--;
        if (depth == 0) {
          end = i;
          break;
        }
      }
      // nested round parens inside [] handled by depth of outer only; inner () don't affect ]
    }
    if (end < 0) break;
    leading.add((
      raw: rest.substring(0, end + 1),
      inner: rest.substring(1, end),
    ));
    rest = rest.substring(end + 1).trimLeft();
  }
  final trailing = <({String raw, String inner})>[];
  while (rest.isNotEmpty) {
    final last = rest[rest.length - 1];
    String? open;
    for (final e in openers.entries) {
      if (e.value == last) open = e.key;
    }
    if (open == null) break;
    var depth = 0;
    var start = -1;
    for (var i = rest.length - 1; i >= 0; i--) {
      if (rest[i] == last) {
        depth++;
      } else if (rest[i] == open) {
        depth--;
        if (depth == 0) {
          start = i;
          break;
        }
      }
    }
    if (start < 0) break;
    // ensure this block is at end (it is) and not whole core? allow, empty fallback later
    trailing.insert(0, (
      raw: rest.substring(start),
      inner: rest.substring(start + 1, rest.length - 1),
    ));
    rest = rest.substring(0, start).trimRight();
  }
  if (leading.isEmpty && trailing.isEmpty) return rawTitle;
  final keep = config.customKeepTerms.map(_normTitleTerm).toSet();
  final strip = config.customStripTerms.map(_normTitleTerm).toSet();
  final normAuthor = author == null ? null : _normTitleTerm(author);
  final tagSet = <String>{};
  for (final t in tags) {
    tagSet.add(_normTitleTerm(t));
    final i1 = t.indexOf(':');
    final i2 = t.indexOf('：');
    final idx = i1 >= 0 ? i1 : i2;
    if (idx >= 0 && idx + 1 < t.length) {
      tagSet.add(_normTitleTerm(t.substring(idx + 1)));
    }
  }
  bool shouldStrip(String inner) {
    final n = _normTitleTerm(inner);
    if (keep.contains(n)) return false;
    if (strip.contains(n)) return true;
    if (config.stripMatchedAuthor &&
        normAuthor != null &&
        normAuthor.isNotEmpty) {
      if (n == normAuthor) return true;
      // circle (author) form
      final m = RegExp(r'^(.*?)\s*[(（](.*)[)）]$').firstMatch(inner.trim());
      if (m != null) {
        if (_normTitleTerm(m.group(1)!) == normAuthor ||
            _normTitleTerm(m.group(2)!) == normAuthor) {
          return true;
        }
      }
    }
    if (config.stripMatchedTags && tagSet.contains(n)) return true;
    return false;
  }

  final parts = <String>[
    for (final b in leading)
      if (!shouldStrip(b.inner)) b.raw,
    if (rest.isNotEmpty) rest,
    for (final b in trailing)
      if (!shouldStrip(b.inner)) b.raw,
  ];
  final result = parts.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return result.isEmpty ? rawTitle : result;
}

/// Per-source automatic-topic governance (Stage 8-TopicArch-1).
/// Disabling a source only removes it from automatic/rule pools;
/// curated members and candidate search remain available.
class TopicSourceOverride {
  final bool enabled;
  final int? minItemsOverride;

  const TopicSourceOverride({this.enabled = true, this.minItemsOverride});

  TopicSourceOverride copyWith({
    bool? enabled,
    Object? minItemsOverride = _topicScopeUnset,
  }) => TopicSourceOverride(
    enabled: enabled ?? this.enabled,
    minItemsOverride: identical(minItemsOverride, _topicScopeUnset)
        ? this.minItemsOverride
        : (minItemsOverride as int?)?.clamp(1, 50),
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    if (minItemsOverride != null)
      'minItemsOverride': minItemsOverride!.clamp(1, 50),
  };

  static TopicSourceOverride fromJson(dynamic raw) {
    if (raw is! Map) return const TopicSourceOverride();
    final min = raw['minItemsOverride'];
    return TopicSourceOverride(
      enabled: raw['enabled'] != false,
      minItemsOverride: min is num ? min.toInt().clamp(1, 50) : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TopicSourceOverride &&
      enabled == other.enabled &&
      minItemsOverride == other.minItemsOverride;

  @override
  int get hashCode => Object.hash(enabled, minItemsOverride);
}

const Object _topicScopeUnset = Object();

/// Installed source name when known; otherwise the raw source key.
/// Deliberately avoids any ComicType key round-trip.
String topicSourceDisplayName(
  String sourceKey,
  Map<String, String> installedNames,
) {
  final name = installedNames[sourceKey]?.trim();
  return name == null || name.isEmpty ? sourceKey : name;
}

enum TopicHubCardStyle {
  detailedList,
  compactList,
  grid,
  bannerStrip,
  magazineSlanted,
  immersiveGrid,
  timeline,
  verticalSliceStrip,
  asymmetricMosaic,

  /// Album-page-only overlay styles (Stage 8-TopicDetail-2).
  /// Never valid on the hub: [sanitizeHubCardStyle] maps them
  /// back to [detailedList].
  overlayPoster,
  overlayCropped,

  /// Subgroup-card only (TopicDetailUpgrade-1): resolves to a
  /// magazine-slanted topic card. Hub/album sanitizers map it to
  /// their historic defaults so it never leaks into style menus.
  auto,
}

/// Where the album stats panel sits in the scrolling list
/// (Stage 8-TopicDetail-2). [auto] resolves in
/// [resolveAlbumWorkViewDefaults]: smart / time-sorted /
/// banner / large albums lead with stats, the rest trail.
enum TopicStatsPanelPlacement { auto, top, bottom }

/// Album header presentation (Stage 8-TopicDetail-3). [auto]
/// resolves by album kind in [resolveAlbumWorkViewDefaults];
/// the resolved value is never [auto].
enum TopicAlbumHeaderStyle {
  auto,
  slanted,
  splitFullCover,
  coverTrack,
  wideHero,
}

/// Album stats presentation (Stage 8-TopicDetail-3). [auto]
/// resolves by album kind; resolved value is never [auto].
enum TopicAlbumStatsStyle {
  auto,
  compactBar,
  kpiGrid,
  timelineChart,
  progressCards,
  textSummary,
  visualRanking,
}

/// Stats perspective (Stage 9-TopicDetailStats-1): [auto] shows
/// works when reading signals exist, otherwise tag/attribute
/// distribution for unread network albums.
enum TopicAlbumStatsPerspective {
  auto,
  works,
  tags;

  static TopicAlbumStatsPerspective fromString(Object? value) =>
      values.firstWhere((e) => e.name == value, orElse: () => auto);
  String toValue() => name;
}

/// Discover randomness (Stage 8-TopicVisual-3): balanced preserves
/// the historic exponential-race weights, explore softens them,
/// pureRandom ignores weights entirely.
enum TopicDiscoverRandomness { balanced, explore, pureRandom }

/// Discover presentation modes (Stage 8-Discover-2). [portal]
/// is the historic mixed portal and the default; [list] is the
/// historic unified list. The legacy boolean
/// [TopicScopeConfig.discoverPortalEnabled] is a derived shim:
/// true exactly in [portal] mode.
enum TopicDiscoverMode { portal, smart, magazine, gallery, tracks, list }

/// Smart-topics presentation (Stage 8-SmartTopics-4). The
/// workbench is the default; [list] is the historic album list.
enum TopicSmartViewMode { workbench, dashboard, timeline, list }

enum TopicHubCardSize { compact, standard, large }

/// Work-card metadata presentation on the album page
/// (Stage 8-TopicPolish-3).
enum TopicWorkMetaMode { autoByTopic, showAll, minimal }

/// Album-page work sorting (Stage 8-TopicPolish-4). The first,
/// sixth and last values preserve the historic three sorts.
enum TopicAlbumSort {
  recommended,
  smart,
  recentRead,
  dormant,
  neverRead,
  readingTime,
  revisit,
  progress,
  chapterCount,
  rating,
  recentCommented,
  commentCount,
  title,
  addedTime,
  followStatus,
  recentObservedUpdates,
}

/// Album-page work grouping (Stage 8-TopicPolish-4).
enum TopicAlbumGroupBy {
  none,
  progress,
  readDuration,
  recency,
  source,
  favorite,
  tag,
  addedTime,
  followStatus,
  readingDepth,
  nameAz,
  observedUpdates,
}

/// Detail-page browsing perspective (Phase 14-2a).
enum TopicAlbumPerspective {
  continueReading,
  highlights,
  backlog,
  recall,
  all;

  String toValue() => name;

  static TopicAlbumPerspective? tryParse(Object? raw) {
    if (raw is! String) return null;
    for (final e in values) {
      if (e.name == raw) return e;
    }
    return null;
  }
}

/// Default perspective when entering an album without an explicit override:
/// [TopicAlbumPerspective.continueReading] if any work is actively reading,
/// otherwise [TopicAlbumPerspective.all].
TopicAlbumPerspective resolveDefaultTopicAlbumPerspective(
  Iterable<TopicWorkItem> works,
  int nowMs,
) {
  for (final w in works) {
    if (topicWorkDepth(w, nowMs) == TopicWorkDepth.reading) {
      return TopicAlbumPerspective.continueReading;
    }
  }
  return TopicAlbumPerspective.all;
}

/// Cover-preview ordering for topic cards (Stage 8-TopicPolish-2, 14-6).
/// [readingWeight] is the default deterministic weight-then-time order;
/// [dynamicRotate] preserves the historic seed-rotation behaviour;
/// every other value sorts the full album deterministically.
enum TopicPreviewPriority {
  readingWeight,
  dynamicRotate,
  recentRead,
  recentAdded,
  unreadFirst,
  inProgressFirst,
  mostRevisited,
  mostReadTime,
}

/// Outer hub grouping mode (Stage 8-TopicSmartGroup-1b1, expanded in 14-7a).
enum TopicHubGroupingMode {
  smart,
  sourceAndCategory,
  none,
  byReadTime,
  byWorkCount,
  byRecentActivity,
  byNameAz,
  byCalendarPeriod,
  byBacklog,
  byObservedUpdates;

  static TopicHubGroupingMode fromString(Object? value) =>
      values.firstWhere((e) => e.name == value, orElse: () => smart);
  String toValue() => name;
}

/// Smart-group ordering priority (Stage 9-SmartGroupUpgrade-1).
enum TopicSmartPriority {
  balanced,
  highEngagement,
  largeVolume,
  recentActivity;

  static TopicSmartPriority fromString(Object? value) =>
      values.firstWhere((e) => e.name == value, orElse: () => balanced);
  String toValue() => name;
}

/// How a per-subgroup style sheet is triggered
/// (Stage 9-TopicDetailSubgroupStyle-1).
enum TopicSubgroupStyleTrigger {
  both,
  buttonOnly,
  longPressOnly;

  static TopicSubgroupStyleTrigger fromString(Object? value) =>
      values.firstWhere((e) => e.name == value, orElse: () => both);
  String toValue() => name;
}

/// Stable per-group style key: parent album + grouping dimension
/// + group id, so the same group title under another parent or
/// dimension never shares a style override.
String topicAlbumSubgroupStyleKey(
  String parentAlbumId,
  TopicAlbumGroupBy groupBy,
  String groupId,
) => '$parentAlbumId|${groupBy.name}|$groupId';

/// Hub album sorting dimensions missing from the album-work sort:
/// work volume, total reading time, composite engagement, follow updates,
/// least-read discovery, recent activity (Phase 14-1), and high-efficiency
/// reading/backlog/smoothed-avg/added-time sorts (Phase 14-3c).
enum TopicHubAlbumSort {
  recommended,
  workCount,
  readingTime,
  engagement,
  followUpdates,
  leastRead,
  recentActivity,
  activeReading,
  backlogVolume,
  avgReadTime,
  recentlyAdded,
  nameAsc,
  recentObservedUpdates;

  static TopicHubAlbumSort fromString(Object? value) =>
      values.firstWhere((e) => e.name == value, orElse: () => recommended);
  String toValue() => name;
}

/// Primary high-efficiency hub sorts displayed inline in the expanded bar.
const List<TopicHubAlbumSort> kPrimaryTopicHubAlbumSorts = [
  TopicHubAlbumSort.recommended,
  TopicHubAlbumSort.activeReading,
  TopicHubAlbumSort.readingTime,
  TopicHubAlbumSort.backlogVolume,
];

/// Secondary hub sorts displayed under the "More sorts" disclosure.
const List<TopicHubAlbumSort> kSecondaryTopicHubAlbumSorts = [
  TopicHubAlbumSort.avgReadTime,
  TopicHubAlbumSort.recentlyAdded,
  TopicHubAlbumSort.recentActivity,
  TopicHubAlbumSort.leastRead,
  TopicHubAlbumSort.workCount,
  TopicHubAlbumSort.engagement,
  TopicHubAlbumSort.followUpdates,
  TopicHubAlbumSort.recentObservedUpdates,
  TopicHubAlbumSort.nameAsc,
];

/// Non-empty section bucket for the Hub Dictionary Directory view (Phase 14-3c).
class TopicHubDirectoryBucket {
  final String id;
  final String labelKey;
  final List<TopicAlbum> albums;
  final int startIndex;

  const TopicHubDirectoryBucket({
    required this.id,
    required this.labelKey,
    required this.albums,
    required this.startIndex,
  });
}

/// Safe parser for persisted `hubAlbumSortByNav` maps; drops empty keys and
/// unknown values instead of throwing.
Map<String, TopicHubAlbumSort> parseTopicHubAlbumSortMap(Object? raw) =>
    raw is Map
    ? {
        for (final e in raw.entries)
          if ('${e.key}'.trim().isNotEmpty &&
              TopicHubAlbumSort.values.any((s) => s.name == e.value))
            '${e.key}'.trim(): TopicHubAlbumSort.fromString(e.value),
      }
    : const {};

/// Local smart visual presets for Topic Hub (Phase 14-3a).
/// All legacy styles remain intact; [classic] keeps prior behavior unchanged.
enum TopicHubVisualPreset {
  classic,
  bento,
  bookshelf,
  directory;

  static TopicHubVisualPreset fromString(Object? raw) =>
      values.firstWhere((e) => e.name == raw, orElse: () => classic);
  String toValue() => name;
}

/// Safe parser for persisted `hubVisualPresetByNav` maps; drops empty keys
/// and unknown values instead of throwing.
Map<String, TopicHubVisualPreset> parseTopicHubVisualPresetMap(Object? raw) =>
    raw is Map
    ? {
        for (final e in raw.entries)
          if ('${e.key}'.trim().isNotEmpty &&
              TopicHubVisualPreset.values.any((p) => p.name == e.value))
            '${e.key}'.trim(): TopicHubVisualPreset.fromString(e.value),
      }
    : const {};

/// Strategy actually used by a grouping plan; [smart] mode may
/// adapt to source/category or collection-adaptive tiers when a
/// library has almost no reading time (network favorites).
enum TopicHubGroupingStrategy {
  flat,
  smartTiers,
  sourceAndCategory,
  collectionAdaptive,
  manualBuckets,
}

enum TopicHubGroupSectionKind {
  flat,
  featured,
  compactShowcase,
  standard,
  longTail,
  sourceCategory,
  manualBucket,
}

/// Immutable per-group hub layout override. A group key is a nav key
/// (`nav:discover` / `nav:custom` / `nav:tag` / `nav:author` /
/// `nav:smart`) or a parent key (`parent:<sourceKey|all>:<parent>`).
class TopicHubLayoutOverride {
  final TopicHubCardStyle style;
  final TopicHubCardSize size;

  const TopicHubLayoutOverride({required this.style, required this.size});

  TopicHubLayoutOverride copyWith({
    TopicHubCardStyle? style,
    TopicHubCardSize? size,
  }) => TopicHubLayoutOverride(
    style: style ?? this.style,
    size: size ?? this.size,
  );

  Map<String, dynamic> toJson() => {
    'style': sanitizeHubCardStyle(style).name,
    'size': size.name,
  };

  /// Safe fallback: anything that is not a map with a known style
  /// and size name resolves to null (the entry is dropped).
  static TopicHubLayoutOverride? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    TopicHubCardStyle? style;
    TopicHubCardSize? size;
    for (final e in TopicHubCardStyle.values) {
      if (e.name == raw['style']) style = e;
    }
    for (final e in TopicHubCardSize.values) {
      if (e.name == raw['size']) size = e;
    }
    if (style == null || size == null) return null;
    return TopicHubLayoutOverride(
      style: sanitizeHubCardStyle(style),
      size: size,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TopicHubLayoutOverride &&
      style == other.style &&
      size == other.size;

  @override
  int get hashCode => Object.hash(style, size);

  @override
  String toString() => 'TopicHubLayoutOverride(${style.name}, ${size.name})';
}

/// Structured (source, parent-category) selector for cross-source
/// parent groups without tag mapping (Stage 8-TopicHubRedesign-2).
/// [parent] may be '' for flat tags with no parent category.
class TopicParentSelector {
  final String sourceKey;
  final String parent;
  const TopicParentSelector({required this.sourceKey, required this.parent});
  Map<String, dynamic> toJson() => {'sourceKey': sourceKey, 'parent': parent};
  static TopicParentSelector? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final sourceKey = '${raw['sourceKey'] ?? ''}'.trim();
    if (sourceKey.isEmpty || !raw.containsKey('parent')) return null;
    return TopicParentSelector(
      sourceKey: sourceKey,
      parent: '${raw['parent'] ?? ''}'.trim(),
    );
  }

  static List<TopicParentSelector> listFromJson(dynamic raw) {
    if (raw is! List) return const [];
    final seen = <TopicParentSelector>{};
    return [
      for (final e in raw)
        if (TopicParentSelector.fromJson(e) case final v?)
          if (seen.add(v)) v,
    ];
  }

  @override
  bool operator ==(Object other) =>
      other is TopicParentSelector &&
      sourceKey == other.sourceKey &&
      parent == other.parent;
  @override
  int get hashCode => Object.hash(sourceKey, parent);
  @override
  String toString() => '$sourceKey:$parent';
}

/// Six styles are valid for album work cards; anything else
/// (including visual hub styles) falls back to grid.
TopicHubCardStyle sanitizeAlbumWorkCardStyle(TopicHubCardStyle style) =>
    switch (style) {
      TopicHubCardStyle.grid ||
      TopicHubCardStyle.detailedList ||
      TopicHubCardStyle.compactList ||
      TopicHubCardStyle.timeline ||
      TopicHubCardStyle.overlayPoster ||
      TopicHubCardStyle.overlayCropped => style,
      _ => TopicHubCardStyle.grid,
    };

/// Hub guard (Stage 8-TopicDetail-2): the album-only overlay
/// styles are never hub styles; a persisted / hand-edited hub
/// value naming one falls back to detailedList. Every other
/// hub style passes through unchanged.
TopicHubCardStyle sanitizeHubCardStyle(TopicHubCardStyle style) =>
    switch (style) {
      TopicHubCardStyle.overlayPoster ||
      TopicHubCardStyle.overlayCropped ||
      TopicHubCardStyle.auto => TopicHubCardStyle.detailedList,
      _ => style,
    };

/// Subgroup-card style guard: auto is meaningful here, album-only
/// overlay styles fall back to auto.
/// Keep only the newest [maxEntries] style-map entries
/// (insertion order), preventing orphan keys from growing
/// the synced scope without bound (Phase9AuditFix P3-9).
Map<String, TopicHubCardStyle> capStyleMap(
  Map<String, TopicHubCardStyle> input, {
  int maxEntries = 200,
}) {
  if (maxEntries <= 0) return const {};
  if (input.length <= maxEntries) return Map.of(input);
  return Map.fromEntries(input.entries.skip(input.length - maxEntries));
}

TopicHubCardStyle sanitizeSubgroupCardStyle(TopicHubCardStyle style) =>
    switch (style) {
      TopicHubCardStyle.overlayPoster ||
      TopicHubCardStyle.overlayCropped => TopicHubCardStyle.auto,
      _ => style,
    };

double? clampAlbumWorkCardTargetWidth(double? value) {
  if (value == null || !value.isFinite) return null;
  return value.clamp(84.0, 240.0);
}

/// Short badge duration (Stage 8-TopicDetail-2): `45s`, `42m`,
/// `1.5h`, `2h`. Negative / zero clamp to `0s`.
String formatShortReadingDuration(int totalSeconds) {
  if (totalSeconds <= 0) return '0s';
  if (totalSeconds < 60) return '${totalSeconds}s';
  if (totalSeconds < 3600) return '${(totalSeconds / 60).round()}m';
  final hours = totalSeconds / 3600;
  final text = hours.toStringAsFixed(1);
  return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text}h';
}

/// Overlay text density by card height (Stage 8-TopicDetail-2).
/// The pin/remove buttons occupy y in [4, 34]; a density is only
/// chosen when button zone + overlay + 6dp gap fits the card, so
/// overlay text can never slide under the buttons. [compact] is
/// the floor for the shortest cropped cards.
enum TopicOverlayDensity { full, reduced, compact }

double topicOverlayHeight(TopicOverlayDensity density, double textScaler) {
  final scale = textScaler <= 0 ? 1.0 : textScaler;
  // Measured estimates from the TopicDetail survey: title lines
  // + meta lines + badge row + padding, scaled by text size.
  final base = switch (density) {
    TopicOverlayDensity.full => 117.2,
    TopicOverlayDensity.reduced => 102.2,
    TopicOverlayDensity.compact => 59.1,
  };
  // Padding / gradient inset does not scale with text.
  return 18 + (base - 18) * scale;
}

TopicOverlayDensity resolveTopicOverlayDensity({
  required double cardHeight,
  double textScaler = 1.0,
  double cardWidth = double.infinity,
}) {
  // Narrow cards wrap the badge row onto a second line; budget
  // for it so full density cannot creep under the buttons.
  final wrapExtra = cardWidth < 160 ? 20.0 : 0.0;
  for (final density in TopicOverlayDensity.values) {
    final extra = density == TopicOverlayDensity.compact ? 0.0 : wrapExtra;
    if (cardHeight >=
        34 + topicOverlayHeight(density, textScaler) + extra + 6) {
      return density;
    }
  }
  return TopicOverlayDensity.compact;
}

/// Album work-list column count (Stage 8-TopicDetail-2):
/// overlayPoster shares the grid sizing, overlayCropped is
/// 1 col narrow / 2 cols from 720, compactList and timeline go
/// multi-column on wide panes instead of one stretched card.
int resolveAlbumWorkColumns({
  required TopicHubCardStyle style,
  required TopicHubCardSize size,
  required double width,
  double? targetCardWidth,
}) {
  final inner = width - 24;
  if (inner <= 0) return 1;
  final target = clampAlbumWorkCardTargetWidth(targetCardWidth);
  if (target != null &&
      (style == TopicHubCardStyle.grid ||
          style == TopicHubCardStyle.overlayPoster)) {
    return ((inner + 12) / (target + 12)).round().clamp(1, 10);
  }
  switch (style) {
    case TopicHubCardStyle.grid:
    case TopicHubCardStyle.overlayPoster:
      final (minW, maxW) = switch (size) {
        TopicHubCardSize.compact => (106.0, 136.0),
        TopicHubCardSize.standard => (136.0, 178.0),
        TopicHubCardSize.large => (178.0, 228.0),
      };
      var cols = ((inner + 12) / (maxW + 12)).ceil();
      if (cols < 1) cols = 1;
      while (cols > 1 && (inner - (cols - 1) * 12) / cols < minW) {
        cols--;
      }
      return cols;
    case TopicHubCardStyle.overlayCropped:
      return width >= 720 ? 2 : 1;
    case TopicHubCardStyle.compactList:
    case TopicHubCardStyle.timeline:
      return width >= 1100
          ? 3
          : width >= 720
          ? 2
          : 1;
    default:
      return width >= 720 ? 2 : 1;
  }
}

/// overlayCropped card height: 16:10, taller 4:3 on narrow
/// cards so the compact overlay still clears the buttons, and
/// capped at 240 on wide panes. Cover alignment stays
/// topCenter (TopicCoverThumb), so cropping eats the bottom.
double resolveOverlayCroppedHeight(double cardWidth) {
  if (cardWidth <= 0) return 0;
  final ratio = cardWidth < 240 ? 4 / 3 : 16 / 10;
  final height = cardWidth / ratio;
  return height > 240 ? 240 : height;
}

/// Dynamic album header banner (Stage 8-TopicDetail-2):
/// height by size, clamped on narrow panes; slice count aims
/// for slices about 0.85 * height wide, clamped 3..8.
double resolveTopicAlbumBannerHeight({
  required TopicHubCardSize size,
  required double width,
}) {
  var height = switch (size) {
    TopicHubCardSize.compact => 112.0,
    TopicHubCardSize.standard => 136.0,
    TopicHubCardSize.large => 164.0,
  };
  if (width < 260) {
    final cap = width * 0.65;
    if (height > cap) height = cap;
  }
  return height;
}

int resolveTopicAlbumBannerSliceCount({
  required double width,
  required double height,
}) {
  if (width <= 0 || height <= 0) return 3;
  final raw = (width / (height * 0.85)).round();
  return raw < 3
      ? 3
      : raw > 8
      ? 8
      : raw;
}

/// Per-album view override (Stage 8-TopicDetail-1). Every field
/// is nullable: null means "inherit from auto/global".
class TopicAlbumViewOverride {
  final TopicHubCardStyle? style;
  final TopicHubCardSize? size;
  final TopicWorkMetaMode? metaMode;
  final TopicAlbumGroupBy? groupBy;
  final TopicAlbumSort? sort;
  final TopicAlbumPerspective? perspective;
  final bool? showCoverBadges;
  final bool? showHeaderBanner;
  final bool? showStatsPanel;
  final TopicStatsPanelPlacement? statsPanelPlacement;
  final TopicAlbumHeaderStyle? headerStyle;
  final TopicAlbumStatsStyle? statsStyle;
  final TopicAlbumStatsPerspective? statsPerspective;
  final bool? denoiseShallowProgress;

  /// Null inherits; <=0 explicitly means auto width; >0 is a
  /// target card width clamped to 84..240 when resolved.
  final double? workCardTargetWidth;
  final TopicHubCardSize? headerBannerSize;
  final bool? headerBannerSizeAuto;
  final bool? tagGroupMultiAssign;
  final bool? groupAsSubtopics;
  final TopicHubCardStyle? subgroupCardStyle;
  final int? directoryColumns;
  final bool? directoryShowCovers;
  final bool? showGroupIndexBar;
  final int updatedAtMs;
  const TopicAlbumViewOverride({
    this.style,
    this.size,
    this.metaMode,
    this.groupBy,
    this.sort,
    this.perspective,
    this.showCoverBadges,
    this.showHeaderBanner,
    this.showStatsPanel,
    this.statsPanelPlacement,
    this.headerStyle,
    this.statsStyle,
    this.statsPerspective,
    this.denoiseShallowProgress,
    this.workCardTargetWidth,
    this.headerBannerSize,
    this.headerBannerSizeAuto,
    this.tagGroupMultiAssign,
    this.groupAsSubtopics,
    this.subgroupCardStyle,
    this.directoryColumns,
    this.directoryShowCovers,
    this.showGroupIndexBar,
    this.updatedAtMs = 0,
  });
  bool get isEmpty =>
      style == null &&
      size == null &&
      metaMode == null &&
      groupBy == null &&
      sort == null &&
      perspective == null &&
      showCoverBadges == null &&
      showHeaderBanner == null &&
      showStatsPanel == null &&
      statsPanelPlacement == null &&
      headerStyle == null &&
      statsStyle == null &&
      statsPerspective == null &&
      denoiseShallowProgress == null &&
      workCardTargetWidth == null &&
      headerBannerSize == null &&
      headerBannerSizeAuto == null &&
      tagGroupMultiAssign == null &&
      groupAsSubtopics == null &&
      subgroupCardStyle == null &&
      directoryColumns == null &&
      directoryShowCovers == null &&
      showGroupIndexBar == null;
  TopicAlbumViewOverride copyWith({
    Object? style = _topicScopeUnset,
    Object? size = _topicScopeUnset,
    Object? metaMode = _topicScopeUnset,
    Object? groupBy = _topicScopeUnset,
    Object? sort = _topicScopeUnset,
    Object? perspective = _topicScopeUnset,
    Object? showCoverBadges = _topicScopeUnset,
    Object? showHeaderBanner = _topicScopeUnset,
    Object? showStatsPanel = _topicScopeUnset,
    Object? statsPanelPlacement = _topicScopeUnset,
    Object? headerStyle = _topicScopeUnset,
    Object? statsStyle = _topicScopeUnset,
    Object? statsPerspective = _topicScopeUnset,
    Object? denoiseShallowProgress = _topicScopeUnset,
    Object? workCardTargetWidth = _topicScopeUnset,
    Object? headerBannerSize = _topicScopeUnset,
    Object? headerBannerSizeAuto = _topicScopeUnset,
    Object? tagGroupMultiAssign = _topicScopeUnset,
    Object? groupAsSubtopics = _topicScopeUnset,
    Object? subgroupCardStyle = _topicScopeUnset,
    Object? directoryColumns = _topicScopeUnset,
    Object? directoryShowCovers = _topicScopeUnset,
    Object? showGroupIndexBar = _topicScopeUnset,
    int? updatedAtMs,
  }) => TopicAlbumViewOverride(
    style: identical(style, _topicScopeUnset)
        ? this.style
        : (style as TopicHubCardStyle?) == null
        ? null
        : sanitizeAlbumWorkCardStyle(style as TopicHubCardStyle),
    size: identical(size, _topicScopeUnset)
        ? this.size
        : size as TopicHubCardSize?,
    metaMode: identical(metaMode, _topicScopeUnset)
        ? this.metaMode
        : metaMode as TopicWorkMetaMode?,
    groupBy: identical(groupBy, _topicScopeUnset)
        ? this.groupBy
        : groupBy as TopicAlbumGroupBy?,
    sort: identical(sort, _topicScopeUnset)
        ? this.sort
        : sort as TopicAlbumSort?,
    perspective: identical(perspective, _topicScopeUnset)
        ? this.perspective
        : perspective as TopicAlbumPerspective?,
    showCoverBadges: identical(showCoverBadges, _topicScopeUnset)
        ? this.showCoverBadges
        : showCoverBadges as bool?,
    showHeaderBanner: identical(showHeaderBanner, _topicScopeUnset)
        ? this.showHeaderBanner
        : showHeaderBanner as bool?,
    showStatsPanel: identical(showStatsPanel, _topicScopeUnset)
        ? this.showStatsPanel
        : showStatsPanel as bool?,
    statsPanelPlacement: identical(statsPanelPlacement, _topicScopeUnset)
        ? this.statsPanelPlacement
        : statsPanelPlacement as TopicStatsPanelPlacement?,
    headerStyle: identical(headerStyle, _topicScopeUnset)
        ? this.headerStyle
        : headerStyle as TopicAlbumHeaderStyle?,
    statsStyle: identical(statsStyle, _topicScopeUnset)
        ? this.statsStyle
        : statsStyle as TopicAlbumStatsStyle?,
    statsPerspective: identical(statsPerspective, _topicScopeUnset)
        ? this.statsPerspective
        : statsPerspective as TopicAlbumStatsPerspective?,
    denoiseShallowProgress: identical(denoiseShallowProgress, _topicScopeUnset)
        ? this.denoiseShallowProgress
        : denoiseShallowProgress as bool?,
    workCardTargetWidth: identical(workCardTargetWidth, _topicScopeUnset)
        ? this.workCardTargetWidth
        : workCardTargetWidth as double?,
    headerBannerSize: identical(headerBannerSize, _topicScopeUnset)
        ? this.headerBannerSize
        : headerBannerSize as TopicHubCardSize?,
    headerBannerSizeAuto: identical(headerBannerSizeAuto, _topicScopeUnset)
        ? this.headerBannerSizeAuto
        : headerBannerSizeAuto as bool?,
    tagGroupMultiAssign: identical(tagGroupMultiAssign, _topicScopeUnset)
        ? this.tagGroupMultiAssign
        : tagGroupMultiAssign as bool?,
    groupAsSubtopics: identical(groupAsSubtopics, _topicScopeUnset)
        ? this.groupAsSubtopics
        : groupAsSubtopics as bool?,
    subgroupCardStyle: identical(subgroupCardStyle, _topicScopeUnset)
        ? this.subgroupCardStyle
        : (subgroupCardStyle as TopicHubCardStyle?) == null
        ? null
        : sanitizeSubgroupCardStyle(subgroupCardStyle as TopicHubCardStyle),
    directoryColumns: identical(directoryColumns, _topicScopeUnset)
        ? this.directoryColumns
        : (directoryColumns as int?) == null
        ? null
        : sanitizeTopicDirectoryColumns(directoryColumns as int),
    directoryShowCovers: identical(directoryShowCovers, _topicScopeUnset)
        ? this.directoryShowCovers
        : directoryShowCovers as bool?,
    showGroupIndexBar: identical(showGroupIndexBar, _topicScopeUnset)
        ? this.showGroupIndexBar
        : showGroupIndexBar as bool?,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );
  Map<String, dynamic> toJson() => {
    if (style != null) 'style': sanitizeAlbumWorkCardStyle(style!).name,
    if (size != null) 'size': size!.name,
    if (metaMode != null) 'metaMode': metaMode!.name,
    if (groupBy != null) 'groupBy': groupBy!.name,
    if (sort != null) 'sort': sort!.name,
    if (perspective != null) 'perspective': perspective!.toValue(),
    if (showCoverBadges != null) 'showCoverBadges': showCoverBadges,
    if (showHeaderBanner != null) 'showHeaderBanner': showHeaderBanner,
    if (showStatsPanel != null) 'showStatsPanel': showStatsPanel,
    if (statsPanelPlacement != null)
      'statsPanelPlacement': statsPanelPlacement!.name,
    if (headerStyle != null) 'headerStyle': headerStyle!.name,
    if (statsStyle != null) 'statsStyle': statsStyle!.name,
    if (statsPerspective != null)
      'statsPerspective': statsPerspective!.toValue(),
    if (denoiseShallowProgress != null)
      'denoiseShallowProgress': denoiseShallowProgress,
    if (workCardTargetWidth != null) 'workCardTargetWidth': workCardTargetWidth,
    if (headerBannerSize != null) 'headerBannerSize': headerBannerSize!.name,
    if (headerBannerSizeAuto != null)
      'headerBannerSizeAuto': headerBannerSizeAuto,
    if (tagGroupMultiAssign != null) 'tagGroupMultiAssign': tagGroupMultiAssign,
    if (groupAsSubtopics != null) 'groupAsSubtopics': groupAsSubtopics,
    if (subgroupCardStyle != null)
      'subgroupCardStyle': sanitizeSubgroupCardStyle(subgroupCardStyle!).name,
    if (directoryColumns != null)
      'directoryColumns': sanitizeTopicDirectoryColumns(directoryColumns),
    if (directoryShowCovers != null) 'directoryShowCovers': directoryShowCovers,
    if (showGroupIndexBar != null) 'showGroupIndexBar': showGroupIndexBar,
    'updatedAtMs': updatedAtMs,
  };
  static TopicAlbumViewOverride? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    T? parse<T extends Enum>(List<T> values, dynamic v) {
      for (final e in values) {
        if (e.name == v) return e;
      }
      return null;
    }

    bool? parseBool(dynamic v) => v is bool ? v : null;
    final style = parse(TopicHubCardStyle.values, raw['style']);
    final out = TopicAlbumViewOverride(
      style: style == null ? null : sanitizeAlbumWorkCardStyle(style),
      size: parse(TopicHubCardSize.values, raw['size']),
      metaMode: parse(TopicWorkMetaMode.values, raw['metaMode']),
      groupBy: parse(TopicAlbumGroupBy.values, raw['groupBy']),
      sort: parse(TopicAlbumSort.values, raw['sort']),
      perspective: TopicAlbumPerspective.tryParse(raw['perspective']),
      showCoverBadges: parseBool(raw['showCoverBadges']),
      showHeaderBanner: parseBool(raw['showHeaderBanner']),
      showStatsPanel: parseBool(raw['showStatsPanel']),
      statsPanelPlacement: parse(
        TopicStatsPanelPlacement.values,
        raw['statsPanelPlacement'],
      ),
      headerStyle: parse(TopicAlbumHeaderStyle.values, raw['headerStyle']),
      statsStyle: parse(TopicAlbumStatsStyle.values, raw['statsStyle']),
      statsPerspective: raw['statsPerspective'] == null
          ? null
          : TopicAlbumStatsPerspective.values.any(
              (e) => e.name == raw['statsPerspective'],
            )
          ? TopicAlbumStatsPerspective.fromString(raw['statsPerspective'])
          : null,
      denoiseShallowProgress: parseBool(raw['denoiseShallowProgress']),
      workCardTargetWidth: raw['workCardTargetWidth'] is num
          ? (raw['workCardTargetWidth'] as num).toDouble()
          : null,
      headerBannerSize: parse(TopicHubCardSize.values, raw['headerBannerSize']),
      headerBannerSizeAuto: parseBool(raw['headerBannerSizeAuto']),
      tagGroupMultiAssign: parseBool(raw['tagGroupMultiAssign']),
      groupAsSubtopics: parseBool(raw['groupAsSubtopics']),
      subgroupCardStyle: () {
        final v = parse(TopicHubCardStyle.values, raw['subgroupCardStyle']);
        return v == null ? null : sanitizeSubgroupCardStyle(v);
      }(),
      directoryColumns:
          raw['directoryColumns'] is num &&
              (raw['directoryColumns'] as num).toDouble().isFinite
          ? sanitizeTopicDirectoryColumns(
              (raw['directoryColumns'] as num).toInt(),
            )
          : null,
      directoryShowCovers: parseBool(raw['directoryShowCovers']),
      showGroupIndexBar: parseBool(raw['showGroupIndexBar']),
      updatedAtMs: raw['updatedAtMs'] is num
          ? (raw['updatedAtMs'] as num).toInt()
          : 0,
    );
    return out.isEmpty ? null : out;
  }

  @override
  bool operator ==(Object other) =>
      other is TopicAlbumViewOverride &&
      style == other.style &&
      size == other.size &&
      metaMode == other.metaMode &&
      groupBy == other.groupBy &&
      sort == other.sort &&
      perspective == other.perspective &&
      showCoverBadges == other.showCoverBadges &&
      showHeaderBanner == other.showHeaderBanner &&
      showStatsPanel == other.showStatsPanel &&
      statsPanelPlacement == other.statsPanelPlacement &&
      headerStyle == other.headerStyle &&
      statsStyle == other.statsStyle &&
      statsPerspective == other.statsPerspective &&
      denoiseShallowProgress == other.denoiseShallowProgress &&
      workCardTargetWidth == other.workCardTargetWidth &&
      headerBannerSize == other.headerBannerSize &&
      headerBannerSizeAuto == other.headerBannerSizeAuto &&
      tagGroupMultiAssign == other.tagGroupMultiAssign &&
      groupAsSubtopics == other.groupAsSubtopics &&
      subgroupCardStyle == other.subgroupCardStyle &&
      directoryColumns == other.directoryColumns &&
      directoryShowCovers == other.directoryShowCovers &&
      showGroupIndexBar == other.showGroupIndexBar &&
      updatedAtMs == other.updatedAtMs;
  @override
  int get hashCode => Object.hashAll([
    style,
    size,
    metaMode,
    groupBy,
    sort,
    perspective,
    showCoverBadges,
    showHeaderBanner,
    showStatsPanel,
    statsPanelPlacement,
    headerStyle,
    statsStyle,
    statsPerspective,
    denoiseShallowProgress,
    workCardTargetWidth,
    headerBannerSize,
    headerBannerSizeAuto,
    tagGroupMultiAssign,
    groupAsSubtopics,
    subgroupCardStyle,
    directoryColumns,
    directoryShowCovers,
    showGroupIndexBar,
    updatedAtMs,
  ]);
}

/// Drops empty overrides and caps the map by evicting oldest
/// [TopicAlbumViewOverride.updatedAtMs] first. Never prunes by
/// currently-visible albums (orphans survive until the cap).
Map<String, TopicAlbumViewOverride> pruneAlbumViewOverrides(
  Map<String, TopicAlbumViewOverride> map, {
  int maxEntries = 200,
}) {
  final entries = [
    for (final e in map.entries)
      if (e.key.isNotEmpty && !e.value.isEmpty) e,
  ];
  if (entries.length <= maxEntries) return Map.fromEntries(entries);
  final sorted = [...entries]
    ..sort((a, b) {
      final byTime = a.value.updatedAtMs.compareTo(b.value.updatedAtMs);
      return byTime != 0 ? byTime : a.key.compareTo(b.key);
    });
  final keep = sorted.sublist(sorted.length - maxEntries);
  final keepKeys = {for (final e in keep) e.key};
  return {
    for (final e in entries)
      if (keepKeys.contains(e.key)) e.key: e.value,
  };
}

/// Display-only built-in tag translation (TagDisplay-1): never
/// mutates ids, canonical tags, or persisted rule fields. Missing
/// or blank translations fall back to the raw tag verbatim.
String translateTopicTagForDisplay(
  String raw, {
  required bool enabled,
  Map<String, String>? dictionary,
}) {
  if (!enabled ||
      raw.trim().isEmpty ||
      dictionary == null ||
      dictionary.isEmpty) {
    return raw;
  }
  final hit = dictionary[raw] ?? dictionary[raw.toLowerCase()];
  return (hit != null && hit.trim().isNotEmpty) ? hit : raw;
}

/// Configurable Discover weighted-random factors
/// (Stage 8-DiscoverWeight-1). Defaults reproduce the historic
/// [selectDiscoveryTopics] formula exactly; rating/unreadExplore
/// are opt-in (0). Values clamp to [0, 2]; randomnessStrength
/// null follows the [TopicDiscoverRandomness] preset.
class TopicDiscoverWeights {
  final double readTime;
  final double recency;
  final double favorite;
  final double workCount;
  final double inProgress;
  final double history;
  final double revisit;
  final double rating;
  final double unreadExplore;
  final double? randomnessStrength;

  const TopicDiscoverWeights({
    this.readTime = 1.0,
    this.recency = 1.0,
    this.favorite = 1.0,
    this.workCount = 1.0,
    this.inProgress = 1.0,
    this.history = 1.0,
    this.revisit = 1.0,
    this.rating = 0.0,
    this.unreadExplore = 0.0,
    this.randomnessStrength,
  });

  const TopicDiscoverWeights.defaults() : this();

  static const highRated = TopicDiscoverWeights(rating: 1.8, revisit: 1.2);
  static const unreadDiscovery = TopicDiscoverWeights(
    unreadExplore: 1.8,
    readTime: 0.3,
    recency: 0.4,
    randomnessStrength: 0.55,
  );
  static const recentFocus = TopicDiscoverWeights(
    recency: 2.0,
    inProgress: 1.6,
    readTime: 1.2,
  );

  static double _clampFactor(dynamic v, double fallback) {
    if (v is! num) return fallback;
    final d = v.toDouble();
    if (!d.isFinite) return fallback;
    return d.clamp(0.0, 2.0);
  }

  static double? _clampStrength(dynamic v) {
    if (v is! num) return null;
    final d = v.toDouble();
    if (!d.isFinite) return null;
    return d.clamp(0.0, 1.0);
  }

  bool get isDefault => this == const TopicDiscoverWeights();

  String get signature =>
      '$readTime|$recency|$favorite|$workCount|$inProgress|'
      '$history|$revisit|$rating|$unreadExplore|$randomnessStrength';

  TopicDiscoverWeights copyWith({
    double? readTime,
    double? recency,
    double? favorite,
    double? workCount,
    double? inProgress,
    double? history,
    double? revisit,
    double? rating,
    double? unreadExplore,
    Object? randomnessStrength = _topicScopeUnset,
  }) => TopicDiscoverWeights(
    readTime: _clampFactor(readTime ?? this.readTime, 1.0),
    recency: _clampFactor(recency ?? this.recency, 1.0),
    favorite: _clampFactor(favorite ?? this.favorite, 1.0),
    workCount: _clampFactor(workCount ?? this.workCount, 1.0),
    inProgress: _clampFactor(inProgress ?? this.inProgress, 1.0),
    history: _clampFactor(history ?? this.history, 1.0),
    revisit: _clampFactor(revisit ?? this.revisit, 1.0),
    rating: _clampFactor(rating ?? this.rating, 0.0),
    unreadExplore: _clampFactor(unreadExplore ?? this.unreadExplore, 0.0),
    randomnessStrength: identical(randomnessStrength, _topicScopeUnset)
        ? this.randomnessStrength
        : _clampStrength(randomnessStrength),
  );

  Map<String, dynamic> toJson() => {
    'readTime': _clampFactor(readTime, 1.0),
    'recency': _clampFactor(recency, 1.0),
    'favorite': _clampFactor(favorite, 1.0),
    'workCount': _clampFactor(workCount, 1.0),
    'inProgress': _clampFactor(inProgress, 1.0),
    'history': _clampFactor(history, 1.0),
    'revisit': _clampFactor(revisit, 1.0),
    'rating': _clampFactor(rating, 0.0),
    'unreadExplore': _clampFactor(unreadExplore, 0.0),
    if (randomnessStrength != null)
      'randomnessStrength': _clampStrength(randomnessStrength),
  };

  static TopicDiscoverWeights fromJson(dynamic raw) {
    if (raw is! Map) return const TopicDiscoverWeights();
    return TopicDiscoverWeights(
      readTime: _clampFactor(raw['readTime'], 1.0),
      recency: _clampFactor(raw['recency'], 1.0),
      favorite: _clampFactor(raw['favorite'], 1.0),
      workCount: _clampFactor(raw['workCount'], 1.0),
      inProgress: _clampFactor(raw['inProgress'], 1.0),
      history: _clampFactor(raw['history'], 1.0),
      revisit: _clampFactor(raw['revisit'], 1.0),
      rating: _clampFactor(raw['rating'], 0.0),
      unreadExplore: _clampFactor(raw['unreadExplore'], 0.0),
      randomnessStrength: _clampStrength(raw['randomnessStrength']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TopicDiscoverWeights &&
      other.readTime == readTime &&
      other.recency == recency &&
      other.favorite == favorite &&
      other.workCount == workCount &&
      other.inProgress == inProgress &&
      other.history == history &&
      other.revisit == revisit &&
      other.rating == rating &&
      other.unreadExplore == unreadExplore &&
      other.randomnessStrength == randomnessStrength;

  @override
  int get hashCode => Object.hash(
    readTime,
    recency,
    favorite,
    workCount,
    inProgress,
    history,
    revisit,
    rating,
    unreadExplore,
    randomnessStrength,
  );
}

/// Per-source follow rule override (Stage 8-FollowConfigFlex-1).
/// Every field is nullable; null inherits the global config.
class TopicFollowSourceRule {
  final bool? enabled;
  final bool? detectChapters;
  final bool? detectPages;
  final bool? detectUpdateTime;
  final bool? enableIntervalCheck;
  final int? intervalHours;
  final bool? enableDailyTimeCheck;
  final int? dailyCheckHour;
  final int? dailyCheckMinute;
  final int? workCooldownMinutes;
  final int? requestDelayMs;

  const TopicFollowSourceRule({
    this.enabled,
    this.detectChapters,
    this.detectPages,
    this.detectUpdateTime,
    this.enableIntervalCheck,
    this.intervalHours,
    this.enableDailyTimeCheck,
    this.dailyCheckHour,
    this.dailyCheckMinute,
    this.workCooldownMinutes,
    this.requestDelayMs,
  });

  bool get isEmpty =>
      enabled == null &&
      detectChapters == null &&
      detectPages == null &&
      detectUpdateTime == null &&
      enableIntervalCheck == null &&
      intervalHours == null &&
      enableDailyTimeCheck == null &&
      dailyCheckHour == null &&
      dailyCheckMinute == null &&
      workCooldownMinutes == null &&
      requestDelayMs == null;

  TopicFollowSourceRule copyWith({
    Object? enabled = _topicScopeUnset,
    Object? detectChapters = _topicScopeUnset,
    Object? detectPages = _topicScopeUnset,
    Object? detectUpdateTime = _topicScopeUnset,
    Object? enableIntervalCheck = _topicScopeUnset,
    Object? intervalHours = _topicScopeUnset,
    Object? enableDailyTimeCheck = _topicScopeUnset,
    Object? dailyCheckHour = _topicScopeUnset,
    Object? dailyCheckMinute = _topicScopeUnset,
    Object? workCooldownMinutes = _topicScopeUnset,
    Object? requestDelayMs = _topicScopeUnset,
  }) => TopicFollowSourceRule(
    enabled: identical(enabled, _topicScopeUnset)
        ? this.enabled
        : enabled as bool?,
    detectChapters: identical(detectChapters, _topicScopeUnset)
        ? this.detectChapters
        : detectChapters as bool?,
    detectPages: identical(detectPages, _topicScopeUnset)
        ? this.detectPages
        : detectPages as bool?,
    detectUpdateTime: identical(detectUpdateTime, _topicScopeUnset)
        ? this.detectUpdateTime
        : detectUpdateTime as bool?,
    enableIntervalCheck: identical(enableIntervalCheck, _topicScopeUnset)
        ? this.enableIntervalCheck
        : enableIntervalCheck as bool?,
    intervalHours: identical(intervalHours, _topicScopeUnset)
        ? this.intervalHours
        : (intervalHours as num?)?.toInt().clamp(1, 720),
    enableDailyTimeCheck: identical(enableDailyTimeCheck, _topicScopeUnset)
        ? this.enableDailyTimeCheck
        : enableDailyTimeCheck as bool?,
    dailyCheckHour: identical(dailyCheckHour, _topicScopeUnset)
        ? this.dailyCheckHour
        : (dailyCheckHour as num?)?.toInt().clamp(0, 23),
    dailyCheckMinute: identical(dailyCheckMinute, _topicScopeUnset)
        ? this.dailyCheckMinute
        : (dailyCheckMinute as num?)?.toInt().clamp(0, 59),
    workCooldownMinutes: identical(workCooldownMinutes, _topicScopeUnset)
        ? this.workCooldownMinutes
        : (workCooldownMinutes as num?)?.toInt().clamp(0, 10080),
    requestDelayMs: identical(requestDelayMs, _topicScopeUnset)
        ? this.requestDelayMs
        : (requestDelayMs as num?)?.toInt().clamp(0, 10000),
  );

  Map<String, dynamic> toJson() => {
    if (enabled != null) 'enabled': enabled,
    if (detectChapters != null) 'detectChapters': detectChapters,
    if (detectPages != null) 'detectPages': detectPages,
    if (detectUpdateTime != null) 'detectUpdateTime': detectUpdateTime,
    if (enableIntervalCheck != null) 'enableIntervalCheck': enableIntervalCheck,
    if (intervalHours != null) 'intervalHours': intervalHours!.clamp(1, 720),
    if (enableDailyTimeCheck != null)
      'enableDailyTimeCheck': enableDailyTimeCheck,
    if (dailyCheckHour != null) 'dailyCheckHour': dailyCheckHour!.clamp(0, 23),
    if (dailyCheckMinute != null)
      'dailyCheckMinute': dailyCheckMinute!.clamp(0, 59),
    if (workCooldownMinutes != null)
      'workCooldownMinutes': workCooldownMinutes!.clamp(0, 10080),
    if (requestDelayMs != null)
      'requestDelayMs': requestDelayMs!.clamp(0, 10000),
  };

  static TopicFollowSourceRule fromJson(dynamic raw) {
    if (raw is! Map) return const TopicFollowSourceRule();
    bool? b(String k) => raw[k] is bool ? raw[k] as bool : null;
    int? i(String k, int lo, int hi) =>
        raw[k] is num ? (raw[k] as num).toInt().clamp(lo, hi) : null;
    return TopicFollowSourceRule(
      enabled: b('enabled'),
      detectChapters: b('detectChapters'),
      detectPages: b('detectPages'),
      detectUpdateTime: b('detectUpdateTime'),
      enableIntervalCheck: b('enableIntervalCheck'),
      intervalHours: i('intervalHours', 1, 720),
      enableDailyTimeCheck: b('enableDailyTimeCheck'),
      dailyCheckHour: i('dailyCheckHour', 0, 23),
      dailyCheckMinute: i('dailyCheckMinute', 0, 59),
      workCooldownMinutes: i('workCooldownMinutes', 0, 10080),
      requestDelayMs: i('requestDelayMs', 0, 10000),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TopicFollowSourceRule &&
      enabled == other.enabled &&
      detectChapters == other.detectChapters &&
      detectPages == other.detectPages &&
      detectUpdateTime == other.detectUpdateTime &&
      enableIntervalCheck == other.enableIntervalCheck &&
      intervalHours == other.intervalHours &&
      enableDailyTimeCheck == other.enableDailyTimeCheck &&
      dailyCheckHour == other.dailyCheckHour &&
      dailyCheckMinute == other.dailyCheckMinute &&
      workCooldownMinutes == other.workCooldownMinutes &&
      requestDelayMs == other.requestDelayMs;

  @override
  int get hashCode => Object.hash(
    enabled,
    detectChapters,
    detectPages,
    detectUpdateTime,
    enableIntervalCheck,
    intervalHours,
    enableDailyTimeCheck,
    dailyCheckHour,
    dailyCheckMinute,
    workCooldownMinutes,
    requestDelayMs,
  );
}

/// Per-topic follow rule override; null inherits source/global.
class TopicFollowTopicRule {
  final bool? detectChapters;
  final bool? detectPages;
  final bool? detectUpdateTime;
  final bool? enableIntervalCheck;
  final int? intervalHours;
  final bool? enableDailyTimeCheck;
  final int? dailyCheckHour;
  final int? dailyCheckMinute;
  final bool? catchUpReminderEnabled;
  final int? catchUpMinUnreadChapters;

  const TopicFollowTopicRule({
    this.detectChapters,
    this.detectPages,
    this.detectUpdateTime,
    this.enableIntervalCheck,
    this.intervalHours,
    this.enableDailyTimeCheck,
    this.dailyCheckHour,
    this.dailyCheckMinute,
    this.catchUpReminderEnabled,
    this.catchUpMinUnreadChapters,
  });

  bool get isEmpty =>
      detectChapters == null &&
      detectPages == null &&
      detectUpdateTime == null &&
      enableIntervalCheck == null &&
      intervalHours == null &&
      enableDailyTimeCheck == null &&
      dailyCheckHour == null &&
      dailyCheckMinute == null &&
      catchUpReminderEnabled == null &&
      catchUpMinUnreadChapters == null;

  TopicFollowTopicRule copyWith({
    Object? detectChapters = _topicScopeUnset,
    Object? detectPages = _topicScopeUnset,
    Object? detectUpdateTime = _topicScopeUnset,
    Object? enableIntervalCheck = _topicScopeUnset,
    Object? intervalHours = _topicScopeUnset,
    Object? enableDailyTimeCheck = _topicScopeUnset,
    Object? dailyCheckHour = _topicScopeUnset,
    Object? dailyCheckMinute = _topicScopeUnset,
    Object? catchUpReminderEnabled = _topicScopeUnset,
    Object? catchUpMinUnreadChapters = _topicScopeUnset,
  }) => TopicFollowTopicRule(
    detectChapters: identical(detectChapters, _topicScopeUnset)
        ? this.detectChapters
        : detectChapters as bool?,
    detectPages: identical(detectPages, _topicScopeUnset)
        ? this.detectPages
        : detectPages as bool?,
    detectUpdateTime: identical(detectUpdateTime, _topicScopeUnset)
        ? this.detectUpdateTime
        : detectUpdateTime as bool?,
    enableIntervalCheck: identical(enableIntervalCheck, _topicScopeUnset)
        ? this.enableIntervalCheck
        : enableIntervalCheck as bool?,
    intervalHours: identical(intervalHours, _topicScopeUnset)
        ? this.intervalHours
        : (intervalHours as num?)?.toInt().clamp(1, 720),
    enableDailyTimeCheck: identical(enableDailyTimeCheck, _topicScopeUnset)
        ? this.enableDailyTimeCheck
        : enableDailyTimeCheck as bool?,
    dailyCheckHour: identical(dailyCheckHour, _topicScopeUnset)
        ? this.dailyCheckHour
        : (dailyCheckHour as num?)?.toInt().clamp(0, 23),
    dailyCheckMinute: identical(dailyCheckMinute, _topicScopeUnset)
        ? this.dailyCheckMinute
        : (dailyCheckMinute as num?)?.toInt().clamp(0, 59),
    catchUpReminderEnabled: identical(catchUpReminderEnabled, _topicScopeUnset)
        ? this.catchUpReminderEnabled
        : catchUpReminderEnabled as bool?,
    catchUpMinUnreadChapters:
        identical(catchUpMinUnreadChapters, _topicScopeUnset)
        ? this.catchUpMinUnreadChapters
        : (catchUpMinUnreadChapters as num?)?.toInt().clamp(1, 200),
  );

  Map<String, dynamic> toJson() => {
    if (detectChapters != null) 'detectChapters': detectChapters,
    if (detectPages != null) 'detectPages': detectPages,
    if (detectUpdateTime != null) 'detectUpdateTime': detectUpdateTime,
    if (enableIntervalCheck != null) 'enableIntervalCheck': enableIntervalCheck,
    if (intervalHours != null) 'intervalHours': intervalHours!.clamp(1, 720),
    if (enableDailyTimeCheck != null)
      'enableDailyTimeCheck': enableDailyTimeCheck,
    if (dailyCheckHour != null) 'dailyCheckHour': dailyCheckHour!.clamp(0, 23),
    if (dailyCheckMinute != null)
      'dailyCheckMinute': dailyCheckMinute!.clamp(0, 59),
    if (catchUpReminderEnabled != null)
      'catchUpReminderEnabled': catchUpReminderEnabled,
    if (catchUpMinUnreadChapters != null)
      'catchUpMinUnreadChapters': catchUpMinUnreadChapters!.clamp(1, 200),
  };

  static TopicFollowTopicRule fromJson(dynamic raw) {
    if (raw is! Map) return const TopicFollowTopicRule();
    bool? b(String k) => raw[k] is bool ? raw[k] as bool : null;
    int? i(String k, int lo, int hi) =>
        raw[k] is num ? (raw[k] as num).toInt().clamp(lo, hi) : null;
    return TopicFollowTopicRule(
      detectChapters: b('detectChapters'),
      detectPages: b('detectPages'),
      detectUpdateTime: b('detectUpdateTime'),
      enableIntervalCheck: b('enableIntervalCheck'),
      intervalHours: i('intervalHours', 1, 720),
      enableDailyTimeCheck: b('enableDailyTimeCheck'),
      dailyCheckHour: i('dailyCheckHour', 0, 23),
      dailyCheckMinute: i('dailyCheckMinute', 0, 59),
      catchUpReminderEnabled: b('catchUpReminderEnabled'),
      catchUpMinUnreadChapters: i('catchUpMinUnreadChapters', 1, 200),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TopicFollowTopicRule &&
      detectChapters == other.detectChapters &&
      detectPages == other.detectPages &&
      detectUpdateTime == other.detectUpdateTime &&
      enableIntervalCheck == other.enableIntervalCheck &&
      intervalHours == other.intervalHours &&
      enableDailyTimeCheck == other.enableDailyTimeCheck &&
      dailyCheckHour == other.dailyCheckHour &&
      dailyCheckMinute == other.dailyCheckMinute &&
      catchUpReminderEnabled == other.catchUpReminderEnabled &&
      catchUpMinUnreadChapters == other.catchUpMinUnreadChapters;

  @override
  int get hashCode => Object.hash(
    detectChapters,
    detectPages,
    detectUpdateTime,
    enableIntervalCheck,
    intervalHours,
    enableDailyTimeCheck,
    dailyCheckHour,
    dailyCheckMinute,
    catchUpReminderEnabled,
    catchUpMinUnreadChapters,
  );
}

enum TopicFollowScheduleType {
  interval,
  weekly,
  monthly;

  static TopicFollowScheduleType fromString(dynamic raw) =>
      TopicFollowScheduleType.values.firstWhere(
        (e) => e.name == raw,
        orElse: () => TopicFollowScheduleType.interval,
      );
  String toValue() => name;
}

/// Per-work follow rule override (Phase 11-3 / 16-2b).
/// Every field is nullable; null inherits topic/source/global config.
class TopicFollowWorkRule {
  final bool? detectChapters;
  final bool? detectPages;
  final bool? detectUpdateTime;
  final int? workCooldownHours;
  final int? catchUpMinUnread;
  final TopicFollowHeroMode? updateHeroMode;
  final TopicFollowHeroMode? catchUpHeroMode;
  final TopicFollowScheduleType? scheduleType;
  final List<int>? scheduleWeekdays;
  final int? scheduleMonthDay;
  final int? scheduleCheckHour;
  final List<String>? ignoredChapterGroups;
  final bool? staleReminderEnabled;
  final int? staleReminderDays;
  final int? staleSnoozeUntilMs;

  const TopicFollowWorkRule({
    this.detectChapters,
    this.detectPages,
    this.detectUpdateTime,
    this.workCooldownHours,
    this.catchUpMinUnread,
    this.updateHeroMode,
    this.catchUpHeroMode,
    this.scheduleType,
    this.scheduleWeekdays,
    this.scheduleMonthDay,
    this.scheduleCheckHour,
    this.ignoredChapterGroups,
    this.staleReminderEnabled,
    this.staleReminderDays,
    this.staleSnoozeUntilMs,
  });

  static List<int>? _cleanWeekdays(dynamic raw) {
    if (raw is! List) return null;
    final set = <int>{};
    for (final e in raw) {
      if (e is num) {
        final v = e.toInt();
        if (v >= 1 && v <= 7) set.add(v);
      }
    }
    if (set.isEmpty) return null;
    final out = set.toList()..sort();
    return out;
  }

  static List<String>? _cleanGroups(dynamic raw) {
    if (raw is! List) return null;
    final seen = <String>{};
    final out = <String>[];
    for (final e in raw) {
      final s = '$e'.trim();
      if (s.isNotEmpty && seen.add(s)) out.add(s);
    }
    return out.isEmpty ? null : out;
  }

  bool get isEmpty =>
      detectChapters == null &&
      detectPages == null &&
      detectUpdateTime == null &&
      workCooldownHours == null &&
      catchUpMinUnread == null &&
      updateHeroMode == null &&
      catchUpHeroMode == null &&
      scheduleType == null &&
      (scheduleWeekdays == null || scheduleWeekdays!.isEmpty) &&
      scheduleMonthDay == null &&
      scheduleCheckHour == null &&
      (ignoredChapterGroups == null || ignoredChapterGroups!.isEmpty) &&
      staleReminderEnabled == null &&
      staleReminderDays == null &&
      staleSnoozeUntilMs == null;

  TopicFollowWorkRule copyWith({
    Object? detectChapters = _topicScopeUnset,
    Object? detectPages = _topicScopeUnset,
    Object? detectUpdateTime = _topicScopeUnset,
    Object? workCooldownHours = _topicScopeUnset,
    Object? catchUpMinUnread = _topicScopeUnset,
    Object? updateHeroMode = _topicScopeUnset,
    Object? catchUpHeroMode = _topicScopeUnset,
    Object? scheduleType = _topicScopeUnset,
    Object? scheduleWeekdays = _topicScopeUnset,
    Object? scheduleMonthDay = _topicScopeUnset,
    Object? scheduleCheckHour = _topicScopeUnset,
    Object? ignoredChapterGroups = _topicScopeUnset,
    Object? staleReminderEnabled = _topicScopeUnset,
    Object? staleReminderDays = _topicScopeUnset,
    Object? staleSnoozeUntilMs = _topicScopeUnset,
  }) => TopicFollowWorkRule(
    detectChapters: identical(detectChapters, _topicScopeUnset)
        ? this.detectChapters
        : detectChapters as bool?,
    detectPages: identical(detectPages, _topicScopeUnset)
        ? this.detectPages
        : detectPages as bool?,
    detectUpdateTime: identical(detectUpdateTime, _topicScopeUnset)
        ? this.detectUpdateTime
        : detectUpdateTime as bool?,
    workCooldownHours: identical(workCooldownHours, _topicScopeUnset)
        ? this.workCooldownHours
        : (workCooldownHours as num?)?.toInt().clamp(1, 8760),
    catchUpMinUnread: identical(catchUpMinUnread, _topicScopeUnset)
        ? this.catchUpMinUnread
        : (catchUpMinUnread as num?)?.toInt().clamp(1, 200),
    updateHeroMode: identical(updateHeroMode, _topicScopeUnset)
        ? this.updateHeroMode
        : updateHeroMode as TopicFollowHeroMode?,
    catchUpHeroMode: identical(catchUpHeroMode, _topicScopeUnset)
        ? this.catchUpHeroMode
        : catchUpHeroMode as TopicFollowHeroMode?,
    scheduleType: identical(scheduleType, _topicScopeUnset)
        ? this.scheduleType
        : scheduleType as TopicFollowScheduleType?,
    scheduleWeekdays: identical(scheduleWeekdays, _topicScopeUnset)
        ? this.scheduleWeekdays
        : _cleanWeekdays(scheduleWeekdays),
    scheduleMonthDay: identical(scheduleMonthDay, _topicScopeUnset)
        ? this.scheduleMonthDay
        : (scheduleMonthDay as num?)?.toInt().clamp(1, 31),
    scheduleCheckHour: identical(scheduleCheckHour, _topicScopeUnset)
        ? this.scheduleCheckHour
        : (scheduleCheckHour as num?)?.toInt().clamp(0, 23),
    ignoredChapterGroups: identical(ignoredChapterGroups, _topicScopeUnset)
        ? this.ignoredChapterGroups
        : _cleanGroups(ignoredChapterGroups),
    staleReminderEnabled: identical(staleReminderEnabled, _topicScopeUnset)
        ? this.staleReminderEnabled
        : staleReminderEnabled as bool?,
    staleReminderDays: identical(staleReminderDays, _topicScopeUnset)
        ? this.staleReminderDays
        : (staleReminderDays as num?)?.toInt().clamp(1, 365),
    staleSnoozeUntilMs: identical(staleSnoozeUntilMs, _topicScopeUnset)
        ? this.staleSnoozeUntilMs
        : (staleSnoozeUntilMs as num?)?.toInt(),
  );

  Map<String, dynamic> toJson() {
    final days = _cleanWeekdays(scheduleWeekdays);
    final groups = _cleanGroups(ignoredChapterGroups);
    return {
      if (detectChapters != null) 'detectChapters': detectChapters,
      if (detectPages != null) 'detectPages': detectPages,
      if (detectUpdateTime != null) 'detectUpdateTime': detectUpdateTime,
      if (workCooldownHours != null)
        'workCooldownHours': workCooldownHours!.clamp(1, 8760),
      if (catchUpMinUnread != null)
        'catchUpMinUnread': catchUpMinUnread!.clamp(1, 200),
      if (updateHeroMode != null) 'updateHeroMode': updateHeroMode!.toValue(),
      if (catchUpHeroMode != null)
        'catchUpHeroMode': catchUpHeroMode!.toValue(),
      if (scheduleType != null) 'scheduleType': scheduleType!.toValue(),
      if (days != null) 'scheduleWeekdays': days,
      if (scheduleMonthDay != null)
        'scheduleMonthDay': scheduleMonthDay!.clamp(1, 31),
      if (scheduleCheckHour != null)
        'scheduleCheckHour': scheduleCheckHour!.clamp(0, 23),
      if (groups != null) 'ignoredChapterGroups': groups,
      if (staleReminderEnabled != null)
        'staleReminderEnabled': staleReminderEnabled,
      if (staleReminderDays != null)
        'staleReminderDays': staleReminderDays!.clamp(1, 365),
      if (staleSnoozeUntilMs != null && staleSnoozeUntilMs! > 0)
        'staleSnoozeUntilMs': staleSnoozeUntilMs,
    };
  }

  static TopicFollowHeroMode? _parseMode(dynamic raw) {
    if (raw is! String) return null;
    for (final m in TopicFollowHeroMode.values) {
      if (m.name == raw || m.toValue() == raw) return m;
    }
    return null;
  }

  static TopicFollowScheduleType? _parseScheduleType(dynamic raw) {
    if (raw is! String) return null;
    for (final t in TopicFollowScheduleType.values) {
      if (t.name == raw || t.toValue() == raw) return t;
    }
    return null;
  }

  static TopicFollowWorkRule fromJson(dynamic raw) {
    if (raw is! Map) return const TopicFollowWorkRule();
    bool? b(String k) => raw[k] is bool ? raw[k] as bool : null;
    int? i(String k, int lo, int hi) =>
        raw[k] is num ? (raw[k] as num).toInt().clamp(lo, hi) : null;
    return TopicFollowWorkRule(
      detectChapters: b('detectChapters'),
      detectPages: b('detectPages'),
      detectUpdateTime: b('detectUpdateTime'),
      workCooldownHours: i('workCooldownHours', 1, 8760),
      catchUpMinUnread: i('catchUpMinUnread', 1, 200),
      updateHeroMode: _parseMode(raw['updateHeroMode']),
      catchUpHeroMode: _parseMode(raw['catchUpHeroMode']),
      scheduleType: _parseScheduleType(raw['scheduleType']),
      scheduleWeekdays: _cleanWeekdays(raw['scheduleWeekdays']),
      scheduleMonthDay: i('scheduleMonthDay', 1, 31),
      scheduleCheckHour: i('scheduleCheckHour', 0, 23),
      ignoredChapterGroups: _cleanGroups(raw['ignoredChapterGroups']),
      staleReminderEnabled: b('staleReminderEnabled'),
      staleReminderDays: i('staleReminderDays', 1, 365),
      staleSnoozeUntilMs: raw['staleSnoozeUntilMs'] is num &&
              (raw['staleSnoozeUntilMs'] as num).toInt() > 0
          ? (raw['staleSnoozeUntilMs'] as num).toInt()
          : null,
    );
  }

  static bool _intListEq(List<int>? a, List<int>? b) {
    final ca = _cleanWeekdays(a);
    final cb = _cleanWeekdays(b);
    if (ca == null || cb == null) return ca == cb;
    if (ca.length != cb.length) return false;
    for (var i = 0; i < ca.length; i++) {
      if (ca[i] != cb[i]) return false;
    }
    return true;
  }

  static bool _strListEq(List<String>? a, List<String>? b) {
    final ca = _cleanGroups(a);
    final cb = _cleanGroups(b);
    if (ca == null || cb == null) return ca == cb;
    if (ca.length != cb.length) return false;
    for (var i = 0; i < ca.length; i++) {
      if (ca[i] != cb[i]) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      other is TopicFollowWorkRule &&
      detectChapters == other.detectChapters &&
      detectPages == other.detectPages &&
      detectUpdateTime == other.detectUpdateTime &&
      workCooldownHours == other.workCooldownHours &&
      catchUpMinUnread == other.catchUpMinUnread &&
      updateHeroMode == other.updateHeroMode &&
      catchUpHeroMode == other.catchUpHeroMode &&
      scheduleType == other.scheduleType &&
      _intListEq(scheduleWeekdays, other.scheduleWeekdays) &&
      scheduleMonthDay == other.scheduleMonthDay &&
      scheduleCheckHour == other.scheduleCheckHour &&
      _strListEq(ignoredChapterGroups, other.ignoredChapterGroups) &&
      staleReminderEnabled == other.staleReminderEnabled &&
      staleReminderDays == other.staleReminderDays &&
      staleSnoozeUntilMs == other.staleSnoozeUntilMs;

  @override
  int get hashCode => Object.hash(
    detectChapters,
    detectPages,
    detectUpdateTime,
    workCooldownHours,
    catchUpMinUnread,
    updateHeroMode,
    catchUpHeroMode,
    scheduleType,
    Object.hashAll(_cleanWeekdays(scheduleWeekdays) ?? const <int>[]),
    scheduleMonthDay,
    scheduleCheckHour,
    Object.hashAll(_cleanGroups(ignoredChapterGroups) ?? const <String>[]),
    staleReminderEnabled,
    staleReminderDays,
    staleSnoozeUntilMs,
  );
}

/// Fully resolved follow policy: work rule > topic rule > source rule > global.
class EffectiveFollowPolicy {
  final bool enabled;
  final bool detectChapters;
  final bool detectPages;
  final bool detectUpdateTime;
  final bool enableIntervalCheck;
  final int intervalHours;
  final bool enableDailyTimeCheck;
  final int dailyCheckHour;
  final int dailyCheckMinute;
  final int workCooldownMinutes;
  final int requestDelayMs;
  final bool catchUpReminderEnabled;
  final int catchUpMinUnreadChapters;
  final TopicFollowScheduleType scheduleType;
  final List<int> scheduleWeekdays;
  final int? scheduleMonthDay;
  final int? scheduleCheckHour;
  final Set<String> ignoredChapterGroups;
  final bool staleReminderEnabled;
  final int staleReminderDays;
  final int? staleSnoozeUntilMs;

  const EffectiveFollowPolicy({
    this.enabled = true,
    this.detectChapters = true,
    this.detectPages = true,
    this.detectUpdateTime = true,
    this.enableIntervalCheck = true,
    this.intervalHours = 12,
    this.enableDailyTimeCheck = true,
    this.dailyCheckHour = 0,
    this.dailyCheckMinute = 0,
    this.workCooldownMinutes = 60,
    this.requestDelayMs = 0,
    this.catchUpReminderEnabled = false,
    this.catchUpMinUnreadChapters = 1,
    this.scheduleType = TopicFollowScheduleType.interval,
    this.scheduleWeekdays = const [],
    this.scheduleMonthDay,
    this.scheduleCheckHour,
    this.ignoredChapterGroups = const {},
    this.staleReminderEnabled = true,
    this.staleReminderDays = 14,
    this.staleSnoozeUntilMs,
  });

  static bool _intListEq(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _strSetEq(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  @override
  bool operator ==(Object other) =>
      other is EffectiveFollowPolicy &&
      enabled == other.enabled &&
      detectChapters == other.detectChapters &&
      detectPages == other.detectPages &&
      detectUpdateTime == other.detectUpdateTime &&
      enableIntervalCheck == other.enableIntervalCheck &&
      intervalHours == other.intervalHours &&
      enableDailyTimeCheck == other.enableDailyTimeCheck &&
      dailyCheckHour == other.dailyCheckHour &&
      dailyCheckMinute == other.dailyCheckMinute &&
      workCooldownMinutes == other.workCooldownMinutes &&
      requestDelayMs == other.requestDelayMs &&
      catchUpReminderEnabled == other.catchUpReminderEnabled &&
      catchUpMinUnreadChapters == other.catchUpMinUnreadChapters &&
      scheduleType == other.scheduleType &&
      _intListEq(scheduleWeekdays, other.scheduleWeekdays) &&
      scheduleMonthDay == other.scheduleMonthDay &&
      scheduleCheckHour == other.scheduleCheckHour &&
      _strSetEq(ignoredChapterGroups, other.ignoredChapterGroups) &&
      staleReminderEnabled == other.staleReminderEnabled &&
      staleReminderDays == other.staleReminderDays &&
      staleSnoozeUntilMs == other.staleSnoozeUntilMs;

  @override
  int get hashCode => Object.hashAll([
    enabled,
    detectChapters,
    detectPages,
    detectUpdateTime,
    enableIntervalCheck,
    intervalHours,
    enableDailyTimeCheck,
    dailyCheckHour,
    dailyCheckMinute,
    workCooldownMinutes,
    requestDelayMs,
    catchUpReminderEnabled,
    catchUpMinUnreadChapters,
    scheduleType,
    Object.hashAll(scheduleWeekdays),
    scheduleMonthDay,
    scheduleCheckHour,
    Object.hashAll(ignoredChapterGroups.toList()..sort()),
    staleReminderEnabled,
    staleReminderDays,
    staleSnoozeUntilMs,
  ]);
}

const allFollowedSmartTopicId = 'auto:smart:all-followed';

enum FollowHeroMultiMode {
  perComic,
  artMerged,
  byTopic;

  static FollowHeroMultiMode fromString(dynamic raw) =>
      FollowHeroMultiMode.values.firstWhere(
        (e) => e.name == raw,
        orElse: () => FollowHeroMultiMode.artMerged,
      );
  String toValue() => name;
}

enum TopicFollowHeroMode {
  takeover,
  integrate,
  badgeOnly,
  disabled;

  static TopicFollowHeroMode fromString(dynamic raw) =>
      TopicFollowHeroMode.values.firstWhere(
        (e) => e.name == raw,
        orElse: () => TopicFollowHeroMode.takeover,
      );
  String toValue() => name;
}

enum TopicFollowCatchUpFrequency {
  unlimited,
  perPeriod,
  random;

  static TopicFollowCatchUpFrequency fromString(dynamic raw) =>
      TopicFollowCatchUpFrequency.values.firstWhere(
        (e) => e.name == raw,
        orElse: () => TopicFollowCatchUpFrequency.perPeriod,
      );
  String toValue() => name;
}

enum TopicFollowReminderFrequency {
  unlimited,
  dailyLimit,
  everyNDays;

  static TopicFollowReminderFrequency fromString(dynamic raw) =>
      TopicFollowReminderFrequency.values.firstWhere(
        (e) => e.name == raw,
        orElse: () => TopicFollowReminderFrequency.unlimited,
      );
  String toValue() => name;
}

/// Follow-update configuration (Stage 8-FollowStore-1). Pure model;
/// scheduling/storage live in follow_update_scheduler/store.
class TopicFollowConfig {
  final List<String> followedTopicIds;
  final List<String> followedWorkKeys;
  final FollowHeroMultiMode homeHeroMultiMode;
  final Map<String, List<String>> excludedWorkKeysByTopicId;
  final Map<String, List<String>> includedWorkKeysByTopicId;
  final bool enableIntervalCheck;
  final int intervalHours;
  final bool enableDailyTimeCheck;
  final int dailyCheckHour;
  final int dailyCheckMinute;
  final bool checkOnHomeEnter;
  final bool checkOnTopicEnter;
  final int entryCooldownMinutes;
  final bool catchUpReminderEnabled;
  final int catchUpMinUnreadChapters;
  final bool homeHeroTakeover;
  final bool homeBadgeIndicator;
  final bool detectChapters;
  final bool detectPages;
  final bool detectUpdateTime;
  final int workCooldownMinutes;
  final int maxConcurrency;
  final int maxRetries;
  final int requestDelayMs;
  final bool homeHeroIncludeUpdates;
  final bool homeHeroIncludeCatchUp;
  final Map<String, TopicFollowSourceRule> sourceRulesByKey;
  final Map<String, TopicFollowTopicRule> topicRulesById;
  final Map<String, TopicFollowWorkRule> workRulesByKey;
  final TopicFollowHeroMode homeHeroMode;
  final TopicFollowReminderFrequency homeHeroReminderFrequency;
  final int homeHeroReminderMaxPerDay;
  final int homeHeroReminderIntervalDays;
  final bool homeHeroNewUpdateBypassesCooldown;
  final TopicFollowHeroMode? catchUpHeroMode;
  final TopicFollowCatchUpFrequency catchUpReminderFrequency;
  final int catchUpReminderPeriodDays;
  final int catchUpReminderMaxPerPeriod;
  final int catchUpRandomChancePercent;
  final List<String> networkCheckDisabledWorkKeys;
  final TopicHubCardStyle workspaceWorkStyle;
  final TopicHubCardStyle workspaceTopicStyle;
  final TopicHubGroupingMode workspaceGroupingMode;
  final bool workspaceShowSnapshotDiff;
  final bool workspaceShowLastProgress;
  final bool staleReminderEnabled;
  final int staleReminderDays;
  final bool navBadgeIncludeStale;
  final bool navBadgeOnlyOutsideHome;

  static TopicHubCardStyle sanitizeWorkspaceWorkStyle(Object? raw) {
    final s = raw is TopicHubCardStyle
        ? raw
        : TopicHubCardStyle.values.firstWhere(
            (e) => e.name == raw,
            orElse: () => TopicHubCardStyle.auto,
          );
    return switch (s) {
      TopicHubCardStyle.auto ||
      TopicHubCardStyle.grid ||
      TopicHubCardStyle.detailedList ||
      TopicHubCardStyle.compactList ||
      TopicHubCardStyle.timeline => s,
      _ => TopicHubCardStyle.auto,
    };
  }

  static TopicHubCardStyle sanitizeWorkspaceTopicStyle(Object? raw) {
    final s = raw is TopicHubCardStyle
        ? raw
        : TopicHubCardStyle.values.firstWhere(
            (e) => e.name == raw,
            orElse: () => TopicHubCardStyle.auto,
          );
    return switch (s) {
      TopicHubCardStyle.auto ||
      TopicHubCardStyle.grid ||
      TopicHubCardStyle.magazineSlanted ||
      TopicHubCardStyle.detailedList ||
      TopicHubCardStyle.compactList => s,
      _ => TopicHubCardStyle.auto,
    };
  }

  static TopicHubGroupingMode sanitizeWorkspaceGroupingMode(Object? raw) {
    final m = raw is TopicHubGroupingMode
        ? raw
        : TopicHubGroupingMode.fromString(raw);
    return m == TopicHubGroupingMode.none
        ? TopicHubGroupingMode.none
        : TopicHubGroupingMode.smart;
  }

  const TopicFollowConfig({
    this.followedTopicIds = const [],
    this.followedWorkKeys = const [],
    this.homeHeroMultiMode = FollowHeroMultiMode.artMerged,
    this.excludedWorkKeysByTopicId = const {},
    this.includedWorkKeysByTopicId = const {},
    this.enableIntervalCheck = true,
    this.intervalHours = 12,
    this.enableDailyTimeCheck = true,
    this.dailyCheckHour = 0,
    this.dailyCheckMinute = 0,
    this.checkOnHomeEnter = true,
    this.checkOnTopicEnter = true,
    this.entryCooldownMinutes = 30,
    this.catchUpReminderEnabled = false,
    this.catchUpMinUnreadChapters = 1,
    this.homeHeroTakeover = true,
    this.homeBadgeIndicator = true,
    this.detectChapters = true,
    this.detectPages = true,
    this.detectUpdateTime = true,
    this.workCooldownMinutes = 60,
    this.maxConcurrency = 3,
    this.maxRetries = 2,
    this.requestDelayMs = 0,
    this.homeHeroIncludeUpdates = true,
    this.homeHeroIncludeCatchUp = false,
    this.sourceRulesByKey = const {},
    this.topicRulesById = const {},
    this.workRulesByKey = const {},
    this.homeHeroMode = TopicFollowHeroMode.takeover,
    this.homeHeroReminderFrequency = TopicFollowReminderFrequency.unlimited,
    this.homeHeroReminderMaxPerDay = 2,
    this.homeHeroReminderIntervalDays = 3,
    this.homeHeroNewUpdateBypassesCooldown = true,
    this.catchUpHeroMode,
    this.catchUpReminderFrequency = TopicFollowCatchUpFrequency.perPeriod,
    this.catchUpReminderPeriodDays = 1,
    this.catchUpReminderMaxPerPeriod = 1,
    this.catchUpRandomChancePercent = 30,
    this.networkCheckDisabledWorkKeys = const [],
    this.workspaceWorkStyle = TopicHubCardStyle.auto,
    this.workspaceTopicStyle = TopicHubCardStyle.auto,
    this.workspaceGroupingMode = TopicHubGroupingMode.smart,
    this.workspaceShowSnapshotDiff = true,
    this.workspaceShowLastProgress = true,
    this.staleReminderEnabled = true,
    this.staleReminderDays = 14,
    this.navBadgeIncludeStale = true,
    this.navBadgeOnlyOutsideHome = true,
  });

  /// Legacy compat: homeHeroTakeover=false (old archives /
  /// old callers) always means badge-only.
  TopicFollowHeroMode get effectiveHeroMode {
    if (homeHeroMode == TopicFollowHeroMode.disabled) {
      return TopicFollowHeroMode.disabled;
    }
    return (!homeHeroTakeover || homeHeroMode == TopicFollowHeroMode.badgeOnly)
        ? TopicFollowHeroMode.badgeOnly
        : homeHeroMode;
  }

  TopicFollowHeroMode get effectiveCatchUpHeroMode {
    if (catchUpHeroMode != null) return catchUpHeroMode!;
    if (!catchUpReminderEnabled || !homeHeroIncludeCatchUp) {
      return TopicFollowHeroMode.disabled;
    }
    return effectiveHeroMode;
  }

  bool get hasAnyFollowTargets =>
      followedTopicIds.isNotEmpty || followedWorkKeys.isNotEmpty;

  static List<String> _cleanList(Iterable<dynamic> raw) {
    final seen = <String>{};
    return [
      for (final e in raw)
        if ('$e'.trim().isNotEmpty && seen.add('$e'.trim())) '$e'.trim(),
    ];
  }

  static Map<String, List<String>> _cleanMap(dynamic raw) {
    if (raw is! Map) return const {};
    final out = <String, List<String>>{};
    for (final e in raw.entries) {
      final k = '${e.key}'.trim();
      if (k.isEmpty || e.value is! List) continue;
      final v = _cleanList(e.value as List);
      if (v.isNotEmpty) out[k] = v;
    }
    return out;
  }

  static Map<String, TopicFollowSourceRule> _cleanSourceRules(dynamic raw) {
    if (raw is! Map) return const {};
    final out = <String, TopicFollowSourceRule>{};
    for (final e in raw.entries) {
      final k = '${e.key}'.trim();
      if (k.isEmpty) continue;
      final v = e.value is TopicFollowSourceRule
          ? e.value as TopicFollowSourceRule
          : TopicFollowSourceRule.fromJson(e.value);
      if (!v.isEmpty) out[k] = v;
    }
    return out;
  }

  static Map<String, TopicFollowTopicRule> _cleanTopicRules(dynamic raw) {
    if (raw is! Map) return const {};
    final out = <String, TopicFollowTopicRule>{};
    for (final e in raw.entries) {
      final k = '${e.key}'.trim();
      if (k.isEmpty) continue;
      final v = e.value is TopicFollowTopicRule
          ? e.value as TopicFollowTopicRule
          : TopicFollowTopicRule.fromJson(e.value);
      if (!v.isEmpty) out[k] = v;
    }
    return out;
  }

  static Map<String, TopicFollowWorkRule> _cleanWorkRules(dynamic raw) {
    if (raw is! Map) return const {};
    final out = <String, TopicFollowWorkRule>{};
    for (final e in raw.entries) {
      final k = '${e.key}'.trim();
      if (k.isEmpty) continue;
      final v = e.value is TopicFollowWorkRule
          ? e.value as TopicFollowWorkRule
          : TopicFollowWorkRule.fromJson(e.value);
      if (!v.isEmpty) out[k] = v;
    }
    return out;
  }

  TopicFollowConfig copyWith({
    List<String>? followedTopicIds,
    List<String>? followedWorkKeys,
    FollowHeroMultiMode? homeHeroMultiMode,
    Map<String, List<String>>? excludedWorkKeysByTopicId,
    Map<String, List<String>>? includedWorkKeysByTopicId,
    bool? enableIntervalCheck,
    int? intervalHours,
    bool? enableDailyTimeCheck,
    int? dailyCheckHour,
    int? dailyCheckMinute,
    bool? checkOnHomeEnter,
    bool? checkOnTopicEnter,
    int? entryCooldownMinutes,
    bool? catchUpReminderEnabled,
    int? catchUpMinUnreadChapters,
    bool? homeHeroTakeover,
    bool? homeBadgeIndicator,
    bool? detectChapters,
    bool? detectPages,
    bool? detectUpdateTime,
    int? workCooldownMinutes,
    int? maxConcurrency,
    int? maxRetries,
    int? requestDelayMs,
    bool? homeHeroIncludeUpdates,
    bool? homeHeroIncludeCatchUp,
    Map<String, TopicFollowSourceRule>? sourceRulesByKey,
    Map<String, TopicFollowTopicRule>? topicRulesById,
    Map<String, TopicFollowWorkRule>? workRulesByKey,
    TopicFollowHeroMode? homeHeroMode,
    TopicFollowReminderFrequency? homeHeroReminderFrequency,
    int? homeHeroReminderMaxPerDay,
    int? homeHeroReminderIntervalDays,
    bool? homeHeroNewUpdateBypassesCooldown,
    Object? catchUpHeroMode = _topicScopeUnset,
    TopicFollowCatchUpFrequency? catchUpReminderFrequency,
    int? catchUpReminderPeriodDays,
    int? catchUpReminderMaxPerPeriod,
    int? catchUpRandomChancePercent,
    List<String>? networkCheckDisabledWorkKeys,
    TopicHubCardStyle? workspaceWorkStyle,
    TopicHubCardStyle? workspaceTopicStyle,
    TopicHubGroupingMode? workspaceGroupingMode,
    bool? workspaceShowSnapshotDiff,
    bool? workspaceShowLastProgress,
    bool? staleReminderEnabled,
    int? staleReminderDays,
    bool? navBadgeIncludeStale,
    bool? navBadgeOnlyOutsideHome,
  }) {
    var mode = homeHeroMode ?? this.homeHeroMode;
    var takeover = homeHeroTakeover ?? this.homeHeroTakeover;
    if (homeHeroMode != null && homeHeroTakeover == null) {
      takeover =
          mode != TopicFollowHeroMode.badgeOnly &&
          mode != TopicFollowHeroMode.disabled;
    } else if (homeHeroTakeover != null && homeHeroMode == null) {
      if (!takeover) {
        if (mode != TopicFollowHeroMode.disabled) {
          mode = TopicFollowHeroMode.badgeOnly;
        }
      } else if (effectiveHeroMode == TopicFollowHeroMode.badgeOnly ||
          effectiveHeroMode == TopicFollowHeroMode.disabled) {
        mode = TopicFollowHeroMode.takeover;
      }
    }
    var nextCatchUpHeroMode = identical(catchUpHeroMode, _topicScopeUnset)
        ? this.catchUpHeroMode
        : catchUpHeroMode as TopicFollowHeroMode?;
    if (homeHeroIncludeCatchUp != null &&
        identical(catchUpHeroMode, _topicScopeUnset) &&
        this.catchUpHeroMode != null) {
      if (!homeHeroIncludeCatchUp &&
          (this.catchUpHeroMode == TopicFollowHeroMode.takeover ||
              this.catchUpHeroMode == TopicFollowHeroMode.integrate)) {
        nextCatchUpHeroMode = TopicFollowHeroMode.badgeOnly;
      } else if (homeHeroIncludeCatchUp &&
          (this.catchUpHeroMode == TopicFollowHeroMode.badgeOnly ||
              this.catchUpHeroMode == TopicFollowHeroMode.disabled)) {
        nextCatchUpHeroMode = TopicFollowHeroMode.takeover;
      }
    }
    return TopicFollowConfig(
      followedTopicIds: _cleanList(followedTopicIds ?? this.followedTopicIds),
      followedWorkKeys: _cleanList(followedWorkKeys ?? this.followedWorkKeys),
      homeHeroMultiMode: homeHeroMultiMode ?? this.homeHeroMultiMode,
      excludedWorkKeysByTopicId: _cleanMap(
        excludedWorkKeysByTopicId ?? this.excludedWorkKeysByTopicId,
      ),
      includedWorkKeysByTopicId: _cleanMap(
        includedWorkKeysByTopicId ?? this.includedWorkKeysByTopicId,
      ),
      enableIntervalCheck: enableIntervalCheck ?? this.enableIntervalCheck,
      intervalHours: (intervalHours ?? this.intervalHours).clamp(1, 720),
      enableDailyTimeCheck: enableDailyTimeCheck ?? this.enableDailyTimeCheck,
      dailyCheckHour: (dailyCheckHour ?? this.dailyCheckHour).clamp(0, 23),
      dailyCheckMinute: (dailyCheckMinute ?? this.dailyCheckMinute).clamp(
        0,
        59,
      ),
      checkOnHomeEnter: checkOnHomeEnter ?? this.checkOnHomeEnter,
      checkOnTopicEnter: checkOnTopicEnter ?? this.checkOnTopicEnter,
      entryCooldownMinutes: (entryCooldownMinutes ?? this.entryCooldownMinutes)
          .clamp(0, 1440),
      catchUpReminderEnabled:
          catchUpReminderEnabled ?? this.catchUpReminderEnabled,
      catchUpMinUnreadChapters:
          (catchUpMinUnreadChapters ?? this.catchUpMinUnreadChapters).clamp(
            1,
            200,
          ),
      homeHeroTakeover: takeover,
      homeBadgeIndicator: homeBadgeIndicator ?? this.homeBadgeIndicator,
      detectChapters: detectChapters ?? this.detectChapters,
      detectPages: detectPages ?? this.detectPages,
      detectUpdateTime: detectUpdateTime ?? this.detectUpdateTime,
      workCooldownMinutes: (workCooldownMinutes ?? this.workCooldownMinutes)
          .clamp(0, 10080),
      maxConcurrency: (maxConcurrency ?? this.maxConcurrency).clamp(1, 5),
      maxRetries: (maxRetries ?? this.maxRetries).clamp(0, 5),
      requestDelayMs: (requestDelayMs ?? this.requestDelayMs).clamp(0, 10000),
      homeHeroIncludeUpdates:
          homeHeroIncludeUpdates ?? this.homeHeroIncludeUpdates,
      homeHeroIncludeCatchUp:
          homeHeroIncludeCatchUp ?? this.homeHeroIncludeCatchUp,
      sourceRulesByKey: _cleanSourceRules(
        sourceRulesByKey ?? this.sourceRulesByKey,
      ),
      topicRulesById: _cleanTopicRules(topicRulesById ?? this.topicRulesById),
      workRulesByKey: _cleanWorkRules(workRulesByKey ?? this.workRulesByKey),
      homeHeroMode: mode,
      homeHeroReminderFrequency:
          homeHeroReminderFrequency ?? this.homeHeroReminderFrequency,
      homeHeroReminderMaxPerDay:
          (homeHeroReminderMaxPerDay ?? this.homeHeroReminderMaxPerDay).clamp(
            1,
            20,
          ),
      homeHeroReminderIntervalDays:
          (homeHeroReminderIntervalDays ?? this.homeHeroReminderIntervalDays)
              .clamp(1, 60),
      homeHeroNewUpdateBypassesCooldown:
          homeHeroNewUpdateBypassesCooldown ??
          this.homeHeroNewUpdateBypassesCooldown,
      catchUpHeroMode: nextCatchUpHeroMode,
      catchUpReminderFrequency:
          catchUpReminderFrequency ?? this.catchUpReminderFrequency,
      catchUpReminderPeriodDays:
          (catchUpReminderPeriodDays ?? this.catchUpReminderPeriodDays).clamp(
            1,
            60,
          ),
      catchUpReminderMaxPerPeriod:
          (catchUpReminderMaxPerPeriod ?? this.catchUpReminderMaxPerPeriod)
              .clamp(1, 20),
      catchUpRandomChancePercent:
          (catchUpRandomChancePercent ?? this.catchUpRandomChancePercent).clamp(
            5,
            100,
          ),
      networkCheckDisabledWorkKeys: _cleanList(
        networkCheckDisabledWorkKeys ?? this.networkCheckDisabledWorkKeys,
      ),
      workspaceWorkStyle: sanitizeWorkspaceWorkStyle(
        workspaceWorkStyle ?? this.workspaceWorkStyle,
      ),
      workspaceTopicStyle: sanitizeWorkspaceTopicStyle(
        workspaceTopicStyle ?? this.workspaceTopicStyle,
      ),
      workspaceGroupingMode: sanitizeWorkspaceGroupingMode(
        workspaceGroupingMode ?? this.workspaceGroupingMode,
      ),
      workspaceShowSnapshotDiff:
          workspaceShowSnapshotDiff ?? this.workspaceShowSnapshotDiff,
      workspaceShowLastProgress:
          workspaceShowLastProgress ?? this.workspaceShowLastProgress,
      staleReminderEnabled: staleReminderEnabled ?? this.staleReminderEnabled,
      staleReminderDays: (staleReminderDays ?? this.staleReminderDays).clamp(
        1,
        365,
      ),
      navBadgeIncludeStale: navBadgeIncludeStale ?? this.navBadgeIncludeStale,
      navBadgeOnlyOutsideHome:
          navBadgeOnlyOutsideHome ?? this.navBadgeOnlyOutsideHome,
    );
  }

  Map<String, dynamic> toJson() => {
    'followedTopicIds': _cleanList(followedTopicIds),
    if (_cleanList(followedWorkKeys).isNotEmpty)
      'followedWorkKeys': _cleanList(followedWorkKeys),
    'homeHeroMultiMode': homeHeroMultiMode.toValue(),
    'excludedWorkKeysByTopicId': _cleanMap(excludedWorkKeysByTopicId),
    'includedWorkKeysByTopicId': _cleanMap(includedWorkKeysByTopicId),
    'enableIntervalCheck': enableIntervalCheck,
    'intervalHours': intervalHours.clamp(1, 720),
    'enableDailyTimeCheck': enableDailyTimeCheck,
    'dailyCheckHour': dailyCheckHour.clamp(0, 23),
    'dailyCheckMinute': dailyCheckMinute.clamp(0, 59),
    'checkOnHomeEnter': checkOnHomeEnter,
    'checkOnTopicEnter': checkOnTopicEnter,
    'entryCooldownMinutes': entryCooldownMinutes.clamp(0, 1440),
    'catchUpReminderEnabled': catchUpReminderEnabled,
    'catchUpMinUnreadChapters': catchUpMinUnreadChapters.clamp(1, 200),
    'homeHeroTakeover': homeHeroTakeover,
    'homeBadgeIndicator': homeBadgeIndicator,
    'detectChapters': detectChapters,
    'detectPages': detectPages,
    'detectUpdateTime': detectUpdateTime,
    'workCooldownMinutes': workCooldownMinutes.clamp(0, 10080),
    'maxConcurrency': maxConcurrency.clamp(1, 5),
    'maxRetries': maxRetries.clamp(0, 5),
    'requestDelayMs': requestDelayMs.clamp(0, 10000),
    'homeHeroIncludeUpdates': homeHeroIncludeUpdates,
    'homeHeroIncludeCatchUp': homeHeroIncludeCatchUp,
    'sourceRulesByKey': {
      for (final e in _cleanSourceRules(sourceRulesByKey).entries)
        e.key: e.value.toJson(),
    },
    'topicRulesById': {
      for (final e in _cleanTopicRules(topicRulesById).entries)
        e.key: e.value.toJson(),
    },
    if (_cleanWorkRules(workRulesByKey).isNotEmpty)
      'workRulesByKey': {
        for (final e in _cleanWorkRules(workRulesByKey).entries)
          e.key: e.value.toJson(),
      },
    'homeHeroMode': effectiveHeroMode.toValue(),
    'homeHeroReminderFrequency': homeHeroReminderFrequency.toValue(),
    'homeHeroReminderMaxPerDay': homeHeroReminderMaxPerDay.clamp(1, 20),
    'homeHeroReminderIntervalDays': homeHeroReminderIntervalDays.clamp(1, 60),
    'homeHeroNewUpdateBypassesCooldown': homeHeroNewUpdateBypassesCooldown,
    if (catchUpHeroMode != null) 'catchUpHeroMode': catchUpHeroMode!.toValue(),
    'catchUpReminderFrequency': catchUpReminderFrequency.toValue(),
    'catchUpReminderPeriodDays': catchUpReminderPeriodDays.clamp(1, 60),
    'catchUpReminderMaxPerPeriod': catchUpReminderMaxPerPeriod.clamp(1, 20),
    'catchUpRandomChancePercent': catchUpRandomChancePercent.clamp(5, 100),
    if (_cleanList(networkCheckDisabledWorkKeys).isNotEmpty)
      'networkCheckDisabledWorkKeys': _cleanList(networkCheckDisabledWorkKeys),
    'workspaceWorkStyle': sanitizeWorkspaceWorkStyle(workspaceWorkStyle).name,
    'workspaceTopicStyle': sanitizeWorkspaceTopicStyle(
      workspaceTopicStyle,
    ).name,
    'workspaceGroupingMode': sanitizeWorkspaceGroupingMode(
      workspaceGroupingMode,
    ).name,
    'workspaceShowSnapshotDiff': workspaceShowSnapshotDiff,
    'workspaceShowLastProgress': workspaceShowLastProgress,
    'staleReminderEnabled': staleReminderEnabled,
    'staleReminderDays': staleReminderDays.clamp(1, 365),
    'navBadgeIncludeStale': navBadgeIncludeStale,
    'navBadgeOnlyOutsideHome': navBadgeOnlyOutsideHome,
  };

  static TopicFollowConfig fromJson(dynamic raw) {
    if (raw is! Map) return const TopicFollowConfig();
    int intOr(dynamic v, int d, int lo, int hi) =>
        v is num ? v.toInt().clamp(lo, hi) : d;
    final heroMode = raw.containsKey('homeHeroMode')
        ? TopicFollowHeroMode.fromString(raw['homeHeroMode'])
        : (raw['homeHeroTakeover'] == false
              ? TopicFollowHeroMode.badgeOnly
              : TopicFollowHeroMode.takeover);
    return TopicFollowConfig(
      followedTopicIds: raw['followedTopicIds'] is List
          ? _cleanList(raw['followedTopicIds'] as List)
          : const [],
      followedWorkKeys: raw['followedWorkKeys'] is List
          ? _cleanList(raw['followedWorkKeys'] as List)
          : const [],
      homeHeroMultiMode: FollowHeroMultiMode.fromString(
        raw['homeHeroMultiMode'],
      ),
      excludedWorkKeysByTopicId: _cleanMap(raw['excludedWorkKeysByTopicId']),
      includedWorkKeysByTopicId: _cleanMap(raw['includedWorkKeysByTopicId']),
      enableIntervalCheck: raw['enableIntervalCheck'] != false,
      intervalHours: intOr(raw['intervalHours'], 12, 1, 720),
      enableDailyTimeCheck: raw['enableDailyTimeCheck'] != false,
      dailyCheckHour: intOr(raw['dailyCheckHour'], 0, 0, 23),
      dailyCheckMinute: intOr(raw['dailyCheckMinute'], 0, 0, 59),
      checkOnHomeEnter: raw['checkOnHomeEnter'] != false,
      checkOnTopicEnter: raw['checkOnTopicEnter'] != false,
      entryCooldownMinutes: intOr(raw['entryCooldownMinutes'], 30, 0, 1440),
      catchUpReminderEnabled: raw.containsKey('catchUpReminderEnabled')
          ? raw['catchUpReminderEnabled'] == true
          : false,
      catchUpMinUnreadChapters: intOr(
        raw['catchUpMinUnreadChapters'],
        1,
        1,
        200,
      ),
      homeHeroTakeover:
          heroMode != TopicFollowHeroMode.badgeOnly &&
          heroMode != TopicFollowHeroMode.disabled,
      homeBadgeIndicator: raw['homeBadgeIndicator'] != false,
      detectChapters: raw['detectChapters'] != false,
      detectPages: raw['detectPages'] != false,
      detectUpdateTime: raw['detectUpdateTime'] != false,
      workCooldownMinutes: intOr(raw['workCooldownMinutes'], 60, 0, 10080),
      maxConcurrency: intOr(raw['maxConcurrency'], 3, 1, 5),
      maxRetries: intOr(raw['maxRetries'], 2, 0, 5),
      requestDelayMs: intOr(raw['requestDelayMs'], 0, 0, 10000),
      homeHeroIncludeUpdates: raw['homeHeroIncludeUpdates'] != false,
      homeHeroIncludeCatchUp: raw.containsKey('homeHeroIncludeCatchUp')
          ? raw['homeHeroIncludeCatchUp'] == true
          : false,
      sourceRulesByKey: _cleanSourceRules(raw['sourceRulesByKey']),
      topicRulesById: _cleanTopicRules(raw['topicRulesById']),
      workRulesByKey: _cleanWorkRules(raw['workRulesByKey']),
      homeHeroMode: heroMode,
      homeHeroReminderFrequency: TopicFollowReminderFrequency.fromString(
        raw['homeHeroReminderFrequency'],
      ),
      homeHeroReminderMaxPerDay: intOr(
        raw['homeHeroReminderMaxPerDay'],
        2,
        1,
        20,
      ),
      homeHeroReminderIntervalDays: intOr(
        raw['homeHeroReminderIntervalDays'],
        3,
        1,
        60,
      ),
      homeHeroNewUpdateBypassesCooldown:
          raw['homeHeroNewUpdateBypassesCooldown'] != false,
      catchUpHeroMode: raw.containsKey('catchUpHeroMode')
          ? TopicFollowHeroMode.fromString(raw['catchUpHeroMode'])
          : null,
      catchUpReminderFrequency: TopicFollowCatchUpFrequency.fromString(
        raw['catchUpReminderFrequency'],
      ),
      catchUpReminderPeriodDays: intOr(
        raw['catchUpReminderPeriodDays'],
        1,
        1,
        60,
      ),
      catchUpReminderMaxPerPeriod: intOr(
        raw['catchUpReminderMaxPerPeriod'],
        1,
        1,
        20,
      ),
      catchUpRandomChancePercent: intOr(
        raw['catchUpRandomChancePercent'],
        30,
        5,
        100,
      ),
      networkCheckDisabledWorkKeys: raw['networkCheckDisabledWorkKeys'] is List
          ? _cleanList(raw['networkCheckDisabledWorkKeys'] as List)
          : const [],
      workspaceWorkStyle: sanitizeWorkspaceWorkStyle(raw['workspaceWorkStyle']),
      workspaceTopicStyle: sanitizeWorkspaceTopicStyle(
        raw['workspaceTopicStyle'],
      ),
      workspaceGroupingMode: sanitizeWorkspaceGroupingMode(
        raw['workspaceGroupingMode'],
      ),
      workspaceShowSnapshotDiff: raw['workspaceShowSnapshotDiff'] != false,
      workspaceShowLastProgress: raw['workspaceShowLastProgress'] != false,
      staleReminderEnabled: raw['staleReminderEnabled'] != false,
      staleReminderDays: intOr(raw['staleReminderDays'], 14, 1, 365),
      navBadgeIncludeStale: raw['navBadgeIncludeStale'] != false,
      navBadgeOnlyOutsideHome: raw['navBadgeOnlyOutsideHome'] != false,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TopicFollowConfig &&
      _listEq(followedTopicIds, other.followedTopicIds) &&
      _listEq(followedWorkKeys, other.followedWorkKeys) &&
      homeHeroMultiMode == other.homeHeroMultiMode &&
      _mapEq(excludedWorkKeysByTopicId, other.excludedWorkKeysByTopicId) &&
      _mapEq(includedWorkKeysByTopicId, other.includedWorkKeysByTopicId) &&
      enableIntervalCheck == other.enableIntervalCheck &&
      intervalHours == other.intervalHours &&
      enableDailyTimeCheck == other.enableDailyTimeCheck &&
      dailyCheckHour == other.dailyCheckHour &&
      dailyCheckMinute == other.dailyCheckMinute &&
      checkOnHomeEnter == other.checkOnHomeEnter &&
      checkOnTopicEnter == other.checkOnTopicEnter &&
      entryCooldownMinutes == other.entryCooldownMinutes &&
      catchUpReminderEnabled == other.catchUpReminderEnabled &&
      catchUpMinUnreadChapters == other.catchUpMinUnreadChapters &&
      homeHeroTakeover == other.homeHeroTakeover &&
      homeBadgeIndicator == other.homeBadgeIndicator &&
      detectChapters == other.detectChapters &&
      detectPages == other.detectPages &&
      detectUpdateTime == other.detectUpdateTime &&
      workCooldownMinutes == other.workCooldownMinutes &&
      maxConcurrency == other.maxConcurrency &&
      maxRetries == other.maxRetries &&
      requestDelayMs == other.requestDelayMs &&
      homeHeroIncludeUpdates == other.homeHeroIncludeUpdates &&
      homeHeroIncludeCatchUp == other.homeHeroIncludeCatchUp &&
      _ruleMapEq(sourceRulesByKey, other.sourceRulesByKey) &&
      _ruleMapEq(topicRulesById, other.topicRulesById) &&
      _ruleMapEq(workRulesByKey, other.workRulesByKey) &&
      effectiveHeroMode == other.effectiveHeroMode &&
      homeHeroReminderFrequency == other.homeHeroReminderFrequency &&
      homeHeroReminderMaxPerDay == other.homeHeroReminderMaxPerDay &&
      homeHeroReminderIntervalDays == other.homeHeroReminderIntervalDays &&
      homeHeroNewUpdateBypassesCooldown ==
          other.homeHeroNewUpdateBypassesCooldown &&
      catchUpHeroMode == other.catchUpHeroMode &&
      catchUpReminderFrequency == other.catchUpReminderFrequency &&
      catchUpReminderPeriodDays == other.catchUpReminderPeriodDays &&
      catchUpReminderMaxPerPeriod == other.catchUpReminderMaxPerPeriod &&
      catchUpRandomChancePercent == other.catchUpRandomChancePercent &&
      _listEq(
        networkCheckDisabledWorkKeys,
        other.networkCheckDisabledWorkKeys,
      ) &&
      sanitizeWorkspaceWorkStyle(workspaceWorkStyle) ==
          sanitizeWorkspaceWorkStyle(other.workspaceWorkStyle) &&
      sanitizeWorkspaceTopicStyle(workspaceTopicStyle) ==
          sanitizeWorkspaceTopicStyle(other.workspaceTopicStyle) &&
      sanitizeWorkspaceGroupingMode(workspaceGroupingMode) ==
          sanitizeWorkspaceGroupingMode(other.workspaceGroupingMode) &&
      workspaceShowSnapshotDiff == other.workspaceShowSnapshotDiff &&
      workspaceShowLastProgress == other.workspaceShowLastProgress &&
      staleReminderEnabled == other.staleReminderEnabled &&
      staleReminderDays == other.staleReminderDays &&
      navBadgeIncludeStale == other.navBadgeIncludeStale &&
      navBadgeOnlyOutsideHome == other.navBadgeOnlyOutsideHome;

  static bool _listEq(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _ruleMapEq<V>(Map<String, V> a, Map<String, V> b) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      if (b[e.key] != e.value) return false;
    }
    return true;
  }

  static bool _mapEq(Map<String, List<String>> a, Map<String, List<String>> b) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      final v = b[e.key];
      if (v == null || !_listEq(e.value, v)) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll([
    Object.hashAll(followedTopicIds),
    Object.hashAll(followedWorkKeys),
    homeHeroMultiMode,
    Object.hashAll(
      excludedWorkKeysByTopicId.entries.map(
        (e) => Object.hash(e.key, Object.hashAll(e.value)),
      ),
    ),
    Object.hashAll(
      includedWorkKeysByTopicId.entries.map(
        (e) => Object.hash(e.key, Object.hashAll(e.value)),
      ),
    ),
    enableIntervalCheck,
    intervalHours,
    enableDailyTimeCheck,
    dailyCheckHour,
    dailyCheckMinute,
    checkOnHomeEnter,
    checkOnTopicEnter,
    entryCooldownMinutes,
    catchUpReminderEnabled,
    catchUpMinUnreadChapters,
    homeHeroTakeover,
    homeBadgeIndicator,
    detectChapters,
    detectPages,
    detectUpdateTime,
    workCooldownMinutes,
    maxConcurrency,
    maxRetries,
    requestDelayMs,
    homeHeroIncludeUpdates,
    homeHeroIncludeCatchUp,
    Object.hashAll(
      sourceRulesByKey.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAll(
      topicRulesById.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAll(
      workRulesByKey.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    effectiveHeroMode,
    homeHeroReminderFrequency,
    homeHeroReminderMaxPerDay,
    homeHeroReminderIntervalDays,
    homeHeroNewUpdateBypassesCooldown,
    catchUpHeroMode,
    catchUpReminderFrequency,
    catchUpReminderPeriodDays,
    catchUpReminderMaxPerPeriod,
    catchUpRandomChancePercent,
    Object.hashAll(networkCheckDisabledWorkKeys),
    sanitizeWorkspaceWorkStyle(workspaceWorkStyle),
    sanitizeWorkspaceTopicStyle(workspaceTopicStyle),
    sanitizeWorkspaceGroupingMode(workspaceGroupingMode),
    workspaceShowSnapshotDiff,
    workspaceShowLastProgress,
    staleReminderEnabled,
    staleReminderDays,
    navBadgeIncludeStale,
    navBadgeOnlyOutsideHome,
  ]);
}

/// Find per-work follow rule by primary [workKey] or any [aliases].
TopicFollowWorkRule? resolveFollowWorkRule(
  TopicFollowConfig config, {
  String? workKey,
  Iterable<String> aliases = const [],
}) {
  if (config.workRulesByKey.isEmpty) return null;
  if (workKey != null && workKey.isNotEmpty) {
    final direct = config.workRulesByKey[workKey];
    if (direct != null && !direct.isEmpty) return direct;
  }
  for (final k in aliases) {
    if (k.isEmpty) continue;
    final hit = config.workRulesByKey[k];
    if (hit != null && !hit.isEmpty) return hit;
  }
  return null;
}

/// Ignored chapter group names for a work (resolving across [aliases]).
Set<String> resolveIgnoredChapterGroups(
  TopicFollowConfig config, {
  required String workKey,
  Iterable<String> aliases = const [],
}) {
  final rule = resolveFollowWorkRule(
    config,
    workKey: workKey,
    aliases: aliases,
  );
  final groups = rule?.ignoredChapterGroups;
  if (groups == null || groups.isEmpty) return const {};
  return {
    for (final g in groups)
      if (g.trim().isNotEmpty) g.trim(),
  };
}

/// Toggle one chapter group's ignored state for a work, consolidating
/// alias keys onto [workKey] so rules do not split.
TopicFollowConfig setWorkIgnoredChapterGroup(
  TopicFollowConfig config, {
  required String workKey,
  required String groupName,
  required bool ignored,
  Iterable<String> aliases = const [],
}) {
  final key = workKey.trim();
  final group = groupName.trim();
  if (key.isEmpty || group.isEmpty) return config;
  final allKeys = <String>{
    key,
    for (final a in aliases)
      if (a.trim().isNotEmpty) a.trim(),
  };
  final existing = resolveFollowWorkRule(
    config,
    workKey: key,
    aliases: allKeys,
  );
  final nextRules = {...config.workRulesByKey};
  for (final k in allKeys) {
    nextRules.remove(k);
  }
  final groups = <String>[
    for (final g in (existing?.ignoredChapterGroups ?? const <String>[]))
      if (g.trim().isNotEmpty && g.trim() != group) g.trim(),
  ];
  if (ignored) {
    groups.add(group);
  }
  final nextRule = (existing ?? const TopicFollowWorkRule()).copyWith(
    ignoredChapterGroups: groups.isEmpty ? null : groups,
  );
  if (!nextRule.isEmpty) {
    nextRules[key] = nextRule;
  }
  return config.copyWith(workRulesByKey: nextRules);
}

/// Effective home hero reminder modes for a single work.
({TopicFollowHeroMode updateMode, TopicFollowHeroMode catchUpMode})
resolveEffectiveWorkHeroModes(
  TopicFollowConfig config, {
  required String workKey,
  Iterable<String> aliases = const [],
}) {
  final workRule = resolveFollowWorkRule(
    config,
    workKey: workKey,
    aliases: aliases,
  );
  return (
    updateMode: workRule?.updateHeroMode ?? config.effectiveHeroMode,
    catchUpMode: workRule?.catchUpHeroMode ?? config.effectiveCatchUpHeroMode,
  );
}

/// Whether any per-work rule forces update or catch-up into hero channel
/// (takeover / integrate).
bool hasAnyHeroChannelWorkOverride(TopicFollowConfig config) {
  bool isHeroChannel(TopicFollowHeroMode? m) =>
      m == TopicFollowHeroMode.takeover || m == TopicFollowHeroMode.integrate;
  for (final r in config.workRulesByKey.values) {
    if (isHeroChannel(r.updateHeroMode) || isHeroChannel(r.catchUpHeroMode)) {
      return true;
    }
  }
  return false;
}

/// Resolve effective policy: work rule > topic rule > source rule > global.
EffectiveFollowPolicy resolveEffectiveFollowPolicy(
  TopicFollowConfig config, {
  required String sourceKey,
  String? topicId,
  String? workKey,
  Iterable<String> aliases = const [],
}) {
  final src = config.sourceRulesByKey[sourceKey];
  final top = topicId == null ? null : config.topicRulesById[topicId];
  final wrk = resolveFollowWorkRule(config, workKey: workKey, aliases: aliases);
  return EffectiveFollowPolicy(
    enabled: src?.enabled ?? true,
    detectChapters:
        wrk?.detectChapters ??
        top?.detectChapters ??
        src?.detectChapters ??
        config.detectChapters,
    detectPages:
        wrk?.detectPages ??
        top?.detectPages ??
        src?.detectPages ??
        config.detectPages,
    detectUpdateTime:
        wrk?.detectUpdateTime ??
        top?.detectUpdateTime ??
        src?.detectUpdateTime ??
        config.detectUpdateTime,
    enableIntervalCheck:
        top?.enableIntervalCheck ??
        src?.enableIntervalCheck ??
        config.enableIntervalCheck,
    intervalHours:
        (top?.intervalHours ?? src?.intervalHours ?? config.intervalHours)
            .clamp(1, 720),
    enableDailyTimeCheck:
        top?.enableDailyTimeCheck ??
        src?.enableDailyTimeCheck ??
        config.enableDailyTimeCheck,
    dailyCheckHour:
        (top?.dailyCheckHour ?? src?.dailyCheckHour ?? config.dailyCheckHour)
            .clamp(0, 23),
    dailyCheckMinute:
        (top?.dailyCheckMinute ??
                src?.dailyCheckMinute ??
                config.dailyCheckMinute)
            .clamp(0, 59),
    workCooldownMinutes: wrk?.workCooldownHours != null
        ? wrk!.workCooldownHours!.clamp(1, 8760) * 60
        : (src?.workCooldownMinutes ?? config.workCooldownMinutes).clamp(
            0,
            525600,
          ),
    requestDelayMs: (src?.requestDelayMs ?? config.requestDelayMs).clamp(
      0,
      10000,
    ),
    catchUpReminderEnabled: wrk?.catchUpHeroMode != null
        ? wrk!.catchUpHeroMode != TopicFollowHeroMode.disabled
        : (top?.catchUpReminderEnabled ??
              (config.catchUpHeroMode != null
                  ? config.catchUpHeroMode != TopicFollowHeroMode.disabled
                  : config.catchUpReminderEnabled)),
    catchUpMinUnreadChapters:
        (wrk?.catchUpMinUnread ??
                top?.catchUpMinUnreadChapters ??
                config.catchUpMinUnreadChapters)
            .clamp(1, 200),
    scheduleType: wrk?.scheduleType ?? TopicFollowScheduleType.interval,
    scheduleWeekdays: wrk?.scheduleWeekdays ?? const [],
    scheduleMonthDay: wrk?.scheduleMonthDay,
    scheduleCheckHour: wrk?.scheduleCheckHour,
    ignoredChapterGroups: (wrk?.ignoredChapterGroups?.isNotEmpty ?? false)
        ? Set.unmodifiable(wrk!.ignoredChapterGroups!)
        : const {},
    staleReminderEnabled:
        wrk?.staleReminderEnabled ?? config.staleReminderEnabled,
    staleReminderDays: (wrk?.staleReminderDays ?? config.staleReminderDays)
        .clamp(1, 365),
    staleSnoozeUntilMs: wrk?.staleSnoozeUntilMs,
  );
}

/// Sets or clears the per-work stale-reminder snooze timestamp across aliases.
TopicFollowConfig setWorkStaleSnooze(
  TopicFollowConfig config, {
  required String workKey,
  required int? snoozeUntilMs,
  Iterable<String> aliases = const [],
}) {
  final primary = workKey.trim();
  if (primary.isEmpty) return config;
  final allKeys = <String>{
    primary,
    for (final k in aliases)
      if (k.trim().isNotEmpty) k.trim(),
  };
  final existing = resolveFollowWorkRule(
    config,
    workKey: primary,
    aliases: allKeys,
  );
  final nextRules = {...config.workRulesByKey};
  for (final k in allKeys) {
    nextRules.remove(k);
  }
  final normalizedSnooze = (snoozeUntilMs != null && snoozeUntilMs > 0)
      ? snoozeUntilMs
      : null;
  final updated = (existing ?? const TopicFollowWorkRule()).copyWith(
    staleSnoozeUntilMs: normalizedSnooze,
  );
  if (!updated.isEmpty) {
    nextRules[primary] = updated;
  }
  return config.copyWith(workRulesByKey: nextRules);
}

/// Snoozes stale reminders for multiple works at once.
TopicFollowConfig snoozeAllStaleWorks(
  TopicFollowConfig config, {
  required Iterable<({String workKey, Iterable<String> aliases})> targets,
  required int snoozeUntilMs,
}) {
  var next = config;
  for (final t in targets) {
    next = setWorkStaleSnooze(
      next,
      workKey: t.workKey,
      snoozeUntilMs: snoozeUntilMs,
      aliases: t.aliases,
    );
  }
  return next;
}

/// Works of [album] actually followed: non-empty included list is a
/// whitelist, then excluded keys are removed. Keys match workKey or
/// any memberKey.
List<TopicWorkItem> resolveFollowedWorksForAlbum(
  TopicAlbum album,
  TopicFollowConfig config,
) {
  bool hit(TopicWorkItem w, Set<String> keys) =>
      keys.contains(w.workKey) || w.memberKeys.any(keys.contains);
  final included = (config.includedWorkKeysByTopicId[album.id] ?? const [])
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toSet();
  final excluded = (config.excludedWorkKeysByTopicId[album.id] ?? const [])
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toSet();
  return [
    for (final w in album.works)
      if ((included.isEmpty || hit(w, included)) && !hit(w, excluded)) w,
  ];
}

bool _isNonLocalTopicWork(TopicWorkItem w) {
  final keys = w.memberKeys.isEmpty ? [w.workKey] : w.memberKeys;
  return keys.any((k) => k.contains('@') && !k.startsWith('local@'));
}

bool _workHitKeys(TopicWorkItem w, Set<String> keys) =>
    keys.contains(w.workKey) || w.memberKeys.any(keys.contains);

List<TopicWorkItem> resolveAllFollowedWorks({
  required List<TopicWorkItem> allWorks,
  required List<TopicAlbum> albums,
  required TopicFollowConfig config,
}) {
  final out = <String, TopicWorkItem>{};
  final direct = config.followedWorkKeys.toSet();
  for (final w in allWorks) {
    if (_isNonLocalTopicWork(w) && _workHitKeys(w, direct)) {
      out[w.workKey] = w;
    }
  }
  for (final album in albums) {
    if (!config.followedTopicIds.contains(album.id)) continue;
    for (final w in resolveFollowedWorksForAlbum(album, config)) {
      if (_isNonLocalTopicWork(w)) out.putIfAbsent(w.workKey, () => w);
    }
  }
  return out.values.toList();
}

/// Read-only in-memory follow status for filter/sort/group
/// (Stage 10-FollowWorkspace-1). Keys are workKey or memberKey.
class TopicFollowRuntimeStatus {
  final Set<String> followedWorkKeys;
  final Set<String> unseenWorkKeys;
  final Map<String, int> catchUpUnreadByWorkKey;
  final Set<String> followedTopicIds;
  final Map<String, int> unseenCountByAlbumId;
  final Map<String, int> catchUpCountByAlbumId;
  const TopicFollowRuntimeStatus({
    this.followedWorkKeys = const {},
    this.unseenWorkKeys = const {},
    this.catchUpUnreadByWorkKey = const {},
    this.followedTopicIds = const {},
    this.unseenCountByAlbumId = const {},
    this.catchUpCountByAlbumId = const {},
  });
  const TopicFollowRuntimeStatus.empty()
    : followedWorkKeys = const {},
      unseenWorkKeys = const {},
      catchUpUnreadByWorkKey = const {},
      followedTopicIds = const {},
      unseenCountByAlbumId = const {},
      catchUpCountByAlbumId = const {};

  bool _hit(TopicWorkItem w, Set<String> keys) =>
      keys.contains(w.workKey) || w.memberKeys.any(keys.contains);
  bool isFollowedWork(TopicWorkItem w) => _hit(w, followedWorkKeys);
  bool hasUnseenUpdate(TopicWorkItem w) => _hit(w, unseenWorkKeys);
  int catchUpUnread(TopicWorkItem w) {
    var best = catchUpUnreadByWorkKey[w.workKey] ?? 0;
    for (final k in w.memberKeys) {
      final v = catchUpUnreadByWorkKey[k] ?? 0;
      if (v > best) best = v;
    }
    return best;
  }

  bool isCatchUpWork(TopicWorkItem w) => catchUpUnread(w) > 0;

  /// 0 unseen update, 1 catch-up, 2 followed, 3 unfollowed.
  int followLayer(TopicWorkItem w) => hasUnseenUpdate(w)
      ? 0
      : isCatchUpWork(w)
      ? 1
      : isFollowedWork(w)
      ? 2
      : 3;
}

/// Read-only per-work summary of the latest active/passive snapshot
/// observation and diff event (Phase 15-3a). Pure Dart, zero SQLite deps.
class TopicObservedWorkDiff {
  final String workKey;
  final int latestEventAtMs;
  final int lastCheckAtMs;
  final int chapterCount;
  final int addedChapterCount;
  final List<String> newChapterTitles;
  final bool hasNewChapters;
  final bool hasPageChange;
  final bool hasTimeChange;
  final bool unseen;

  const TopicObservedWorkDiff({
    required this.workKey,
    this.latestEventAtMs = 0,
    this.lastCheckAtMs = 0,
    this.chapterCount = 0,
    this.addedChapterCount = 0,
    this.newChapterTitles = const [],
    this.hasNewChapters = false,
    this.hasPageChange = false,
    this.hasTimeChange = false,
    this.unseen = false,
  });

  bool get hasObservedDiff =>
      latestEventAtMs > 0 && (hasNewChapters || hasPageChange || hasTimeChange);
}

/// In-memory index of [TopicObservedWorkDiff] keyed by canonical `source@id`
/// (with alias lookup across `workKey` and `memberKeys`).
class TopicObservedUpdateIndex {
  final Map<String, TopicObservedWorkDiff> byKey;

  const TopicObservedUpdateIndex({this.byKey = const {}});

  const TopicObservedUpdateIndex.empty() : byKey = const {};

  TopicObservedWorkDiff? lookupWork(TopicWorkItem w) {
    if (byKey.isEmpty) return null;
    TopicObservedWorkDiff? best;
    void consider(String key) {
      final cand = byKey[key];
      if (cand == null) return;
      if (best == null ||
          cand.latestEventAtMs > best!.latestEventAtMs ||
          (cand.latestEventAtMs == best!.latestEventAtMs &&
              cand.lastCheckAtMs > best!.lastCheckAtMs)) {
        best = cand;
      }
    }

    consider(w.workKey);
    for (final k in w.memberKeys) {
      consider(k);
    }
    return best;
  }

  ({
    int latestEventAtMs,
    int diffWorkCount,
    int unseenWorkCount,
    int totalAddedChapters,
  })
  summarizeAlbum(TopicAlbum album) {
    if (byKey.isEmpty || album.works.isEmpty) {
      return (
        latestEventAtMs: 0,
        diffWorkCount: 0,
        unseenWorkCount: 0,
        totalAddedChapters: 0,
      );
    }
    var latestEventAtMs = 0;
    var diffWorkCount = 0;
    var unseenWorkCount = 0;
    var totalAddedChapters = 0;
    final seen = <String>{};
    for (final w in album.works) {
      if (!seen.add(w.workKey)) continue;
      final diff = lookupWork(w);
      if (diff == null || !diff.hasObservedDiff) continue;
      diffWorkCount++;
      if (diff.latestEventAtMs > latestEventAtMs) {
        latestEventAtMs = diff.latestEventAtMs;
      }
      if (diff.unseen) unseenWorkCount++;
      if (diff.addedChapterCount > 0) {
        totalAddedChapters += diff.addedChapterCount;
      }
    }
    return (
      latestEventAtMs: latestEventAtMs,
      diffWorkCount: diffWorkCount,
      unseenWorkCount: unseenWorkCount,
      totalAddedChapters: totalAddedChapters,
    );
  }
}

/// Work entry annotated with active vs passive observed update status
/// for discovery and smart-topic feeds (Phase 15-3a).
class TopicRecentObservedWorkItem {
  final TopicWorkItem work;
  final TopicObservedWorkDiff diff;
  final bool isFollowed;
  final bool isPassiveDiscovery;
  final bool isUnseen;
  final int latestEventAtMs;
  final int addedChapterCount;
  final List<String> newChapterTitles;

  const TopicRecentObservedWorkItem({
    required this.work,
    required this.diff,
    required this.isFollowed,
    required this.isPassiveDiscovery,
    required this.isUnseen,
    required this.latestEventAtMs,
    required this.addedChapterCount,
    required this.newChapterTitles,
  });
}

List<TopicRecentObservedWorkItem> resolveRecentObservedWorkUpdates({
  required List<TopicWorkItem> works,
  required TopicObservedUpdateIndex observedUpdates,
  required TopicFollowConfig followConfig,
  List<TopicAlbum> albums = const [],
  required int nowMs,
  int withinDays = 30,
  int limit = 24,
}) {
  if (works.isEmpty || observedUpdates.byKey.isEmpty || limit <= 0) {
    return const [];
  }
  final followedKeys = <String>{
    for (final k in followConfig.followedWorkKeys)
      if (k.trim().isNotEmpty) k.trim(),
  };
  for (final album in albums) {
    if (!followConfig.followedTopicIds.contains(album.id)) continue;
    for (final w in resolveFollowedWorksForAlbum(album, followConfig)) {
      followedKeys.add(w.workKey);
      for (final mk in w.memberKeys) {
        followedKeys.add(mk);
      }
    }
  }
  final windowMs = withinDays > 0 ? withinDays * 86400000 : null;
  final seenWorkKeys = <String>{};
  final out = <TopicRecentObservedWorkItem>[];
  for (final w in works) {
    if (!seenWorkKeys.add(w.workKey)) continue;
    final diff = observedUpdates.lookupWork(w);
    if (diff == null || !diff.hasObservedDiff) continue;
    if (windowMs != null) {
      final ageMs = nowMs - math.min(diff.latestEventAtMs, nowMs);
      if (ageMs > windowMs) continue;
    }
    final isFollowed = _workHitKeys(w, followedKeys);
    final isUnseen = isFollowed && diff.unseen;
    out.add(
      TopicRecentObservedWorkItem(
        work: w,
        diff: diff,
        isFollowed: isFollowed,
        isPassiveDiscovery: !isFollowed,
        isUnseen: isUnseen,
        latestEventAtMs: diff.latestEventAtMs,
        addedChapterCount: math.max(0, diff.addedChapterCount),
        newChapterTitles: diff.newChapterTitles,
      ),
    );
  }
  int wasRead(TopicWorkItem w) =>
      (w.hasProgress || w.totalReadSeconds > 0 || (w.lastReadAtMs ?? 0) > 0)
      ? 1
      : 0;
  out.sort(
    (a, b) => _chainCmp([
      (b.isUnseen ? 1 : 0).compareTo(a.isUnseen ? 1 : 0),
      (b.diff.hasNewChapters ? 1 : 0).compareTo(a.diff.hasNewChapters ? 1 : 0),
      b.latestEventAtMs.compareTo(a.latestEventAtMs),
      wasRead(b.work).compareTo(wasRead(a.work)),
      a.work.workKey.compareTo(b.work.workKey),
    ]),
  );
  return out.length <= limit ? out : out.sublist(0, limit);
}

const List<String> _kObservedUpdateBucketOrder = [
  'obs:unseen',
  'obs:7d',
  'obs:30d',
  'obs:earlier',
  'obs:none',
];

String _observedUpdateBucketId({
  required int nowMs,
  required int latestEventAtMs,
  required bool hasDiff,
  required bool hasUnseen,
}) {
  if (hasUnseen) return 'obs:unseen';
  if (!hasDiff || latestEventAtMs <= 0) return 'obs:none';
  final ageMs = nowMs - math.min(latestEventAtMs, nowMs);
  if (ageMs <= 7 * 86400000) return 'obs:7d';
  if (ageMs <= 30 * 86400000) return 'obs:30d';
  return 'obs:earlier';
}

/// Unified catch-up candidate collection: followed topics first,
/// then direct single-work follows not already covered. Direct
/// works belong to the all-followed album (synthesized when the
/// snapshot has none). Deduped by workKey, non-local only for
/// direct keys. [works]/[albums] are the snapshot's pools (the
/// TopicSnapshot typedef lives in the repository layer, which
/// imports this engine, so the pools are passed directly).
List<({TopicWorkItem work, TopicAlbum album, String policyTopicId})>
resolveFollowedCatchUpCandidates({
  required List<TopicWorkItem> works,
  required List<TopicAlbum> albums,
  required TopicFollowConfig config,
}) {
  final out =
      <({TopicWorkItem work, TopicAlbum album, String policyTopicId})>[];
  final seen = <String>{};
  for (final album in albums) {
    if (!config.followedTopicIds.contains(album.id)) continue;
    for (final work in resolveFollowedWorksForAlbum(album, config)) {
      if (seen.add(work.workKey)) {
        out.add((work: work, album: album, policyTopicId: album.id));
      }
    }
  }
  if (config.followedWorkKeys.isNotEmpty) {
    TopicAlbum? allFollowed;
    for (final a in albums) {
      if (a.id == allFollowedSmartTopicId) {
        allFollowed = a;
        break;
      }
    }
    final directWorks = <TopicWorkItem>[];
    final direct = config.followedWorkKeys.toSet();
    for (final w in works) {
      if (_isNonLocalTopicWork(w) && _workHitKeys(w, direct)) {
        directWorks.add(w);
      }
    }
    final album =
        allFollowed ??
        TopicAlbum(
          id: allFollowedSmartTopicId,
          title: 'All followed',
          kind: TopicKind.smart,
          works: directWorks,
        );
    for (final work in directWorks) {
      if (seen.add(work.workKey)) {
        out.add((
          work: work,
          album: album,
          policyTopicId: allFollowedSmartTopicId,
        ));
      }
    }
  }
  return out;
}

bool isWorkCurrentlyFollowed({
  required String workKey,
  required List<TopicAlbum> albums,
  required TopicFollowConfig config,
}) {
  if (config.followedWorkKeys.contains(workKey)) return true;
  for (final album in albums) {
    if (!config.followedTopicIds.contains(album.id)) continue;
    if (resolveFollowedWorksForAlbum(
      album,
      config,
    ).any((w) => _workHitKeys(w, {workKey}))) {
      return true;
    }
  }
  return false;
}

/// Scheme A single-work toggle: unfollowing removes every route
/// (direct key, whitelist, or via a new exclusion).
TopicFollowConfig toggleSingleWorkFollow({
  required String workKey,
  required List<TopicAlbum> albums,
  required TopicFollowConfig config,
  required bool follow,
}) {
  final key = workKey.trim();
  if (key.isEmpty) return config;
  final excluded = {
    for (final e in config.excludedWorkKeysByTopicId.entries)
      e.key: [...e.value],
  };
  final included = {
    for (final e in config.includedWorkKeysByTopicId.entries)
      e.key: [...e.value],
  };
  if (follow) {
    for (final id in config.followedTopicIds) {
      excluded[id]?.remove(key);
      if (excluded[id]?.isEmpty ?? false) excluded.remove(id);
    }
    return config.copyWith(
      followedWorkKeys: {...config.followedWorkKeys, key}.toList(),
      excludedWorkKeysByTopicId: excluded,
    );
  }
  var foundContaining = false;
  for (final album in albums) {
    if (!config.followedTopicIds.contains(album.id)) continue;
    TopicWorkItem? work;
    for (final w in album.works) {
      if (_workHitKeys(w, {key})) {
        work = w;
        break;
      }
    }
    if (work == null) continue;
    foundContaining = true;
    final aliases = {key, work.workKey, ...work.memberKeys};
    final white = included[album.id];
    if (white != null && white.isNotEmpty) {
      white.removeWhere(aliases.contains);
      if (white.isEmpty) included.remove(album.id);
    } else {
      excluded[album.id] = {...?excluded[album.id], key}.toList();
    }
  }
  if (!foundContaining) {
    // Snapshot unavailable (e.g. detail page): exclude from every
    // followed topic so unfollow still takes effect everywhere.
    for (final id in config.followedTopicIds) {
      if ((included[id] ?? const []).isEmpty) {
        excluded[id] = {...?excluded[id], key}.toList();
      }
    }
  }
  return config.copyWith(
    followedWorkKeys: [
      for (final k in config.followedWorkKeys)
        if (k != key) k,
    ],
    excludedWorkKeysByTopicId: excluded,
    includedWorkKeysByTopicId: included,
    networkCheckDisabledWorkKeys: [
      for (final k in config.networkCheckDisabledWorkKeys)
        if (k != key) k,
    ],
  );
}

bool isWorkNetworkCheckDisabled(TopicWorkItem w, TopicFollowConfig config) {
  if (config.networkCheckDisabledWorkKeys.isEmpty) return false;
  final disabled = config.networkCheckDisabledWorkKeys.toSet();
  return disabled.contains(w.workKey) || w.memberKeys.any(disabled.contains);
}

TopicFollowConfig toggleWorkNetworkCheckDisabled({
  required String workKey,
  required TopicFollowConfig config,
  required bool disabled,
  Iterable<String> aliases = const [],
}) {
  final key = workKey.trim();
  if (key.isEmpty) return config;
  final all = {key, for (final a in aliases) a.trim()}..remove('');
  if (disabled) {
    return config.copyWith(
      followedWorkKeys: {...config.followedWorkKeys, key}.toList(),
      networkCheckDisabledWorkKeys: {
        ...config.networkCheckDisabledWorkKeys,
        ...all,
      }.toList(),
    );
  }
  return config.copyWith(
    networkCheckDisabledWorkKeys: [
      for (final k in config.networkCheckDisabledWorkKeys)
        if (!all.contains(k)) k,
    ],
  );
}

class TopicScopeConfig {
  final bool includeFavorites;
  final bool includeHistoryAndStats;
  final bool includeDetailViewed;
  final bool includeListPassBy;
  final bool includeReviewed;
  final String dimension;
  final int minItemsPerTopic;
  final List<String> excludedTags;
  final List<String> pinnedTopicIds;
  final TitleCleanConfig titleClean;
  final int? minItemsPerAuthor;
  final Map<String, int> minItemsByParent;
  final List<String> disabledParents;
  final List<String> excludedAlbumIds;
  final Map<String, TopicSourceOverride> sourceOverrides;
  final bool refreshHomeShelfOnEnter;
  final List<String> pinnedSourceKeys;
  final Map<String, String> pinnedCoverByAlbumId;
  final bool networkFavoriteSnapshotEnabled;
  final TopicHubCardStyle hubCardStyle;
  final TopicHubCardSize hubCardSize;
  final List<String> hubHiddenSourceKeys;
  final List<TopicParentSelector> hubHiddenParentSelectors;
  final bool showWorkTitlesOnTopicCards;
  final TopicPreviewPriority previewPriority;
  final bool deduplicateTopicCovers;
  final Map<String, TopicHubLayoutOverride> hubLayoutByGroup;
  final bool hubAutoStyleByGroup;
  final TopicDiscoverMode discoverMode;
  final TopicDiscoverRandomness discoverRandomness;

  /// Legacy shim (Discover-2): true exactly in portal mode.
  bool get discoverPortalEnabled => discoverMode == TopicDiscoverMode.portal;
  final int discoverHeroCount;
  final TopicHubCardStyle albumWorkCardStyle;
  final TopicHubCardSize albumWorkCardSize;
  final TopicWorkMetaMode albumWorkMetaMode;
  final TopicAlbumGroupBy albumWorkGroupBy;
  final TopicAlbumSort albumWorkDefaultSort;
  final bool albumShowCoverBadges;
  final bool albumAutoAdaptByTopic;
  final Map<String, TopicAlbumViewOverride> albumViewById;
  final bool albumShowHeaderBanner;
  final bool albumShowStatsPanel;
  final TopicStatsPanelPlacement albumStatsPanelPlacement;
  final TopicAlbumHeaderStyle albumHeaderStyle;
  final TopicAlbumStatsStyle albumStatsStyle;
  final TopicAlbumStatsPerspective albumStatsPerspective;
  final TopicSmartViewMode smartViewMode;
  final Map<String, TopicHubCardStyle> sectionStyleById;
  final bool albumDenoiseShallowProgress;
  final bool showTranslatedTags;
  final TopicHubGroupingMode hubGroupingMode;
  final Map<String, TopicHubGroupingMode> hubGroupingModeByNav;
  final Map<String, TopicHubAlbumSort> hubAlbumSortByNav;
  final TopicHubVisualPreset hubVisualPreset;
  final Map<String, TopicHubVisualPreset> hubVisualPresetByNav;
  final TopicDiscoverWeights discoverWeights;
  final TopicDiscoverWeights? homeShelfWeights;
  final bool hubWeightedCoverSlices;
  final TopicFollowConfig followConfig;
  final TopicSmartPriority smartPriority;
  final bool groupFeaturedAsSeparateTier;
  final bool mergeSmallTopicsInGrouping;
  final bool mixedSizeGridInGrouping;
  final double? albumWorkCardTargetWidth;
  final TopicHubCardSize? albumHeaderBannerSize;
  final bool albumTagGroupMultiAssign;
  final bool albumGroupAsSubtopics;
  final TopicHubCardStyle albumSubgroupCardStyle;
  final TopicSubgroupStyleTrigger albumSubgroupStyleTrigger;
  final Map<String, TopicHubCardStyle> albumSubgroupCardStyleByKey;
  final Map<String, TopicHubCardStyle> albumInlineGroupWorkStyleByKey;
  final List<int> hubWorkCountThresholds;
  final int directoryColumns;
  final bool directoryShowCovers;
  final bool? showHubGroupIndexBar;
  final int albumDirectoryColumns;
  final bool albumDirectoryShowCovers;
  final bool? albumShowGroupIndexBar;
  final TopicAutoMergeConfig topicAutoMerge;
  final Map<String, TopicAutoMergeConfig> topicAutoMergeByNav;

  const TopicScopeConfig({
    this.includeFavorites = true,
    this.includeHistoryAndStats = true,
    this.includeDetailViewed = true,
    this.includeListPassBy = false,
    this.includeReviewed = true,
    this.dimension = 'all',
    this.minItemsPerTopic = 2,
    this.excludedTags = const [],
    this.pinnedTopicIds = const [],
    this.titleClean = const TitleCleanConfig(),
    this.minItemsPerAuthor,
    this.minItemsByParent = const {},
    this.disabledParents = const [],
    this.excludedAlbumIds = const [],
    this.sourceOverrides = const {},
    this.refreshHomeShelfOnEnter = true,
    this.pinnedSourceKeys = const [],
    this.pinnedCoverByAlbumId = const {},
    this.networkFavoriteSnapshotEnabled = true,
    this.hubCardStyle = TopicHubCardStyle.detailedList,
    this.hubCardSize = TopicHubCardSize.standard,
    this.hubHiddenSourceKeys = const [],
    this.hubHiddenParentSelectors = const [],
    this.showWorkTitlesOnTopicCards = false,
    this.previewPriority = TopicPreviewPriority.readingWeight,
    this.deduplicateTopicCovers = true,
    this.hubLayoutByGroup = const {},
    this.hubAutoStyleByGroup = false,
    TopicDiscoverMode? discoverMode,
    bool? discoverPortalEnabled,
    this.discoverRandomness = TopicDiscoverRandomness.balanced,
    this.discoverHeroCount = 5,
    this.albumWorkCardStyle = TopicHubCardStyle.grid,
    this.albumWorkCardSize = TopicHubCardSize.standard,
    this.albumWorkMetaMode = TopicWorkMetaMode.autoByTopic,
    this.albumWorkGroupBy = TopicAlbumGroupBy.none,
    this.albumWorkDefaultSort = TopicAlbumSort.recommended,
    this.albumShowCoverBadges = true,
    this.albumAutoAdaptByTopic = true,
    this.albumViewById = const {},
    this.albumShowHeaderBanner = false,
    this.albumShowStatsPanel = false,
    this.albumStatsPanelPlacement = TopicStatsPanelPlacement.auto,
    this.albumHeaderStyle = TopicAlbumHeaderStyle.auto,
    this.albumStatsStyle = TopicAlbumStatsStyle.auto,
    this.albumStatsPerspective = TopicAlbumStatsPerspective.auto,
    this.smartViewMode = TopicSmartViewMode.workbench,
    this.sectionStyleById = const {},
    this.albumDenoiseShallowProgress = true,
    this.showTranslatedTags = true,
    this.hubGroupingMode = TopicHubGroupingMode.smart,
    this.hubGroupingModeByNav = const {},
    this.hubAlbumSortByNav = const {},
    this.hubVisualPreset = TopicHubVisualPreset.classic,
    this.hubVisualPresetByNav = const {},
    this.discoverWeights = const TopicDiscoverWeights(),
    this.homeShelfWeights,
    this.hubWeightedCoverSlices = false,
    this.followConfig = const TopicFollowConfig(),
    this.smartPriority = TopicSmartPriority.balanced,
    this.groupFeaturedAsSeparateTier = true,
    this.mergeSmallTopicsInGrouping = true,
    this.mixedSizeGridInGrouping = false,
    this.albumWorkCardTargetWidth,
    this.albumHeaderBannerSize,
    this.albumTagGroupMultiAssign = false,
    this.albumGroupAsSubtopics = false,
    this.albumSubgroupCardStyle = TopicHubCardStyle.auto,
    this.albumSubgroupStyleTrigger = TopicSubgroupStyleTrigger.both,
    this.albumSubgroupCardStyleByKey = const {},
    this.albumInlineGroupWorkStyleByKey = const {},
    this.hubWorkCountThresholds = const [],
    this.directoryColumns = 0,
    this.directoryShowCovers = true,
    this.showHubGroupIndexBar,
    this.albumDirectoryColumns = 0,
    this.albumDirectoryShowCovers = true,
    this.albumShowGroupIndexBar,
    this.topicAutoMerge = const TopicAutoMergeConfig(),
    this.topicAutoMergeByNav = const {},
  }) : discoverMode =
           discoverMode ??
           (discoverPortalEnabled == false
               ? TopicDiscoverMode.list
               : TopicDiscoverMode.portal);

  TopicScopeConfig copyWith({
    bool? includeFavorites,
    bool? includeHistoryAndStats,
    bool? includeDetailViewed,
    bool? includeListPassBy,
    bool? includeReviewed,
    String? dimension,
    int? minItemsPerTopic,
    List<String>? excludedTags,
    List<String>? pinnedTopicIds,
    TitleCleanConfig? titleClean,
    Object? minItemsPerAuthor = _topicScopeUnset,
    Map<String, int>? minItemsByParent,
    List<String>? disabledParents,
    List<String>? excludedAlbumIds,
    Map<String, TopicSourceOverride>? sourceOverrides,
    bool? refreshHomeShelfOnEnter,
    List<String>? pinnedSourceKeys,
    Map<String, String>? pinnedCoverByAlbumId,
    bool? networkFavoriteSnapshotEnabled,
    TopicHubCardStyle? hubCardStyle,
    TopicHubCardSize? hubCardSize,
    List<String>? hubHiddenSourceKeys,
    List<TopicParentSelector>? hubHiddenParentSelectors,
    bool? showWorkTitlesOnTopicCards,
    TopicPreviewPriority? previewPriority,
    bool? deduplicateTopicCovers,
    Map<String, TopicHubLayoutOverride>? hubLayoutByGroup,
    bool? hubAutoStyleByGroup,
    TopicDiscoverMode? discoverMode,
    bool? discoverPortalEnabled,
    TopicDiscoverRandomness? discoverRandomness,
    int? discoverHeroCount,
    TopicHubCardStyle? albumWorkCardStyle,
    TopicHubCardSize? albumWorkCardSize,
    TopicWorkMetaMode? albumWorkMetaMode,
    TopicAlbumGroupBy? albumWorkGroupBy,
    TopicAlbumSort? albumWorkDefaultSort,
    bool? albumShowCoverBadges,
    bool? albumAutoAdaptByTopic,
    Map<String, TopicAlbumViewOverride>? albumViewById,
    bool? albumShowHeaderBanner,
    bool? albumShowStatsPanel,
    TopicStatsPanelPlacement? albumStatsPanelPlacement,
    TopicAlbumHeaderStyle? albumHeaderStyle,
    TopicAlbumStatsStyle? albumStatsStyle,
    TopicAlbumStatsPerspective? albumStatsPerspective,
    TopicSmartViewMode? smartViewMode,
    Map<String, TopicHubCardStyle>? sectionStyleById,
    bool? albumDenoiseShallowProgress,
    bool? showTranslatedTags,
    TopicHubGroupingMode? hubGroupingMode,
    Map<String, TopicHubGroupingMode>? hubGroupingModeByNav,
    Map<String, TopicHubAlbumSort>? hubAlbumSortByNav,
    TopicHubVisualPreset? hubVisualPreset,
    Map<String, TopicHubVisualPreset>? hubVisualPresetByNav,
    TopicDiscoverWeights? discoverWeights,
    Object? homeShelfWeights = _topicScopeUnset,
    bool? hubWeightedCoverSlices,
    TopicFollowConfig? followConfig,
    TopicSmartPriority? smartPriority,
    bool? groupFeaturedAsSeparateTier,
    bool? mergeSmallTopicsInGrouping,
    bool? mixedSizeGridInGrouping,
    Object? albumWorkCardTargetWidth = _topicScopeUnset,
    Object? albumHeaderBannerSize = _topicScopeUnset,
    bool? albumTagGroupMultiAssign,
    bool? albumGroupAsSubtopics,
    TopicHubCardStyle? albumSubgroupCardStyle,
    TopicSubgroupStyleTrigger? albumSubgroupStyleTrigger,
    Map<String, TopicHubCardStyle>? albumSubgroupCardStyleByKey,
    Map<String, TopicHubCardStyle>? albumInlineGroupWorkStyleByKey,
    List<int>? hubWorkCountThresholds,
    int? directoryColumns,
    bool? directoryShowCovers,
    Object? showHubGroupIndexBar = _topicScopeUnset,
    int? albumDirectoryColumns,
    bool? albumDirectoryShowCovers,
    Object? albumShowGroupIndexBar = _topicScopeUnset,
    TopicAutoMergeConfig? topicAutoMerge,
    Map<String, TopicAutoMergeConfig>? topicAutoMergeByNav,
  }) => TopicScopeConfig(
    includeFavorites: includeFavorites ?? this.includeFavorites,
    includeHistoryAndStats:
        includeHistoryAndStats ?? this.includeHistoryAndStats,
    includeDetailViewed: includeDetailViewed ?? this.includeDetailViewed,
    includeListPassBy: includeListPassBy ?? this.includeListPassBy,
    includeReviewed: includeReviewed ?? this.includeReviewed,
    dimension: dimension ?? this.dimension,
    minItemsPerTopic: (minItemsPerTopic ?? this.minItemsPerTopic).clamp(1, 50),
    excludedTags: excludedTags ?? this.excludedTags,
    pinnedTopicIds: pinnedTopicIds ?? this.pinnedTopicIds,
    titleClean: titleClean ?? this.titleClean,
    minItemsPerAuthor: identical(minItemsPerAuthor, _topicScopeUnset)
        ? this.minItemsPerAuthor
        : (minItemsPerAuthor as int?)?.clamp(1, 50),
    minItemsByParent: minItemsByParent ?? this.minItemsByParent,
    disabledParents: disabledParents ?? this.disabledParents,
    excludedAlbumIds: excludedAlbumIds ?? this.excludedAlbumIds,
    sourceOverrides: sourceOverrides ?? this.sourceOverrides,
    refreshHomeShelfOnEnter:
        refreshHomeShelfOnEnter ?? this.refreshHomeShelfOnEnter,
    pinnedSourceKeys: pinnedSourceKeys ?? this.pinnedSourceKeys,
    pinnedCoverByAlbumId: pinnedCoverByAlbumId ?? this.pinnedCoverByAlbumId,
    networkFavoriteSnapshotEnabled:
        networkFavoriteSnapshotEnabled ?? this.networkFavoriteSnapshotEnabled,
    hubCardStyle: sanitizeHubCardStyle(hubCardStyle ?? this.hubCardStyle),
    hubCardSize: hubCardSize ?? this.hubCardSize,
    hubHiddenSourceKeys: hubHiddenSourceKeys ?? this.hubHiddenSourceKeys,
    hubHiddenParentSelectors:
        hubHiddenParentSelectors ?? this.hubHiddenParentSelectors,
    showWorkTitlesOnTopicCards:
        showWorkTitlesOnTopicCards ?? this.showWorkTitlesOnTopicCards,
    previewPriority: previewPriority ?? this.previewPriority,
    deduplicateTopicCovers:
        deduplicateTopicCovers ?? this.deduplicateTopicCovers,
    hubLayoutByGroup: hubLayoutByGroup ?? this.hubLayoutByGroup,
    hubAutoStyleByGroup: hubAutoStyleByGroup ?? this.hubAutoStyleByGroup,
    discoverMode:
        discoverMode ??
        (discoverPortalEnabled == null
            ? this.discoverMode
            : discoverPortalEnabled
            ? TopicDiscoverMode.portal
            : TopicDiscoverMode.list),
    discoverRandomness: discoverRandomness ?? this.discoverRandomness,
    discoverHeroCount: (discoverHeroCount ?? this.discoverHeroCount).clamp(
      3,
      8,
    ),
    albumWorkCardStyle: sanitizeAlbumWorkCardStyle(
      albumWorkCardStyle ?? this.albumWorkCardStyle,
    ),
    albumWorkCardSize: albumWorkCardSize ?? this.albumWorkCardSize,
    albumWorkMetaMode: albumWorkMetaMode ?? this.albumWorkMetaMode,
    albumWorkGroupBy: albumWorkGroupBy ?? this.albumWorkGroupBy,
    albumWorkDefaultSort: albumWorkDefaultSort ?? this.albumWorkDefaultSort,
    albumShowCoverBadges: albumShowCoverBadges ?? this.albumShowCoverBadges,
    albumAutoAdaptByTopic: albumAutoAdaptByTopic ?? this.albumAutoAdaptByTopic,
    albumViewById: pruneAlbumViewOverrides(albumViewById ?? this.albumViewById),
    albumShowHeaderBanner: albumShowHeaderBanner ?? this.albumShowHeaderBanner,
    albumShowStatsPanel: albumShowStatsPanel ?? this.albumShowStatsPanel,
    albumStatsPanelPlacement:
        albumStatsPanelPlacement ?? this.albumStatsPanelPlacement,
    albumHeaderStyle: albumHeaderStyle ?? this.albumHeaderStyle,
    albumStatsStyle: albumStatsStyle ?? this.albumStatsStyle,
    albumStatsPerspective: albumStatsPerspective ?? this.albumStatsPerspective,
    smartViewMode: smartViewMode ?? this.smartViewMode,
    sectionStyleById: {
      for (final e in (sectionStyleById ?? this.sectionStyleById).entries)
        if (e.key.trim().isNotEmpty)
          e.key.trim(): sanitizeHubCardStyle(e.value),
    },
    albumDenoiseShallowProgress:
        albumDenoiseShallowProgress ?? this.albumDenoiseShallowProgress,
    showTranslatedTags: showTranslatedTags ?? this.showTranslatedTags,
    hubGroupingMode: hubGroupingMode ?? this.hubGroupingMode,
    hubGroupingModeByNav: {
      for (final e
          in (hubGroupingModeByNav ?? this.hubGroupingModeByNav).entries)
        if (e.key.trim().isNotEmpty) e.key.trim(): e.value,
    },
    hubAlbumSortByNav: {
      for (final e in (hubAlbumSortByNav ?? this.hubAlbumSortByNav).entries)
        if (e.key.trim().isNotEmpty) e.key.trim(): e.value,
    },
    hubVisualPreset: hubVisualPreset ?? this.hubVisualPreset,
    hubVisualPresetByNav: {
      for (final e
          in (hubVisualPresetByNav ?? this.hubVisualPresetByNav).entries)
        if (e.key.trim().isNotEmpty) e.key.trim(): e.value,
    },
    discoverWeights: discoverWeights ?? this.discoverWeights,
    homeShelfWeights: identical(homeShelfWeights, _topicScopeUnset)
        ? this.homeShelfWeights
        : homeShelfWeights as TopicDiscoverWeights?,
    hubWeightedCoverSlices:
        hubWeightedCoverSlices ?? this.hubWeightedCoverSlices,
    followConfig: followConfig ?? this.followConfig,
    smartPriority: smartPriority ?? this.smartPriority,
    groupFeaturedAsSeparateTier:
        groupFeaturedAsSeparateTier ?? this.groupFeaturedAsSeparateTier,
    mergeSmallTopicsInGrouping:
        mergeSmallTopicsInGrouping ?? this.mergeSmallTopicsInGrouping,
    mixedSizeGridInGrouping:
        mixedSizeGridInGrouping ?? this.mixedSizeGridInGrouping,
    albumWorkCardTargetWidth:
        identical(albumWorkCardTargetWidth, _topicScopeUnset)
        ? clampAlbumWorkCardTargetWidth(this.albumWorkCardTargetWidth)
        : clampAlbumWorkCardTargetWidth(albumWorkCardTargetWidth as double?),
    albumHeaderBannerSize: identical(albumHeaderBannerSize, _topicScopeUnset)
        ? this.albumHeaderBannerSize
        : albumHeaderBannerSize as TopicHubCardSize?,
    albumTagGroupMultiAssign:
        albumTagGroupMultiAssign ?? this.albumTagGroupMultiAssign,
    albumGroupAsSubtopics: albumGroupAsSubtopics ?? this.albumGroupAsSubtopics,
    albumSubgroupCardStyle: sanitizeSubgroupCardStyle(
      albumSubgroupCardStyle ?? this.albumSubgroupCardStyle,
    ),
    albumSubgroupStyleTrigger:
        albumSubgroupStyleTrigger ?? this.albumSubgroupStyleTrigger,
    albumSubgroupCardStyleByKey: capStyleMap({
      for (final e
          in (albumSubgroupCardStyleByKey ?? this.albumSubgroupCardStyleByKey)
              .entries)
        if (e.key.trim().isNotEmpty)
          e.key.trim(): sanitizeSubgroupCardStyle(e.value),
    }),
    albumInlineGroupWorkStyleByKey: capStyleMap({
      for (final e
          in (albumInlineGroupWorkStyleByKey ??
                  this.albumInlineGroupWorkStyleByKey)
              .entries)
        if (e.key.trim().isNotEmpty)
          e.key.trim(): sanitizeAlbumWorkCardStyle(e.value),
    }),
    hubWorkCountThresholds: normalizeTopicHubWorkCountThresholds(
      hubWorkCountThresholds ?? this.hubWorkCountThresholds,
    ),
    directoryColumns: sanitizeTopicDirectoryColumns(
      directoryColumns ?? this.directoryColumns,
    ),
    directoryShowCovers: directoryShowCovers ?? this.directoryShowCovers,
    showHubGroupIndexBar: identical(showHubGroupIndexBar, _topicScopeUnset)
        ? this.showHubGroupIndexBar
        : showHubGroupIndexBar as bool?,
    albumDirectoryColumns: sanitizeTopicDirectoryColumns(
      albumDirectoryColumns ?? this.albumDirectoryColumns,
    ),
    albumDirectoryShowCovers:
        albumDirectoryShowCovers ?? this.albumDirectoryShowCovers,
    albumShowGroupIndexBar: identical(albumShowGroupIndexBar, _topicScopeUnset)
        ? this.albumShowGroupIndexBar
        : albumShowGroupIndexBar as bool?,
    topicAutoMerge: topicAutoMerge ?? this.topicAutoMerge,
    topicAutoMergeByNav: {
      for (final e
          in (topicAutoMergeByNav ?? this.topicAutoMergeByNav).entries)
        if (_validTopicAutoMergeNavKeys.contains(e.key)) e.key: e.value,
    },
  );

  Map<String, dynamic> toJson() => {
    'includeFavorites': includeFavorites,
    'includeHistoryAndStats': includeHistoryAndStats,
    'includeDetailViewed': includeDetailViewed,
    'includeListPassBy': includeListPassBy,
    'includeReviewed': includeReviewed,
    'dimension': dimension,
    'minItemsPerTopic': minItemsPerTopic.clamp(1, 50),
    'excludedTags': excludedTags,
    'pinnedTopicIds': pinnedTopicIds,
    'titleClean': titleClean.toJson(),
    if (minItemsPerAuthor != null)
      'minItemsPerAuthor': minItemsPerAuthor!.clamp(1, 50),
    'minItemsByParent': {
      for (final e in minItemsByParent.entries)
        if (e.key.trim().isNotEmpty) e.key.trim(): e.value.clamp(1, 50),
    },
    'disabledParents': disabledParents,
    'excludedAlbumIds': excludedAlbumIds,
    // Raw source keys are preserved verbatim, including sources
    // that are not currently installed.
    'sourceOverrides': {
      for (final e in sourceOverrides.entries)
        if (e.key.isNotEmpty) e.key: e.value.toJson(),
    },
    'refreshHomeShelfOnEnter': refreshHomeShelfOnEnter,
    // Raw source keys preserved verbatim, including uninstalled ones.
    'pinnedSourceKeys': pinnedSourceKeys,
    'pinnedCoverByAlbumId': {
      for (final e in pinnedCoverByAlbumId.entries)
        if (e.key.isNotEmpty && e.value.isNotEmpty) e.key: e.value,
    },
    'networkFavoriteSnapshotEnabled': networkFavoriteSnapshotEnabled,
    'hubCardStyle': sanitizeHubCardStyle(hubCardStyle).name,
    'hubCardSize': hubCardSize.name,
    'hubHiddenSourceKeys': hubHiddenSourceKeys,
    'hubHiddenParentSelectors': [
      for (final e in hubHiddenParentSelectors) e.toJson(),
    ],
    'showWorkTitlesOnTopicCards': showWorkTitlesOnTopicCards,
    'previewPriority': previewPriority.name,
    'deduplicateTopicCovers': deduplicateTopicCovers,
    // Group keys preserved verbatim (parent names may contain
    // spaces); only empty keys are dropped.
    'hubLayoutByGroup': {
      for (final e in hubLayoutByGroup.entries)
        if (e.key.isNotEmpty) e.key: e.value.toJson(),
    },
    'hubAutoStyleByGroup': hubAutoStyleByGroup,
    'discoverMode': discoverMode.name,
    'discoverPortalEnabled': discoverPortalEnabled,
    'discoverRandomness': discoverRandomness.name,
    'discoverHeroCount': discoverHeroCount.clamp(3, 8),
    'albumWorkCardStyle': sanitizeAlbumWorkCardStyle(albumWorkCardStyle).name,
    'albumWorkCardSize': albumWorkCardSize.name,
    'albumWorkMetaMode': albumWorkMetaMode.name,
    'albumWorkGroupBy': albumWorkGroupBy.name,
    'albumWorkDefaultSort': albumWorkDefaultSort.name,
    'albumShowCoverBadges': albumShowCoverBadges,
    'albumAutoAdaptByTopic': albumAutoAdaptByTopic,
    'albumViewById': {
      for (final e in pruneAlbumViewOverrides(albumViewById).entries)
        e.key: e.value.toJson(),
    },
    'albumShowHeaderBanner': albumShowHeaderBanner,
    'albumShowStatsPanel': albumShowStatsPanel,
    'albumStatsPanelPlacement': albumStatsPanelPlacement.name,
    'albumHeaderStyle': albumHeaderStyle.name,
    'albumStatsStyle': albumStatsStyle.name,
    'albumStatsPerspective': albumStatsPerspective.toValue(),
    'smartViewMode': smartViewMode.name,
    'sectionStyleById': {
      for (final e in sectionStyleById.entries)
        if (e.key.trim().isNotEmpty)
          e.key.trim(): sanitizeHubCardStyle(e.value).name,
    },
    'albumDenoiseShallowProgress': albumDenoiseShallowProgress,
    'showTranslatedTags': showTranslatedTags,
    'hubGroupingMode': hubGroupingMode.name,
    'hubGroupingModeByNav': {
      for (final e in hubGroupingModeByNav.entries)
        if (e.key.trim().isNotEmpty) e.key.trim(): e.value.name,
    },
    if (hubAlbumSortByNav.isNotEmpty)
      'hubAlbumSortByNav': {
        for (final e in hubAlbumSortByNav.entries)
          if (e.key.trim().isNotEmpty) e.key.trim(): e.value.toValue(),
      },
    if (hubVisualPreset != TopicHubVisualPreset.classic)
      'hubVisualPreset': hubVisualPreset.toValue(),
    if (hubVisualPresetByNav.isNotEmpty)
      'hubVisualPresetByNav': {
        for (final e in hubVisualPresetByNav.entries)
          if (e.key.trim().isNotEmpty) e.key.trim(): e.value.toValue(),
      },
    'discoverWeights': discoverWeights.toJson(),
    if (homeShelfWeights != null)
      'homeShelfWeights': homeShelfWeights!.toJson(),
    'hubWeightedCoverSlices': hubWeightedCoverSlices,
    'followConfig': followConfig.toJson(),
    'smartPriority': smartPriority.toValue(),
    'groupFeaturedAsSeparateTier': groupFeaturedAsSeparateTier,
    'mergeSmallTopicsInGrouping': mergeSmallTopicsInGrouping,
    'mixedSizeGridInGrouping': mixedSizeGridInGrouping,
    if (clampAlbumWorkCardTargetWidth(albumWorkCardTargetWidth) != null)
      'albumWorkCardTargetWidth': clampAlbumWorkCardTargetWidth(
        albumWorkCardTargetWidth,
      ),
    if (albumHeaderBannerSize != null)
      'albumHeaderBannerSize': albumHeaderBannerSize!.name,
    'albumTagGroupMultiAssign': albumTagGroupMultiAssign,
    'albumGroupAsSubtopics': albumGroupAsSubtopics,
    'albumSubgroupCardStyle': sanitizeSubgroupCardStyle(
      albumSubgroupCardStyle,
    ).name,
    'albumSubgroupStyleTrigger': albumSubgroupStyleTrigger.toValue(),
    'albumSubgroupCardStyleByKey': {
      for (final e in capStyleMap(albumSubgroupCardStyleByKey).entries)
        if (e.key.trim().isNotEmpty)
          e.key.trim(): sanitizeSubgroupCardStyle(e.value).name,
    },
    'albumInlineGroupWorkStyleByKey': {
      for (final e in capStyleMap(albumInlineGroupWorkStyleByKey).entries)
        if (e.key.trim().isNotEmpty)
          e.key.trim(): sanitizeAlbumWorkCardStyle(e.value).name,
    },
    if (hubWorkCountThresholds.isNotEmpty)
      'hubWorkCountThresholds': normalizeTopicHubWorkCountThresholds(
        hubWorkCountThresholds,
      ),
    if (directoryColumns != 0)
      'directoryColumns': sanitizeTopicDirectoryColumns(directoryColumns),
    'directoryShowCovers': directoryShowCovers,
    if (showHubGroupIndexBar != null)
      'showHubGroupIndexBar': showHubGroupIndexBar,
    if (albumDirectoryColumns != 0)
      'albumDirectoryColumns': sanitizeTopicDirectoryColumns(
        albumDirectoryColumns,
      ),
    'albumDirectoryShowCovers': albumDirectoryShowCovers,
    if (albumShowGroupIndexBar != null)
      'albumShowGroupIndexBar': albumShowGroupIndexBar,
    if (!topicAutoMerge.isDefault) 'topicAutoMerge': topicAutoMerge.toJson(),
    if (topicAutoMergeByNav.isNotEmpty)
      'topicAutoMergeByNav': {
        for (final e in topicAutoMergeByNav.entries)
          if (_validTopicAutoMergeNavKeys.contains(e.key))
            e.key: e.value.toJson(),
      },
  };

  static TopicScopeConfig fromJson(dynamic raw) {
    if (raw is! Map) return const TopicScopeConfig();
    List<String> strings(dynamic v) => v is List
        ? [
            for (final e in v)
              if ('$e'.trim().isNotEmpty) '$e'.trim(),
          ]
        : const [];
    Map<String, int> intMap(dynamic v) => v is Map
        ? {
            for (final e in v.entries)
              if ('${e.key}'.trim().isNotEmpty && e.value is num)
                '${e.key}'.trim(): (e.value as num).toInt().clamp(1, 50),
          }
        : const {};
    Map<String, TopicSourceOverride> overrideMap(dynamic v) => v is Map
        ? {
            for (final e in v.entries)
              if ('${e.key}'.isNotEmpty)
                '${e.key}': TopicSourceOverride.fromJson(e.value),
          }
        : const {};
    Map<String, TopicHubLayoutOverride> layoutMap(dynamic v) => v is Map
        ? {
            for (final e in v.entries)
              if ('${e.key}'.isNotEmpty &&
                  TopicHubLayoutOverride.fromJson(e.value) != null)
                '${e.key}': TopicHubLayoutOverride.fromJson(e.value)!,
          }
        : const {};
    Map<String, String> stringMap(dynamic v) => v is Map
        ? {
            for (final e in v.entries)
              if ('${e.key}'.isNotEmpty && '${e.value}'.isNotEmpty)
                '${e.key}': '${e.value}',
          }
        : const {};
    Map<String, TopicHubCardStyle> sectionStyleMap(dynamic v) => v is Map
        ? {
            for (final e in v.entries)
              if ('${e.key}'.trim().isNotEmpty &&
                  TopicHubCardStyle.values.any((s) => s.name == e.value))
                '${e.key}'.trim(): sanitizeHubCardStyle(
                  TopicHubCardStyle.values.firstWhere((s) => s.name == e.value),
                ),
          }
        : const {};
    Map<String, TopicHubCardStyle> styleMap(
      dynamic v,
      TopicHubCardStyle Function(TopicHubCardStyle) sanitize,
    ) => v is Map
        ? {
            for (final e in v.entries)
              if ('${e.key}'.trim().isNotEmpty &&
                  TopicHubCardStyle.values.any((s) => s.name == e.value))
                '${e.key}'.trim(): sanitize(
                  TopicHubCardStyle.values.firstWhere((s) => s.name == e.value),
                ),
          }
        : const {};
    Map<String, TopicHubGroupingMode> groupingModeMap(dynamic v) => v is Map
        ? {
            for (final e in v.entries)
              if ('${e.key}'.trim().isNotEmpty &&
                  TopicHubGroupingMode.values.any((m) => m.name == e.value))
                '${e.key}'.trim(): TopicHubGroupingMode.values.firstWhere(
                  (m) => m.name == e.value,
                ),
          }
        : const {};
    Map<String, TopicAlbumViewOverride> albumViewMap(dynamic v) => v is Map
        ? pruneAlbumViewOverrides({
            for (final e in v.entries)
              if ('${e.key}'.isNotEmpty &&
                  TopicAlbumViewOverride.fromJson(e.value) != null)
                '${e.key}': TopicAlbumViewOverride.fromJson(e.value)!,
          })
        : const {};
    final authorMin = raw['minItemsPerAuthor'];
    return TopicScopeConfig(
      includeFavorites: raw['includeFavorites'] != false,
      includeHistoryAndStats: raw['includeHistoryAndStats'] != false,
      includeDetailViewed: raw['includeDetailViewed'] != false,
      includeListPassBy: raw['includeListPassBy'] == true,
      includeReviewed: raw['includeReviewed'] != false,
      // Missing/empty dimension (pre-TopicSourceFix saves) defaults
      // to 'all'; an explicitly stored 'genre' is preserved and can
      // be switched in the Topic Hub scope dialog.
      dimension: (raw['dimension']?.toString().trim().isNotEmpty ?? false)
          ? raw['dimension'].toString().trim()
          : 'all',
      minItemsPerTopic: ((raw['minItemsPerTopic'] as num?)?.toInt() ?? 2).clamp(
        1,
        50,
      ),
      excludedTags: strings(raw['excludedTags']),
      pinnedTopicIds: strings(raw['pinnedTopicIds']),
      titleClean: TitleCleanConfig.fromJson(raw['titleClean']),
      minItemsPerAuthor: authorMin is num
          ? authorMin.toInt().clamp(1, 50)
          : null,
      minItemsByParent: intMap(raw['minItemsByParent']),
      disabledParents: strings(raw['disabledParents']),
      excludedAlbumIds: strings(raw['excludedAlbumIds']),
      sourceOverrides: overrideMap(raw['sourceOverrides']),
      refreshHomeShelfOnEnter: raw['refreshHomeShelfOnEnter'] != false,
      pinnedSourceKeys: strings(raw['pinnedSourceKeys']),
      pinnedCoverByAlbumId: stringMap(raw['pinnedCoverByAlbumId']),
      networkFavoriteSnapshotEnabled:
          raw['networkFavoriteSnapshotEnabled'] != false,
      hubCardStyle: sanitizeHubCardStyle(
        TopicHubCardStyle.values.firstWhere(
          (e) => e.name == raw['hubCardStyle'],
          orElse: () => TopicHubCardStyle.detailedList,
        ),
      ),
      hubCardSize: TopicHubCardSize.values.firstWhere(
        (e) => e.name == raw['hubCardSize'],
        orElse: () => TopicHubCardSize.standard,
      ),
      hubHiddenSourceKeys: strings(raw['hubHiddenSourceKeys']),
      hubHiddenParentSelectors: TopicParentSelector.listFromJson(
        raw['hubHiddenParentSelectors'],
      ),
      showWorkTitlesOnTopicCards: raw['showWorkTitlesOnTopicCards'] == true,
      previewPriority: TopicPreviewPriority.values.firstWhere(
        (e) => e.name == raw['previewPriority'],
        orElse: () => TopicPreviewPriority.readingWeight,
      ),
      deduplicateTopicCovers: raw['deduplicateTopicCovers'] != false,
      hubLayoutByGroup: layoutMap(raw['hubLayoutByGroup']),
      hubAutoStyleByGroup: raw['hubAutoStyleByGroup'] == true,
      discoverMode: TopicDiscoverMode.values.firstWhere(
        (e) => e.name == raw['discoverMode'],
        orElse: () => raw['discoverPortalEnabled'] == false
            ? TopicDiscoverMode.list
            : TopicDiscoverMode.portal,
      ),
      discoverRandomness: TopicDiscoverRandomness.values.firstWhere(
        (e) => e.name == raw['discoverRandomness'],
        orElse: () => TopicDiscoverRandomness.balanced,
      ),
      discoverHeroCount: ((raw['discoverHeroCount'] as num?)?.toInt() ?? 5)
          .clamp(3, 8),
      albumWorkCardStyle: sanitizeAlbumWorkCardStyle(
        TopicHubCardStyle.values.firstWhere(
          (e) => e.name == raw['albumWorkCardStyle'],
          orElse: () => TopicHubCardStyle.grid,
        ),
      ),
      albumWorkCardSize: TopicHubCardSize.values.firstWhere(
        (e) => e.name == raw['albumWorkCardSize'],
        orElse: () => TopicHubCardSize.standard,
      ),
      albumWorkMetaMode: TopicWorkMetaMode.values.firstWhere(
        (e) => e.name == raw['albumWorkMetaMode'],
        orElse: () => TopicWorkMetaMode.autoByTopic,
      ),
      albumWorkGroupBy: TopicAlbumGroupBy.values.firstWhere(
        (e) => e.name == raw['albumWorkGroupBy'],
        orElse: () => TopicAlbumGroupBy.none,
      ),
      albumWorkDefaultSort: TopicAlbumSort.values.firstWhere(
        (e) => e.name == raw['albumWorkDefaultSort'],
        orElse: () => TopicAlbumSort.recommended,
      ),
      albumShowCoverBadges: raw['albumShowCoverBadges'] != false,
      albumAutoAdaptByTopic: raw['albumAutoAdaptByTopic'] != false,
      albumViewById: albumViewMap(raw['albumViewById']),
      albumShowHeaderBanner: raw['albumShowHeaderBanner'] == true,
      albumShowStatsPanel: raw['albumShowStatsPanel'] == true,
      albumStatsPanelPlacement: TopicStatsPanelPlacement.values.firstWhere(
        (e) => e.name == raw['albumStatsPanelPlacement'],
        orElse: () => TopicStatsPanelPlacement.auto,
      ),
      albumHeaderStyle: TopicAlbumHeaderStyle.values.firstWhere(
        (e) => e.name == raw['albumHeaderStyle'],
        orElse: () => TopicAlbumHeaderStyle.auto,
      ),
      albumStatsStyle: TopicAlbumStatsStyle.values.firstWhere(
        (e) => e.name == raw['albumStatsStyle'],
        orElse: () => TopicAlbumStatsStyle.auto,
      ),
      albumStatsPerspective: TopicAlbumStatsPerspective.fromString(
        raw['albumStatsPerspective'],
      ),
      smartViewMode: TopicSmartViewMode.values.firstWhere(
        (e) => e.name == raw['smartViewMode'],
        orElse: () => TopicSmartViewMode.workbench,
      ),
      sectionStyleById: sectionStyleMap(raw['sectionStyleById']),
      albumDenoiseShallowProgress: raw['albumDenoiseShallowProgress'] != false,
      showTranslatedTags: raw['showTranslatedTags'] != false,
      hubGroupingMode: TopicHubGroupingMode.values.firstWhere(
        (e) => e.name == raw['hubGroupingMode'],
        orElse: () => TopicHubGroupingMode.smart,
      ),
      hubGroupingModeByNav: groupingModeMap(raw['hubGroupingModeByNav']),
      hubAlbumSortByNav: parseTopicHubAlbumSortMap(raw['hubAlbumSortByNav']),
      hubVisualPreset: TopicHubVisualPreset.fromString(raw['hubVisualPreset']),
      hubVisualPresetByNav: parseTopicHubVisualPresetMap(
        raw['hubVisualPresetByNav'],
      ),
      discoverWeights: TopicDiscoverWeights.fromJson(raw['discoverWeights']),
      homeShelfWeights: raw['homeShelfWeights'] is Map
          ? TopicDiscoverWeights.fromJson(raw['homeShelfWeights'])
          : null,
      hubWeightedCoverSlices: raw['hubWeightedCoverSlices'] == true,
      followConfig: TopicFollowConfig.fromJson(raw['followConfig']),
      smartPriority: TopicSmartPriority.fromString(raw['smartPriority']),
      groupFeaturedAsSeparateTier: raw['groupFeaturedAsSeparateTier'] != false,
      mergeSmallTopicsInGrouping: raw['mergeSmallTopicsInGrouping'] != false,
      mixedSizeGridInGrouping: raw['mixedSizeGridInGrouping'] == true,
      albumWorkCardTargetWidth: clampAlbumWorkCardTargetWidth(
        raw['albumWorkCardTargetWidth'] is num
            ? (raw['albumWorkCardTargetWidth'] as num).toDouble()
            : null,
      ),
      albumHeaderBannerSize:
          TopicHubCardSize.values.firstWhere(
                    (e) => e.name == raw['albumHeaderBannerSize'],
                    orElse: () => TopicHubCardSize.standard,
                  ) ==
                  TopicHubCardSize.standard &&
              raw['albumHeaderBannerSize'] != TopicHubCardSize.standard.name
          ? null
          : TopicHubCardSize.values.firstWhere(
              (e) => e.name == raw['albumHeaderBannerSize'],
              orElse: () => TopicHubCardSize.standard,
            ),
      albumTagGroupMultiAssign: raw['albumTagGroupMultiAssign'] == true,
      albumGroupAsSubtopics: raw['albumGroupAsSubtopics'] == true,
      albumSubgroupCardStyle: sanitizeSubgroupCardStyle(
        TopicHubCardStyle.values.firstWhere(
          (e) => e.name == raw['albumSubgroupCardStyle'],
          orElse: () => TopicHubCardStyle.auto,
        ),
      ),
      albumSubgroupStyleTrigger: TopicSubgroupStyleTrigger.fromString(
        raw['albumSubgroupStyleTrigger'],
      ),
      albumSubgroupCardStyleByKey: capStyleMap(
        styleMap(raw['albumSubgroupCardStyleByKey'], sanitizeSubgroupCardStyle),
      ),
      albumInlineGroupWorkStyleByKey: capStyleMap(
        styleMap(
          raw['albumInlineGroupWorkStyleByKey'],
          sanitizeAlbumWorkCardStyle,
        ),
      ),
      hubWorkCountThresholds: raw['hubWorkCountThresholds'] is List
          ? normalizeTopicHubWorkCountThresholds([
              for (final e in raw['hubWorkCountThresholds'] as List)
                if (e is num && e.toDouble().isFinite) e.toInt(),
            ])
          : const [],
      directoryColumns:
          raw['directoryColumns'] is num &&
              (raw['directoryColumns'] as num).toDouble().isFinite
          ? sanitizeTopicDirectoryColumns(
              (raw['directoryColumns'] as num).toInt(),
            )
          : 0,
      directoryShowCovers: raw['directoryShowCovers'] != false,
      showHubGroupIndexBar: raw['showHubGroupIndexBar'] is bool
          ? raw['showHubGroupIndexBar'] as bool
          : null,
      albumDirectoryColumns:
          raw['albumDirectoryColumns'] is num &&
              (raw['albumDirectoryColumns'] as num).toDouble().isFinite
          ? sanitizeTopicDirectoryColumns(
              (raw['albumDirectoryColumns'] as num).toInt(),
            )
          : 0,
      albumDirectoryShowCovers: raw['albumDirectoryShowCovers'] != false,
      albumShowGroupIndexBar: raw['albumShowGroupIndexBar'] is bool
          ? raw['albumShowGroupIndexBar'] as bool
          : null,
      topicAutoMerge: TopicAutoMergeConfig.fromJson(raw['topicAutoMerge']),
      topicAutoMergeByNav: parseTopicAutoMergeByNavMap(
        raw['topicAutoMergeByNav'],
      ),
    );
  }
}

/// Normalize custom work-count bucket thresholds: drop `<= 0`, deduplicate,
/// and sort ascending (e.g. `[50, 10, 20, 10, 0, -3]` -> `[10, 20, 50]`).
List<int> normalizeTopicHubWorkCountThresholds(Iterable<int> raw) {
  final unique = <int>{
    for (final v in raw)
      if (v > 0) v,
  };
  final out = unique.toList()..sort();
  return out;
}

/// Clamp manual directory column override to `0..4` (`0` = responsive auto).
int sanitizeTopicDirectoryColumns(int? raw) =>
    raw == null ? 0 : raw.clamp(0, 4);

int _clampTopicAutoMergeMaxSourceWorkCount(int value) => value.clamp(1, 100);
int _clampTopicAutoMergeTargetMaxWorks(int value) => value.clamp(2, 500);
int _clampTopicAutoMergeMaxMembersPerMerge(int value) =>
    value <= 0 ? 0 : value.clamp(2, 50);

String _sanitizeManualMergedTopicNavScope(Object? raw) {
  if (raw is! String) return '';
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  return switch (trimmed) {
    'nav:tag' ||
    'nav:author' ||
    'nav:custom' ||
    'nav:smart' ||
    'nav:discover' ||
    'nav:follow' => trimmed,
    _ => '',
  };
}

List<String> _normalizeManualMergedTopicMemberIds(Iterable<dynamic> raw) {
  final seen = <String>{};
  final out = <String>[];
  for (final item in raw) {
    if (item is! String) continue;
    final id = item.trim();
    if (id.isEmpty) continue;
    if (seen.add(id)) out.add(id);
  }
  return out;
}

/// Auto-merge rules for topic-level merging (Phase 14-8a).
/// Pure, immutable configuration; disabled by default for zero regression.
class TopicAutoMergeConfig {
  final bool enabled;
  final int maxSourceWorkCount;
  final int targetMaxWorks;
  final int maxMembersPerMerge;
  final bool allowCrossSource;

  const TopicAutoMergeConfig({
    this.enabled = false,
    this.maxSourceWorkCount = 5,
    this.targetMaxWorks = 50,
    this.maxMembersPerMerge = 0,
    this.allowCrossSource = false,
  });

  bool get isDefault =>
      !enabled &&
      _clampTopicAutoMergeMaxSourceWorkCount(maxSourceWorkCount) == 5 &&
      _clampTopicAutoMergeTargetMaxWorks(targetMaxWorks) == 50 &&
      _clampTopicAutoMergeMaxMembersPerMerge(maxMembersPerMerge) == 0 &&
      !allowCrossSource;

  TopicAutoMergeConfig copyWith({
    bool? enabled,
    int? maxSourceWorkCount,
    int? targetMaxWorks,
    int? maxMembersPerMerge,
    bool? allowCrossSource,
  }) => TopicAutoMergeConfig(
    enabled: enabled ?? this.enabled,
    maxSourceWorkCount: _clampTopicAutoMergeMaxSourceWorkCount(
      maxSourceWorkCount ?? this.maxSourceWorkCount,
    ),
    targetMaxWorks: _clampTopicAutoMergeTargetMaxWorks(
      targetMaxWorks ?? this.targetMaxWorks,
    ),
    maxMembersPerMerge: _clampTopicAutoMergeMaxMembersPerMerge(
      maxMembersPerMerge ?? this.maxMembersPerMerge,
    ),
    allowCrossSource: allowCrossSource ?? this.allowCrossSource,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'maxSourceWorkCount': _clampTopicAutoMergeMaxSourceWorkCount(
      maxSourceWorkCount,
    ),
    'targetMaxWorks': _clampTopicAutoMergeTargetMaxWorks(targetMaxWorks),
    'maxMembersPerMerge': _clampTopicAutoMergeMaxMembersPerMerge(
      maxMembersPerMerge,
    ),
    'allowCrossSource': allowCrossSource,
  };

  static TopicAutoMergeConfig fromJson(dynamic raw) {
    if (raw is! Map) return const TopicAutoMergeConfig();
    int? finiteInt(dynamic v) =>
        v is num && v.toDouble().isFinite ? v.toInt() : null;
    final rawMaxSource = finiteInt(raw['maxSourceWorkCount']);
    final rawTargetMax = finiteInt(raw['targetMaxWorks']);
    final rawMaxMembers = finiteInt(raw['maxMembersPerMerge']);
    return TopicAutoMergeConfig(
      enabled: raw['enabled'] == true,
      maxSourceWorkCount: _clampTopicAutoMergeMaxSourceWorkCount(
        rawMaxSource ?? 5,
      ),
      targetMaxWorks: _clampTopicAutoMergeTargetMaxWorks(rawTargetMax ?? 50),
      maxMembersPerMerge: _clampTopicAutoMergeMaxMembersPerMerge(
        rawMaxMembers ?? 0,
      ),
      allowCrossSource: raw['allowCrossSource'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TopicAutoMergeConfig &&
          other.enabled == enabled &&
          other.maxSourceWorkCount == maxSourceWorkCount &&
          other.targetMaxWorks == targetMaxWorks &&
          other.maxMembersPerMerge == maxMembersPerMerge &&
          other.allowCrossSource == allowCrossSource;

  @override
  int get hashCode => Object.hash(
    enabled,
    maxSourceWorkCount,
    targetMaxWorks,
    maxMembersPerMerge,
    allowCrossSource,
  );
}

/// User-defined manual merged topic group persisted independently (Phase 14-8a).
class ManualMergedTopicGroup {
  final String id;
  final String? customTitle;
  final String navScope;
  final List<String> memberAlbumIds;
  final int createdAtMs;
  final int updatedAtMs;

  const ManualMergedTopicGroup({
    required this.id,
    this.customTitle,
    this.navScope = '',
    required this.memberAlbumIds,
    this.createdAtMs = 0,
    this.updatedAtMs = 0,
  });

  ManualMergedTopicGroup copyWith({
    String? id,
    Object? customTitle = _topicScopeUnset,
    String? navScope,
    List<String>? memberAlbumIds,
    int? createdAtMs,
    int? updatedAtMs,
  }) => ManualMergedTopicGroup(
    id: (id ?? this.id).trim(),
    customTitle: identical(customTitle, _topicScopeUnset)
        ? this.customTitle
        : (customTitle is String && customTitle.trim().isNotEmpty
              ? customTitle.trim()
              : null),
    navScope: _sanitizeManualMergedTopicNavScope(navScope ?? this.navScope),
    memberAlbumIds: _normalizeManualMergedTopicMemberIds(
      memberAlbumIds ?? this.memberAlbumIds,
    ),
    createdAtMs: math.max(0, createdAtMs ?? this.createdAtMs),
    updatedAtMs: math.max(0, updatedAtMs ?? this.updatedAtMs),
  );

  Map<String, dynamic> toJson() {
    final cleanTitle = customTitle?.trim();
    final cleanNav = _sanitizeManualMergedTopicNavScope(navScope);
    return {
      'id': id.trim(),
      if (cleanTitle != null && cleanTitle.isNotEmpty)
        'customTitle': cleanTitle,
      if (cleanNav.isNotEmpty) 'navScope': cleanNav,
      'memberAlbumIds': _normalizeManualMergedTopicMemberIds(memberAlbumIds),
      'createdAtMs': math.max(0, createdAtMs),
      'updatedAtMs': math.max(0, updatedAtMs),
    };
  }

  static ManualMergedTopicGroup? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = raw['id'] is String ? (raw['id'] as String).trim() : '';
    if (id.isEmpty) return null;
    final rawTitle = raw['customTitle'];
    final customTitle = rawTitle is String && rawTitle.trim().isNotEmpty
        ? rawTitle.trim()
        : null;
    final memberIds = raw['memberAlbumIds'] is List
        ? _normalizeManualMergedTopicMemberIds(raw['memberAlbumIds'] as List)
        : const <String>[];
    int safeMs(dynamic v) =>
        v is num && v.toDouble().isFinite ? math.max(0, v.toInt()) : 0;
    return ManualMergedTopicGroup(
      id: id,
      customTitle: customTitle,
      navScope: _sanitizeManualMergedTopicNavScope(raw['navScope']),
      memberAlbumIds: memberIds,
      createdAtMs: safeMs(raw['createdAtMs']),
      updatedAtMs: safeMs(raw['updatedAtMs']),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ManualMergedTopicGroup) return false;
    if (other.id != id ||
        other.customTitle != customTitle ||
        other.navScope != navScope ||
        other.createdAtMs != createdAtMs ||
        other.updatedAtMs != updatedAtMs ||
        other.memberAlbumIds.length != memberAlbumIds.length) {
      return false;
    }
    for (var i = 0; i < memberAlbumIds.length; i++) {
      if (other.memberAlbumIds[i] != memberAlbumIds[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    id,
    customTitle,
    navScope,
    Object.hashAll(memberAlbumIds),
    createdAtMs,
    updatedAtMs,
  );
}

/// Per-nav grouping mode resolution: nav override wins, otherwise
/// the global [TopicScopeConfig.hubGroupingMode].
TopicHubGroupingMode resolveTopicHubGroupingMode(
  TopicScopeConfig scope,
  String navGroupKey,
) => scope.hubGroupingModeByNav[navGroupKey] ?? scope.hubGroupingMode;

/// Per-nav hub album sort resolution; defaults to [TopicHubAlbumSort.recommended].
TopicHubAlbumSort resolveTopicHubAlbumSort(
  TopicScopeConfig scope,
  String navGroupKey,
) => scope.hubAlbumSortByNav[navGroupKey] ?? TopicHubAlbumSort.recommended;

/// Per-nav Hub visual preset resolution: nav override wins, else global preset.
TopicHubVisualPreset resolveTopicHubVisualPreset(
  TopicScopeConfig scope,
  String navGroupKey,
) => scope.hubVisualPresetByNav[navGroupKey] ?? scope.hubVisualPreset;

const Set<String> _validTopicAutoMergeNavKeys = {
  'nav:custom',
  'nav:tag',
  'nav:author',
};

/// Safe parser for persisted `topicAutoMergeByNav` maps; drops invalid keys
/// and non-Map values.
Map<String, TopicAutoMergeConfig> parseTopicAutoMergeByNavMap(dynamic raw) {
  if (raw is! Map) return const {};
  final out = <String, TopicAutoMergeConfig>{};
  for (final e in raw.entries) {
    final key = '${e.key}'.trim();
    if (!_validTopicAutoMergeNavKeys.contains(key)) continue;
    if (e.value is! Map) continue;
    out[key] = TopicAutoMergeConfig.fromJson(e.value);
  }
  return out;
}

/// Per-nav topic-level auto-merge resolution: nav override wins, else global.
TopicAutoMergeConfig resolveTopicAutoMergeConfig(
  TopicScopeConfig scope,
  String navGroupKey,
) => scope.topicAutoMergeByNav[navGroupKey] ?? scope.topicAutoMerge;

/// Recommended card style for a visual preset (Phase 14-3a).
/// - [TopicHubVisualPreset.bookshelf] -> standard 3:4 [TopicHubCardStyle.grid]
/// - [TopicHubVisualPreset.directory] -> dense [TopicHubCardStyle.compactList]
/// - [TopicHubVisualPreset.classic] / [TopicHubVisualPreset.bento] -> `null`
TopicHubCardStyle? presetRecommendedHubStyle(TopicHubVisualPreset preset) =>
    switch (preset) {
      TopicHubVisualPreset.bookshelf => TopicHubCardStyle.grid,
      TopicHubVisualPreset.directory => TopicHubCardStyle.compactList,
      TopicHubVisualPreset.classic || TopicHubVisualPreset.bento => null,
    };

/// Resolves effective section card style with strict precedence:
/// `sectionStyleById[sectionStyleId]` > `hubVisualPreset` > `fallback`.
TopicHubCardStyle resolveTopicSectionEffectiveStyle(
  TopicScopeConfig scope, {
  required String sectionStyleId,
  required String navGroupKey,
  required TopicHubCardStyle fallback,
}) {
  final override = scope.sectionStyleById[sectionStyleId];
  if (override != null) return sanitizeHubCardStyle(override);
  final presetStyle = presetRecommendedHubStyle(
    resolveTopicHubVisualPreset(scope, navGroupKey),
  );
  if (presetStyle != null) return sanitizeHubCardStyle(presetStyle);
  return sanitizeHubCardStyle(fallback);
}

/// Returns a copy of [scope] with all per-section style overrides cleared so
/// switching visual presets (e.g. to Bento) is not blocked by old overrides.
TopicScopeConfig clearTopicSectionStyleOverrides(TopicScopeConfig scope) =>
    scope.copyWith(sectionStyleById: const {});

/// Resolves an independent persisted style key for a grouped section.
/// Manual buckets (excluding `wc:small` and `wc:single`, which always render
/// as compact showcase cards) receive per-bucket keys (`group:bucket:<id>`) so
/// overriding one bucket never mutates sibling buckets; all other sections keep
/// their historic `sectionStyleId`.
String resolveTopicGroupSectionStyleKey(TopicHubGroupSection section) {
  if (section.kind == TopicHubGroupSectionKind.manualBucket &&
      section.id != 'wc:small' &&
      section.id != 'wc:single') {
    return 'group:bucket:${section.id}';
  }
  return section.sectionStyleId ?? 'group:standard';
}

/// Resolves an explicit user override for [section], preferring the section's
/// independent style key (`group:bucket:<id>` for manual buckets) and falling
/// back to the legacy shared `section.sectionStyleId` (e.g. `group:standard`).
TopicHubCardStyle? resolveTopicGroupSectionStyleOverride(
  TopicScopeConfig scope,
  TopicHubGroupSection section,
) {
  final primaryKey = resolveTopicGroupSectionStyleKey(section);
  final primary = scope.sectionStyleById[primaryKey];
  if (primary != null) return sanitizeHubCardStyle(primary);
  final fallbackKey = section.sectionStyleId;
  if (fallbackKey != null && fallbackKey != primaryKey) {
    final fallback = scope.sectionStyleById[fallbackKey];
    if (fallback != null) return sanitizeHubCardStyle(fallback);
  }
  return null;
}

/// Chooses an automatic full-width horizontal card style (`verticalSliceStrip`
/// or `magazineSlanted`) when a multi-column grouped section only has 1-2
/// topics and would otherwise leave large blank trailing columns.
TopicHubCardStyle? resolveSparseSectionAutoStyle({
  required TopicHubGroupSection section,
  required TopicHubCardStyle baseStyle,
  required int normalColumns,
  required int maxPreviewCovers,
  required bool autoAdaptEnabled,
  required bool hasExplicitSectionOverride,
}) {
  if (!autoAdaptEnabled || hasExplicitSectionOverride) return null;
  if (section.kind == TopicHubGroupSectionKind.longTail ||
      section.kind == TopicHubGroupSectionKind.flat ||
      section.kind == TopicHubGroupSectionKind.compactShowcase ||
      section.kind == TopicHubGroupSectionKind.featured) {
    return null;
  }
  if (section.kind == TopicHubGroupSectionKind.manualBucket &&
      (section.id == 'wc:small' || section.id == 'wc:single')) {
    return null;
  }
  if (normalColumns < 2 ||
      section.albums.isEmpty ||
      section.albums.length >= normalColumns ||
      section.albums.length > 2) {
    return null;
  }
  final isSparselyBlankable = switch (baseStyle) {
    TopicHubCardStyle.grid ||
    TopicHubCardStyle.immersiveGrid ||
    TopicHubCardStyle.detailedList ||
    TopicHubCardStyle.compactList => true,
    _ => false,
  };
  if (!isSparselyBlankable) return null;
  return maxPreviewCovers >= 4
      ? TopicHubCardStyle.verticalSliceStrip
      : TopicHubCardStyle.magazineSlanted;
}

/// Automatic per-section style (Stage 8-TopicVisual-1), applied
/// only when [TopicScopeConfig.hubAutoStyleByGroup] is on and no
/// explicit parent/nav override exists.
TopicHubCardStyle? autoStyleForTopicNavGroup(String navGroupKey) =>
    switch (navGroupKey) {
      'nav:author' => TopicHubCardStyle.compactList,
      'nav:smart' => TopicHubCardStyle.timeline,
      'nav:tag' => TopicHubCardStyle.immersiveGrid,
      _ => null,
    };

/// Pure hub-layout resolution: parent override > nav override >
/// auto-by-section (opt-in) > global style/size. [isAuto] marks the
/// automatic layer; it is never an override.
({
  TopicHubCardStyle style,
  TopicHubCardSize size,
  bool isOverridden,
  String? activeGroupKey,
  bool isAuto,
})
resolveTopicHubLayout(
  TopicScopeConfig scope, {
  required String navGroupKey,
  String? parentGroupKey,
}) {
  if (parentGroupKey != null) {
    final parent = scope.hubLayoutByGroup[parentGroupKey];
    if (parent != null) {
      return (
        style: sanitizeHubCardStyle(parent.style),
        size: parent.size,
        isOverridden: true,
        activeGroupKey: parentGroupKey,
        isAuto: false,
      );
    }
  }
  final nav = scope.hubLayoutByGroup[navGroupKey];
  if (nav != null) {
    return (
      style: sanitizeHubCardStyle(nav.style),
      size: nav.size,
      isOverridden: true,
      activeGroupKey: navGroupKey,
      isAuto: false,
    );
  }
  if (scope.hubAutoStyleByGroup) {
    final auto = autoStyleForTopicNavGroup(navGroupKey);
    if (auto != null) {
      return (
        style: auto,
        size: scope.hubCardSize,
        isOverridden: false,
        activeGroupKey: null,
        isAuto: true,
      );
    }
  }
  return (
    style: sanitizeHubCardStyle(scope.hubCardStyle),
    size: scope.hubCardSize,
    isOverridden: false,
    activeGroupKey: null,
    isAuto: false,
  );
}

/// One comic's signals from every source, before alias merging.
class TopicSourceEntry {
  final String sourceKey;
  final String comicId;
  final bool inFavorite;
  final List<String> favoriteGroups;
  final String? favoriteAuthor;
  final String? historySubtitle;
  final List<String> favoriteTags;
  final bool inHistory;
  final bool hasProgress;
  final int? lastReadAtMs;
  final int totalReadSeconds;
  final ComicMetaRecord? meta;
  final Map<String, List<String>> rescueTags;
  final String? title;
  final String? cover;
  final int? historyEp;
  final int? historyPage;
  final int? historyMaxPage;
  final int? historyGroup;
  final Set<String> historyReadEpisode;

  /// When this comic was added to the local pool (epoch ms): local
  /// favorite time, network-favorite first-seen, or local-comic
  /// creation. Never metadata update time or history read time.
  final int? addedAtMs;
  final bool hasReview;
  final int commentCount;
  final int ratedCount;
  final int ratingSum;
  final int? lastCommentedAtMs;
  final String? lastCommentExcerpt;

  const TopicSourceEntry({
    required this.sourceKey,
    required this.comicId,
    this.inFavorite = false,
    this.favoriteGroups = const [],
    this.favoriteAuthor,
    this.historySubtitle,
    this.favoriteTags = const [],
    this.inHistory = false,
    this.hasProgress = false,
    this.lastReadAtMs,
    this.totalReadSeconds = 0,
    this.meta,
    this.rescueTags = const {},
    this.title,
    this.cover,
    this.historyEp,
    this.historyPage,
    this.historyMaxPage,
    this.historyGroup,
    this.historyReadEpisode = const {},
    this.addedAtMs,
    this.hasReview = false,
    this.commentCount = 0,
    this.ratedCount = 0,
    this.ratingSum = 0,
    this.lastCommentedAtMs,
    this.lastCommentExcerpt,
  });

  String get key => '$sourceKey@$comicId';
}

/// One logical work after cross-source alias merging.
class TopicWorkItem {
  final String workKey;
  final List<String> memberKeys;
  final String? title;
  final String? cover;
  final String? author;
  final bool inFavorite;
  final bool inHistory;
  final bool hasProgress;
  final int totalReadSeconds;
  final int maxSourceTier;
  final int? lastReadAtMs;
  final List<String> favoriteGroups;
  final Set<String> canonicalTags;
  final TopicReadProgress readProgress;
  final int revisitCount;

  /// Latest positive member [TopicSourceEntry.addedAtMs], or null.
  final int? addedAtMs;

  /// Precise history position from the single most-recent member
  /// (Stage 8-TopicPolish-3); never mixed across members.
  final int? historyEp;
  final int? historyPage;
  final int? historyMaxPage;

  /// Known chapter count, or null when unknown (never fabricated).
  final int? chapterCount;

  /// Reading-session chunk count merged before album building.
  final int sessionChunks;
  final int commentCount;
  final int ratedCount;
  final double? userRating;
  final int? lastCommentedAtMs;
  final String? lastCommentExcerpt;

  const TopicWorkItem({
    required this.workKey,
    required this.memberKeys,
    this.title,
    this.cover,
    this.author,
    this.inFavorite = false,
    this.inHistory = false,
    this.hasProgress = false,
    this.totalReadSeconds = 0,
    this.maxSourceTier = 0,
    this.lastReadAtMs,
    this.favoriteGroups = const [],
    this.canonicalTags = const {},
    this.readProgress = TopicReadProgress.unread,
    this.revisitCount = 0,
    this.addedAtMs,
    this.historyEp,
    this.historyPage,
    this.historyMaxPage,
    this.chapterCount,
    this.sessionChunks = 0,
    this.commentCount = 0,
    this.ratedCount = 0,
    this.userRating,
    this.lastCommentedAtMs,
    this.lastCommentExcerpt,
  });

  TopicWorkItem copyWith({
    String? workKey,
    List<String>? memberKeys,
    Object? title = _topicScopeUnset,
    Object? cover = _topicScopeUnset,
    Object? author = _topicScopeUnset,
    bool? inFavorite,
    bool? inHistory,
    bool? hasProgress,
    int? totalReadSeconds,
    int? maxSourceTier,
    Object? lastReadAtMs = _topicScopeUnset,
    List<String>? favoriteGroups,
    Set<String>? canonicalTags,
    TopicReadProgress? readProgress,
    int? revisitCount,
    Object? addedAtMs = _topicScopeUnset,
    Object? historyEp = _topicScopeUnset,
    Object? historyPage = _topicScopeUnset,
    Object? historyMaxPage = _topicScopeUnset,
    Object? chapterCount = _topicScopeUnset,
    int? sessionChunks,
    int? commentCount,
    int? ratedCount,
    Object? userRating = _topicScopeUnset,
    Object? lastCommentedAtMs = _topicScopeUnset,
    Object? lastCommentExcerpt = _topicScopeUnset,
  }) => TopicWorkItem(
    workKey: workKey ?? this.workKey,
    memberKeys: memberKeys ?? this.memberKeys,
    title: identical(title, _topicScopeUnset) ? this.title : title as String?,
    cover: identical(cover, _topicScopeUnset) ? this.cover : cover as String?,
    author: identical(author, _topicScopeUnset)
        ? this.author
        : author as String?,
    inFavorite: inFavorite ?? this.inFavorite,
    inHistory: inHistory ?? this.inHistory,
    hasProgress: hasProgress ?? this.hasProgress,
    totalReadSeconds: totalReadSeconds ?? this.totalReadSeconds,
    maxSourceTier: maxSourceTier ?? this.maxSourceTier,
    lastReadAtMs: identical(lastReadAtMs, _topicScopeUnset)
        ? this.lastReadAtMs
        : lastReadAtMs as int?,
    favoriteGroups: favoriteGroups ?? this.favoriteGroups,
    canonicalTags: canonicalTags ?? this.canonicalTags,
    readProgress: readProgress ?? this.readProgress,
    revisitCount: revisitCount ?? this.revisitCount,
    addedAtMs: identical(addedAtMs, _topicScopeUnset)
        ? this.addedAtMs
        : addedAtMs as int?,
    historyEp: identical(historyEp, _topicScopeUnset)
        ? this.historyEp
        : historyEp as int?,
    historyPage: identical(historyPage, _topicScopeUnset)
        ? this.historyPage
        : historyPage as int?,
    historyMaxPage: identical(historyMaxPage, _topicScopeUnset)
        ? this.historyMaxPage
        : historyMaxPage as int?,
    chapterCount: identical(chapterCount, _topicScopeUnset)
        ? this.chapterCount
        : chapterCount as int?,
    sessionChunks: sessionChunks ?? this.sessionChunks,
    commentCount: commentCount ?? this.commentCount,
    ratedCount: ratedCount ?? this.ratedCount,
    userRating: identical(userRating, _topicScopeUnset)
        ? this.userRating
        : userRating as double?,
    lastCommentedAtMs: identical(lastCommentedAtMs, _topicScopeUnset)
        ? this.lastCommentedAtMs
        : lastCommentedAtMs as int?,
    lastCommentExcerpt: identical(lastCommentExcerpt, _topicScopeUnset)
        ? this.lastCommentExcerpt
        : lastCommentExcerpt as String?,
  );
}

class TopicAlbum {
  final String id;
  final String title;
  final TopicKind kind;
  final List<TopicWorkItem> works;
  final int favoriteCount;
  final int inProgressCount;
  final int totalReadSeconds;
  final int? lastActivityMs;
  final bool isPinned;

  const TopicAlbum({
    required this.id,
    required this.title,
    required this.kind,
    required this.works,
    this.favoriteCount = 0,
    this.inProgressCount = 0,
    this.totalReadSeconds = 0,
    this.lastActivityMs,
    this.isPinned = false,
  });

  int get workCount => works.length;
}

/// Build a non-destructive virtual mega-topic album from [members] by
/// deduplicating works on [TopicWorkItem.workKey] (preserving first-seen order)
/// and recomputing aggregate metrics from the deduplicated list (Phase 14-4).
TopicAlbum buildMergedTopicAlbum(
  List<TopicAlbum> members, {
  String Function(TopicAlbum)? titleOf,
  String? idOverride,
  String? customTitle,
  bool? isPinnedOverride,
}) {
  final seenWorkKeys = <String>{};
  final uniqueWorks = <TopicWorkItem>[];
  for (final member in members) {
    for (final w in member.works) {
      if (seenWorkKeys.add(w.workKey)) {
        uniqueWorks.add(w);
      }
    }
  }
  final trimmedCustomTitle = customTitle?.trim();
  final String title;
  if (trimmedCustomTitle != null && trimmedCustomTitle.isNotEmpty) {
    title = trimmedCustomTitle;
  } else {
    final titles = [for (final m in members) titleOf?.call(m) ?? m.title];
    title = titles.join(' × ');
  }
  var favoriteCount = 0;
  var inProgressCount = 0;
  var totalReadSeconds = 0;
  int? lastActivityMs;
  for (final w in uniqueWorks) {
    if (w.inFavorite) favoriteCount++;
    if (isTopicWorkInProgress(w)) inProgressCount++;
    totalReadSeconds += w.totalReadSeconds;
    final ms = w.lastReadAtMs;
    if (ms != null && (lastActivityMs == null || ms > lastActivityMs)) {
      lastActivityMs = ms;
    }
  }
  final trimmedId = idOverride?.trim();
  return TopicAlbum(
    id: (trimmedId != null && trimmedId.isNotEmpty)
        ? trimmedId
        : 'merged:${members.map((m) => m.id).join('+')}',
    title: title,
    kind: members.isNotEmpty ? members.first.kind : TopicKind.tag,
    works: uniqueWorks,
    favoriteCount: favoriteCount,
    inProgressCount: inProgressCount,
    totalReadSeconds: totalReadSeconds,
    lastActivityMs: lastActivityMs,
    isPinned: isPinnedOverride ?? false,
  );
}

/// Output of [applyTopicAlbumMerges] (Phase 14-8a).
class TopicLevelMergeResult {
  final List<TopicAlbum> albums;
  final Map<String, List<TopicAlbum>> mergedMembersByAlbumId;
  final Map<String, ManualMergedTopicGroup> manualGroupByAlbumId;

  const TopicLevelMergeResult({
    required this.albums,
    this.mergedMembersByAlbumId = const {},
    this.manualGroupByAlbumId = const {},
  });
}

int _topicReadSecondsBand(int totalReadSeconds) => totalReadSeconds >= 10800
    ? 3
    : totalReadSeconds >= 1800
    ? 2
    : totalReadSeconds > 0
    ? 1
    : 0;

/// Apply manual merged topic groups (highest priority) and optional auto-merge
/// rules at the topic-album level (Phase 14-8a).
///
/// Invariant: every element in [inputAlbums] either appears untouched in
/// [TopicLevelMergeResult.albums] or belongs to exactly one entry in
/// [TopicLevelMergeResult.mergedMembersByAlbumId].
TopicLevelMergeResult applyTopicAlbumMerges(
  List<TopicAlbum> inputAlbums, {
  TopicAutoMergeConfig autoMerge = const TopicAutoMergeConfig(),
  List<ManualMergedTopicGroup> manualGroups = const [],
  Map<String, String> parentLabelByAlbumId = const {},
  bool sourceAlreadyFiltered = false,
  String? navScope,
  String Function(TopicAlbum album)? titleOf,
}) {
  if ((!autoMerge.enabled && manualGroups.isEmpty) || inputAlbums.isEmpty) {
    return TopicLevelMergeResult(albums: inputAlbums);
  }

  final indexById = <String, int>{};
  for (var i = 0; i < inputAlbums.length; i++) {
    indexById.putIfAbsent(inputAlbums[i].id, () => i);
  }
  final consumed = List<bool>.filled(inputAlbums.length, false);
  final replacementAtIndex = <int, TopicAlbum>{};
  final mergedMembersByAlbumId = <String, List<TopicAlbum>>{};
  final manualGroupByAlbumId = <String, ManualMergedTopicGroup>{};

  // Step 1: manual merge groups take highest priority.
  final seenManualGroupIds = <String>{};
  for (final group in manualGroups) {
    final cleanGroupId = group.id.trim();
    if (cleanGroupId.isEmpty || !seenManualGroupIds.add(cleanGroupId)) continue;
    final cleanGroupNav = _sanitizeManualMergedTopicNavScope(group.navScope);
    if (cleanGroupNav.isNotEmpty &&
        navScope != null &&
        cleanGroupNav != navScope) {
      continue;
    }
    final memberIndices = <int>[];
    final seenMemberIndices = <int>{};
    for (final rawId in group.memberAlbumIds) {
      final id = rawId.trim();
      if (id.isEmpty) continue;
      final idx = indexById[id];
      if (idx == null || consumed[idx]) continue;
      if (seenMemberIndices.add(idx)) {
        memberIndices.add(idx);
      }
    }
    if (memberIndices.length < 2) continue;

    final members = [for (final idx in memberIndices) inputAlbums[idx]];
    for (final idx in memberIndices) {
      consumed[idx] = true;
    }
    final merged = buildMergedTopicAlbum(
      members,
      titleOf: titleOf,
      idOverride: 'merged:manual:$cleanGroupId',
      customTitle: group.customTitle,
      isPinnedOverride: members.any((m) => m.isPinned),
    );
    replacementAtIndex[memberIndices.first] = merged;
    mergedMembersByAlbumId[merged.id] = List.unmodifiable(members);
    manualGroupByAlbumId[merged.id] = group;
  }

  // Step 2: deterministic greedy auto-merge within candidate pools.
  if (autoMerge.enabled) {
    final maxSourceWorkCount = _clampTopicAutoMergeMaxSourceWorkCount(
      autoMerge.maxSourceWorkCount,
    );
    final targetMaxWorks = _clampTopicAutoMergeTargetMaxWorks(
      autoMerge.targetMaxWorks,
    );
    final maxMembersCap = _clampTopicAutoMergeMaxMembersPerMerge(
      autoMerge.maxMembersPerMerge,
    );

    final pools =
        <
          Object,
          List<
            ({
              int index,
              TopicAlbum album,
              String primarySource,
              String parentLabel,
              Set<String> workKeys,
              int readBand,
            })
          >
        >{};

    for (var i = 0; i < inputAlbums.length; i++) {
      if (consumed[i]) continue;
      final album = inputAlbums[i];
      if (album.isPinned ||
          album.kind == TopicKind.custom ||
          album.id.startsWith('merged:') ||
          album.workCount <= 0 ||
          album.workCount > maxSourceWorkCount) {
        continue;
      }
      final primarySource = primarySourceKeyForTopicAlbum(album);
      final parentLabel = parentLabelByAlbumId[album.id] ?? '';
      final Object poolKey = autoMerge.allowCrossSource
          ? '*'
          : sourceAlreadyFiltered
          ? parentLabel
          : (primarySource, parentLabel);
      pools
          .putIfAbsent(poolKey, () => [])
          .add((
            index: i,
            album: album,
            primarySource: primarySource,
            parentLabel: parentLabel,
            workKeys: <String>{for (final w in album.works) w.workKey},
            readBand: _topicReadSecondsBand(album.totalReadSeconds),
          ));
    }

    for (final pool in pools.values) {
      if (pool.length < 2) continue;
      pool.sort(
        (a, b) => _chainCmp([
          b.album.totalReadSeconds.compareTo(a.album.totalReadSeconds),
          b.album.workCount.compareTo(a.album.workCount),
          a.album.id.compareTo(b.album.id),
        ]),
      );
      final visited = List<bool>.filled(pool.length, false);
      for (var seedPos = 0; seedPos < pool.length; seedPos++) {
        if (visited[seedPos]) continue;
        visited[seedPos] = true;
        final seed = pool[seedPos];
        final memberPositions = <int>[seedPos];
        final currentWorkKeys = <String>{...seed.workKeys};

        while (maxMembersCap == 0 || memberPositions.length < maxMembersCap) {
          var bestPos = -1;
          var bestSameOrigin = false;
          var bestOverlap = -1;
          var bestBandDiff = 0;
          var bestWorkCount = -1;
          var bestId = '';

          for (var j = 0; j < pool.length; j++) {
            if (visited[j]) continue;
            final candidate = pool[j];
            var overlap = 0;
            for (final wk in candidate.workKeys) {
              if (currentWorkKeys.contains(wk)) overlap++;
            }
            final unionCount =
                currentWorkKeys.length + (candidate.workKeys.length - overlap);
            if (unionCount > targetMaxWorks) continue;

            final sameOrigin =
                candidate.primarySource == seed.primarySource &&
                candidate.parentLabel == seed.parentLabel;
            final bandDiff = (candidate.readBand - seed.readBand).abs();
            final workCount = candidate.album.workCount;
            final id = candidate.album.id;

            var isBetter = bestPos == -1;
            if (!isBetter) {
              if (sameOrigin != bestSameOrigin) {
                isBetter = sameOrigin;
              } else if (overlap != bestOverlap) {
                isBetter = overlap > bestOverlap;
              } else if (bandDiff != bestBandDiff) {
                isBetter = bandDiff < bestBandDiff;
              } else if (workCount != bestWorkCount) {
                isBetter = workCount > bestWorkCount;
              } else if (id.compareTo(bestId) < 0) {
                isBetter = true;
              }
            }
            if (isBetter) {
              bestPos = j;
              bestSameOrigin = sameOrigin;
              bestOverlap = overlap;
              bestBandDiff = bandDiff;
              bestWorkCount = workCount;
              bestId = id;
            }
          }

          if (bestPos == -1) break;
          visited[bestPos] = true;
          memberPositions.add(bestPos);
          currentWorkKeys.addAll(pool[bestPos].workKeys);
        }

        if (memberPositions.length < 2) continue;
        final members = [for (final p in memberPositions) pool[p].album];
        for (final p in memberPositions) {
          consumed[pool[p].index] = true;
        }
        final merged = buildMergedTopicAlbum(
          members,
          titleOf: titleOf,
          idOverride: 'merged:auto:${members.map((m) => m.id).join('+')}',
        );
        replacementAtIndex[pool[memberPositions.first].index] = merged;
        mergedMembersByAlbumId[merged.id] = List.unmodifiable(members);
      }
    }
  }

  final output = <TopicAlbum>[];
  for (var i = 0; i < inputAlbums.length; i++) {
    final replacement = replacementAtIndex[i];
    if (replacement != null) {
      output.add(replacement);
    } else if (!consumed[i]) {
      output.add(inputAlbums[i]);
    }
  }
  return TopicLevelMergeResult(
    albums: output,
    mergedMembersByAlbumId: mergedMembersByAlbumId,
    manualGroupByAlbumId: manualGroupByAlbumId,
  );
}

/// Primary (modal) source key of an album, from member keys
/// (`sourceKey@comicId`). Ties break alphabetically; '' when no
/// valid source key exists. Pure and deterministic.
String primarySourceKeyForTopicAlbum(TopicAlbum album) {
  final counts = <String, int>{};
  for (final w in album.works) {
    for (final key in w.memberKeys) {
      final at = key.indexOf('@');
      if (at <= 0) continue;
      final source = key.substring(0, at).trim();
      if (source.isEmpty) continue;
      counts[source] = (counts[source] ?? 0) + 1;
    }
  }
  if (counts.isEmpty) return '';
  final entries = counts.entries.toList()
    ..sort((a, b) {
      final c = b.value.compareTo(a.value);
      return c != 0 ? c : a.key.compareTo(b.key);
    });
  return entries.first.key;
}

/// One non-empty section of a hub grouping plan (1b1).
class TopicHubGroupSection {
  final String id;
  final TopicHubGroupSectionKind kind;
  final List<TopicAlbum> albums;
  final String? sourceKey;
  final String? parentLabel;
  final bool defaultCollapsed;
  final String? sectionStyleId;
  const TopicHubGroupSection({
    required this.id,
    required this.kind,
    required this.albums,
    this.sourceKey,
    this.parentLabel,
    this.defaultCollapsed = false,
    this.sectionStyleId,
  });
}

class TopicHubGroupingPlan {
  final TopicHubGroupingMode mode;
  final TopicHubGroupingStrategy strategy;
  final bool activated;
  final int totalInputAlbums;
  final double zeroReadRatio;
  final List<TopicHubGroupSection> sections;
  const TopicHubGroupingPlan({
    required this.mode,
    required this.strategy,
    required this.activated,
    required this.totalInputAlbums,
    required this.zeroReadRatio,
    required this.sections,
  });
}

int _chainCmp(List<int> parts) {
  for (final p in parts) {
    if (p != 0) return p;
  }
  return 0;
}

int _pinnedFirst(TopicAlbum a, TopicAlbum b) =>
    (b.isPinned ? 1 : 0).compareTo(a.isPinned ? 1 : 0);

int topicAlbumLastActivityMs(TopicAlbum album) {
  var latest = album.lastActivityMs ?? 0;
  for (final w in album.works) {
    final ms = w.lastReadAtMs ?? 0;
    if (ms > latest) latest = ms;
  }
  return latest;
}

double topicAlbumEngagementScore(TopicAlbum album, int nowMs) {
  var score = math.log(1 + math.max(0, album.totalReadSeconds) / 60.0) * 8;
  score += math.min(20, album.favoriteCount * 2).toDouble();
  score += math.min(16, album.inProgressCount * 4).toDouble();
  final latest = topicAlbumLastActivityMs(album);
  if (latest > 0) {
    final ageDays = math.max(0.0, (nowMs - math.min(latest, nowMs)) / 86400000);
    score += 14 * math.exp(-ageDays / 30.0);
  }
  score += album.works
      .fold<double>(
        0,
        (sum, w) =>
            sum + (w.userRating == null ? 0 : 1) + (w.commentCount > 0 ? 1 : 0),
      )
      .clamp(0, 8);
  return score;
}

double topicAlbumPriorityScore(
  TopicAlbum album, {
  required TopicSmartPriority priority,
  required int nowMs,
}) {
  final volume = math.sqrt(math.max(0, album.workCount)) * 12;
  final engagement = topicAlbumEngagementScore(album, nowMs);
  return switch (priority) {
    TopicSmartPriority.balanced => volume + engagement,
    TopicSmartPriority.highEngagement => engagement * 2 + volume * 0.35,
    TopicSmartPriority.largeVolume => album.workCount * 10.0 + engagement,
    TopicSmartPriority.recentActivity =>
      topicAlbumLastActivityMs(album) / 86400000.0 + engagement + volume * 0.2,
  };
}

int compareTopicAlbumsByPriority(
  TopicAlbum a,
  TopicAlbum b, {
  required TopicSmartPriority priority,
  required int nowMs,
}) => _chainCmp([
  _pinnedFirst(a, b),
  topicAlbumPriorityScore(
    b,
    priority: priority,
    nowMs: nowMs,
  ).compareTo(topicAlbumPriorityScore(a, priority: priority, nowMs: nowMs)),
  b.workCount.compareTo(a.workCount),
  b.totalReadSeconds.compareTo(a.totalReadSeconds),
  topicAlbumLastActivityMs(b).compareTo(topicAlbumLastActivityMs(a)),
  a.id.compareTo(b.id),
]);

/// Lightweight directory metrics summary for a topic album (Phase 14-3c).
({int activeReading, int backlog, int avgReadSeconds, int? maxAddedAtMs})
summarizeTopicAlbumDirectoryMetrics(TopicAlbum album, int nowMs) {
  var activeReading = 0;
  var backlog = 0;
  int? maxAddedAtMs;
  for (final w in album.works) {
    final d = topicWorkDepth(w, nowMs);
    if (d == TopicWorkDepth.reading) {
      activeReading++;
    } else if (d == TopicWorkDepth.unread || d == TopicWorkDepth.skimmed) {
      backlog++;
    }
    final ms = w.addedAtMs;
    if (ms != null && ms > 0 && (maxAddedAtMs == null || ms > maxAddedAtMs)) {
      maxAddedAtMs = ms;
    }
  }
  final avgReadSeconds = album.workCount > 0
      ? album.totalReadSeconds ~/ (album.workCount + 2)
      : 0;
  return (
    activeReading: activeReading,
    backlog: backlog,
    avgReadSeconds: avgReadSeconds,
    maxAddedAtMs: maxAddedAtMs,
  );
}

bool _isAsciiLetter(int codeUnit) =>
    (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
    (codeUnit >= 0x61 && codeUnit <= 0x7A);

bool _isAsciiDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x39;

String? _rawAsciiTagCandidate(TopicAlbum album) {
  if (album.kind != TopicKind.tag) return null;
  final rawTitle = album.title.trim();
  if (rawTitle.isNotEmpty && _isAsciiLetter(rawTitle.codeUnitAt(0))) {
    return rawTitle;
  }
  const prefix = 'auto:tag:';
  if (album.id.startsWith(prefix)) {
    final fromId = album.id.substring(prefix.length).trim();
    if (fromId.isNotEmpty && _isAsciiLetter(fromId.codeUnitAt(0))) {
      return fromId;
    }
  }
  return null;
}

/// Canonical A–Z sort key for [album] (Scheme A, offline zero-dep).
///
/// Priority:
/// 1. Leading ASCII `[A-Za-z]` or `[0-9]` in [displayTitle] (or `album.title`)
///    -> lowercased display text.
/// 2. Non-ASCII display text on a tag topic that carries an ASCII-letter raw
///    tag in `album.title` or `auto:tag:<raw>` -> lowercased raw tag.
/// 3. Remaining non-ASCII titles -> lowercased display text.
String resolveTopicAlbumAzSortKey(TopicAlbum album, {String? displayTitle}) {
  final shown = (displayTitle ?? album.title).trim();
  if (shown.isNotEmpty) {
    final first = shown.codeUnitAt(0);
    if (_isAsciiLetter(first) || _isAsciiDigit(first)) {
      return shown.toLowerCase();
    }
  }
  final rawAscii = _rawAsciiTagCandidate(album);
  if (rawAscii != null) return rawAscii.toLowerCase();
  return shown.toLowerCase();
}

/// Canonical A–Z bucket id for [album] (Scheme A, offline zero-dep):
/// `'az:A'`..`'az:Z'`, `'az:0-9'`, or `'az:#'`.
String resolveTopicAlbumAzBucketId(TopicAlbum album, {String? displayTitle}) {
  final shown = (displayTitle ?? album.title).trim();
  if (shown.isNotEmpty) {
    final first = shown.codeUnitAt(0);
    if (_isAsciiLetter(first)) {
      return 'az:${String.fromCharCode(first).toUpperCase()}';
    }
    if (_isAsciiDigit(first)) {
      return 'az:0-9';
    }
  }
  final rawAscii = _rawAsciiTagCandidate(album);
  if (rawAscii != null) {
    return 'az:${rawAscii[0].toUpperCase()}';
  }
  return 'az:#';
}

int _azBucketOrderRank(String bucketId) {
  if (bucketId.startsWith('az:') && bucketId.length == 4) {
    final c = bucketId.codeUnitAt(3);
    if (c >= 0x41 && c <= 0x5A) return c - 0x41;
    if (c == 0x23) return 27;
  }
  if (bucketId == 'az:0-9') return 26;
  return 28;
}

/// Canonical A–Z sort key for a work (Phase 14-7c): trimmed [TopicWorkItem.title]
/// with fallback to [TopicWorkItem.workKey], lowercased.
String resolveTopicWorkAzSortKey(TopicWorkItem w) {
  final title = (w.title ?? '').trim();
  final raw = title.isNotEmpty ? title : w.workKey.trim();
  return raw.toLowerCase();
}

/// Canonical A–Z bucket id for a work (Phase 14-7c):
/// `'az:A'`..`'az:Z'`, `'az:0-9'`, or `'az:#'`.
String resolveTopicWorkAzBucketId(TopicWorkItem w) {
  final title = (w.title ?? '').trim();
  final raw = title.isNotEmpty ? title : w.workKey.trim();
  if (raw.isNotEmpty) {
    final first = raw.codeUnitAt(0);
    if (_isAsciiLetter(first)) {
      return 'az:${String.fromCharCode(first).toUpperCase()}';
    }
    if (_isAsciiDigit(first)) {
      return 'az:0-9';
    }
  }
  return 'az:#';
}

const List<String> _kAzBucketOrder = [
  'az:A', 'az:B', 'az:C', 'az:D', 'az:E', 'az:F', 'az:G', 'az:H', 'az:I',
  'az:J', 'az:K', 'az:L', 'az:M', 'az:N', 'az:O', 'az:P', 'az:Q', 'az:R',
  'az:S', 'az:T', 'az:U', 'az:V', 'az:W', 'az:X', 'az:Y', 'az:Z',
  'az:0-9', 'az:#',
];

List<TopicAlbum> sortTopicHubAlbums(
  Iterable<TopicAlbum> albums,
  TopicHubAlbumSort sort, {
  required int nowMs,
  TopicSmartPriority priority = TopicSmartPriority.balanced,
  TopicFollowRuntimeStatus followStatus =
      const TopicFollowRuntimeStatus.empty(),
  TopicObservedUpdateIndex observedUpdates =
      const TopicObservedUpdateIndex.empty(),
  String Function(TopicAlbum album)? titleOf,
}) {
  final list = albums.toList();
  final observedCache = sort == TopicHubAlbumSort.recentObservedUpdates
      ? Map<
          TopicAlbum,
          ({
            int latestEventAtMs,
            int diffWorkCount,
            int unseenWorkCount,
            int totalAddedChapters,
          })
        >.identity()
      : null;
  if (observedCache != null) {
    for (final album in list) {
      observedCache[album] = observedUpdates.summarizeAlbum(album);
    }
  }
  final metricsCache =
      (sort == TopicHubAlbumSort.activeReading ||
          sort == TopicHubAlbumSort.backlogVolume ||
          sort == TopicHubAlbumSort.recentlyAdded)
      ? Map<
          TopicAlbum,
          ({
            int activeReading,
            int backlog,
            double backlogRatio,
            int maxAddedAtMs,
            int recent30dAdded,
          })
        >.identity()
      : null;
  if (metricsCache != null) {
    final cutoff30d = nowMs - 30 * 86400000;
    for (final album in list) {
      var activeReading = 0;
      var backlog = 0;
      var maxAdded = 0;
      var recent30d = 0;
      for (final w in album.works) {
        final d = topicWorkDepth(w, nowMs);
        if (d == TopicWorkDepth.reading) {
          activeReading++;
        } else if (d == TopicWorkDepth.unread || d == TopicWorkDepth.skimmed) {
          backlog++;
        }
        final ms = w.addedAtMs;
        if (ms != null && ms > 0) {
          if (ms > maxAdded) maxAdded = ms;
          if (ms >= cutoff30d) recent30d++;
        }
      }
      metricsCache[album] = (
        activeReading: activeReading,
        backlog: backlog,
        backlogRatio: album.works.isEmpty ? 0.0 : backlog / album.works.length,
        maxAddedAtMs: maxAdded,
        recent30dAdded: recent30d,
      );
    }
  }
  double smoothedAvg(TopicAlbum album) =>
      album.totalReadSeconds / (math.max(0, album.workCount) + 2);

  int cmp(TopicAlbum a, TopicAlbum b) => switch (sort) {
    TopicHubAlbumSort.recommended => compareTopicAlbumsByPriority(
      a,
      b,
      priority: priority,
      nowMs: nowMs,
    ),
    TopicHubAlbumSort.workCount => _chainCmp([
      _pinnedFirst(a, b),
      b.workCount.compareTo(a.workCount),
      b.totalReadSeconds.compareTo(a.totalReadSeconds),
      a.id.compareTo(b.id),
    ]),
    TopicHubAlbumSort.readingTime => _chainCmp([
      _pinnedFirst(a, b),
      b.totalReadSeconds.compareTo(a.totalReadSeconds),
      b.workCount.compareTo(a.workCount),
      a.id.compareTo(b.id),
    ]),
    TopicHubAlbumSort.engagement => _chainCmp([
      _pinnedFirst(a, b),
      topicAlbumEngagementScore(
        b,
        nowMs,
      ).compareTo(topicAlbumEngagementScore(a, nowMs)),
      b.workCount.compareTo(a.workCount),
      a.id.compareTo(b.id),
    ]),
    TopicHubAlbumSort.followUpdates => _chainCmp([
      _pinnedFirst(a, b),
      (followStatus.unseenCountByAlbumId[b.id] ?? 0).compareTo(
        followStatus.unseenCountByAlbumId[a.id] ?? 0,
      ),
      (followStatus.catchUpCountByAlbumId[b.id] ?? 0).compareTo(
        followStatus.catchUpCountByAlbumId[a.id] ?? 0,
      ),
      (followStatus.followedTopicIds.contains(b.id) ? 1 : 0).compareTo(
        followStatus.followedTopicIds.contains(a.id) ? 1 : 0,
      ),
      b.workCount.compareTo(a.workCount),
      a.id.compareTo(b.id),
    ]),
    TopicHubAlbumSort.leastRead => () {
      double unreadOrSkimmedRatio(TopicAlbum album) {
        if (album.works.isEmpty) return 0.0;
        var count = 0;
        for (final w in album.works) {
          final d = topicWorkDepth(w, nowMs);
          if (d == TopicWorkDepth.unread || d == TopicWorkDepth.skimmed) {
            count++;
          }
        }
        return count / album.works.length;
      }

      return _chainCmp([
        _pinnedFirst(a, b),
        a.totalReadSeconds.compareTo(b.totalReadSeconds),
        unreadOrSkimmedRatio(b).compareTo(unreadOrSkimmedRatio(a)),
        b.workCount.compareTo(a.workCount),
        a.id.compareTo(b.id),
      ]);
    }(),
    TopicHubAlbumSort.recentActivity => _chainCmp([
      _pinnedFirst(a, b),
      topicAlbumLastActivityMs(b).compareTo(topicAlbumLastActivityMs(a)),
      b.totalReadSeconds.compareTo(a.totalReadSeconds),
      a.id.compareTo(b.id),
    ]),
    TopicHubAlbumSort.activeReading => _chainCmp([
      _pinnedFirst(a, b),
      metricsCache![b]!.activeReading.compareTo(
        metricsCache[a]!.activeReading,
      ),
      topicAlbumLastActivityMs(b).compareTo(topicAlbumLastActivityMs(a)),
      b.totalReadSeconds.compareTo(a.totalReadSeconds),
      a.id.compareTo(b.id),
    ]),
    TopicHubAlbumSort.backlogVolume => _chainCmp([
      _pinnedFirst(a, b),
      metricsCache![b]!.backlog.compareTo(metricsCache[a]!.backlog),
      metricsCache[b]!.backlogRatio.compareTo(metricsCache[a]!.backlogRatio),
      b.workCount.compareTo(a.workCount),
      a.id.compareTo(b.id),
    ]),
    TopicHubAlbumSort.avgReadTime => _chainCmp([
      _pinnedFirst(a, b),
      smoothedAvg(b).compareTo(smoothedAvg(a)),
      b.totalReadSeconds.compareTo(a.totalReadSeconds),
      b.workCount.compareTo(a.workCount),
      a.id.compareTo(b.id),
    ]),
    TopicHubAlbumSort.recentlyAdded => _chainCmp([
      _pinnedFirst(a, b),
      metricsCache![b]!.maxAddedAtMs.compareTo(metricsCache[a]!.maxAddedAtMs),
      metricsCache[b]!.recent30dAdded.compareTo(
        metricsCache[a]!.recent30dAdded,
      ),
      b.workCount.compareTo(a.workCount),
      a.id.compareTo(b.id),
    ]),
    TopicHubAlbumSort.nameAsc => () {
      final titleA = titleOf?.call(a);
      final titleB = titleOf?.call(b);
      final bucketA = _azBucketOrderRank(
        resolveTopicAlbumAzBucketId(a, displayTitle: titleA),
      );
      final bucketB = _azBucketOrderRank(
        resolveTopicAlbumAzBucketId(b, displayTitle: titleB),
      );
      return _chainCmp([
        bucketA.compareTo(bucketB),
        resolveTopicAlbumAzSortKey(a, displayTitle: titleA).compareTo(
          resolveTopicAlbumAzSortKey(b, displayTitle: titleB),
        ),
        a.id.compareTo(b.id),
      ]);
    }(),
    TopicHubAlbumSort.recentObservedUpdates => () {
      final sa = observedCache![a]!;
      final sb = observedCache[b]!;
      return _chainCmp([
        _pinnedFirst(a, b),
        (sb.latestEventAtMs > 0 ? 1 : 0).compareTo(
          sa.latestEventAtMs > 0 ? 1 : 0,
        ),
        (sb.unseenWorkCount > 0 ? 1 : 0).compareTo(
          sa.unseenWorkCount > 0 ? 1 : 0,
        ),
        sb.latestEventAtMs.compareTo(sa.latestEventAtMs),
        sb.diffWorkCount.compareTo(sa.diffWorkCount),
        sb.totalAddedChapters.compareTo(sa.totalAddedChapters),
        topicAlbumLastActivityMs(b).compareTo(topicAlbumLastActivityMs(a)),
        a.id.compareTo(b.id),
      ]);
    }(),
  };
  list.sort(cmp);
  return list;
}

/// Partition already-sorted albums into non-empty directory index buckets
/// matching [sort], strictly preserving intra-bucket order (Phase 14-3c).
List<TopicHubDirectoryBucket> buildTopicHubDirectoryBuckets(
  List<TopicAlbum> sortedAlbums, {
  required TopicHubAlbumSort sort,
  required int nowMs,
  TopicObservedUpdateIndex observedUpdates =
      const TopicObservedUpdateIndex.empty(),
}) {
  if (sortedAlbums.isEmpty) return const [];
  const dayMs = 86400000;
  final defs = switch (sort) {
    TopicHubAlbumSort.activeReading => const [
      (id: 'dir:active', labelKey: 'Active reading'),
      (id: 'dir:other', labelKey: 'Other topics'),
    ],
    TopicHubAlbumSort.backlogVolume || TopicHubAlbumSort.leastRead => const [
      (id: 'dir:backlog_high', labelKey: 'Large backlog'),
      (id: 'dir:backlog_low', labelKey: 'Small backlog'),
      (id: 'dir:backlog_clear', labelKey: 'Backlog cleared'),
    ],
    TopicHubAlbumSort.readingTime || TopicHubAlbumSort.avgReadTime => const [
      (id: 'dir:rt_long', labelKey: 'Long read'),
      (id: 'dir:rt_medium', labelKey: 'Medium read'),
      (id: 'dir:rt_light', labelKey: 'Light read'),
      (id: 'dir:rt_unread', labelKey: 'Unread'),
    ],
    TopicHubAlbumSort.recentActivity ||
    TopicHubAlbumSort.recentlyAdded => const [
      (id: 'dir:time_7d', labelKey: 'Last 7 days'),
      (id: 'dir:time_30d', labelKey: 'Last 30 days'),
      (id: 'dir:time_earlier', labelKey: 'Earlier'),
      (id: 'dir:time_unknown', labelKey: 'Time unknown'),
    ],
    TopicHubAlbumSort.recommended ||
    TopicHubAlbumSort.workCount ||
    TopicHubAlbumSort.engagement ||
    TopicHubAlbumSort.followUpdates => const [
      (id: 'dir:vol_large', labelKey: 'Large topics'),
      (id: 'dir:vol_medium', labelKey: 'Medium topics'),
      (id: 'dir:vol_small', labelKey: 'Small topics'),
      (id: 'dir:vol_single', labelKey: 'Single-work topics'),
    ],
    TopicHubAlbumSort.nameAsc => [
      for (final id in _kAzBucketOrder) (id: id, labelKey: id.substring(3)),
    ],
    TopicHubAlbumSort.recentObservedUpdates => const [
      (id: 'obs:unseen', labelKey: 'Unseen updates'),
      (id: 'obs:7d', labelKey: 'Last 7 days'),
      (id: 'obs:30d', labelKey: 'Last 30 days'),
      (id: 'obs:earlier', labelKey: 'Earlier'),
      (id: 'obs:none', labelKey: 'No updates'),
    ],
  };

  final grouped = <String, List<TopicAlbum>>{
    for (final d in defs) d.id: <TopicAlbum>[],
  };
  for (final album in sortedAlbums) {
    final bucketId = switch (sort) {
      TopicHubAlbumSort.activeReading =>
        summarizeTopicAlbumDirectoryMetrics(album, nowMs).activeReading > 0
            ? 'dir:active'
            : 'dir:other',
      TopicHubAlbumSort.backlogVolume || TopicHubAlbumSort.leastRead => () {
        final backlog = summarizeTopicAlbumDirectoryMetrics(
          album,
          nowMs,
        ).backlog;
        if (backlog >= 5) return 'dir:backlog_high';
        if (backlog >= 1) return 'dir:backlog_low';
        return 'dir:backlog_clear';
      }(),
      TopicHubAlbumSort.readingTime || TopicHubAlbumSort.avgReadTime => () {
        final sec = album.totalReadSeconds;
        if (sec >= 10800) return 'dir:rt_long';
        if (sec >= 1800) return 'dir:rt_medium';
        if (sec > 0) return 'dir:rt_light';
        return 'dir:rt_unread';
      }(),
      TopicHubAlbumSort.recentActivity || TopicHubAlbumSort.recentlyAdded => () {
        final ms = sort == TopicHubAlbumSort.recentActivity
            ? topicAlbumLastActivityMs(album)
            : (summarizeTopicAlbumDirectoryMetrics(album, nowMs).maxAddedAtMs ??
                  0);
        if (ms <= 0) return 'dir:time_unknown';
        final ageMs = nowMs - ms;
        if (ageMs <= 7 * dayMs) return 'dir:time_7d';
        if (ageMs <= 30 * dayMs) return 'dir:time_30d';
        return 'dir:time_earlier';
      }(),
      TopicHubAlbumSort.recommended ||
      TopicHubAlbumSort.workCount ||
      TopicHubAlbumSort.engagement ||
      TopicHubAlbumSort.followUpdates => () {
        final wc = album.workCount;
        if (wc >= 20) return 'dir:vol_large';
        if (wc >= 5) return 'dir:vol_medium';
        if (wc >= 2) return 'dir:vol_small';
        return 'dir:vol_single';
      }(),
      TopicHubAlbumSort.nameAsc => resolveTopicAlbumAzBucketId(album),
      TopicHubAlbumSort.recentObservedUpdates => () {
        final s = observedUpdates.summarizeAlbum(album);
        return _observedUpdateBucketId(
          nowMs: nowMs,
          latestEventAtMs: s.latestEventAtMs,
          hasDiff: s.diffWorkCount > 0,
          hasUnseen: s.unseenWorkCount > 0,
        );
      }(),
    };
    grouped[bucketId]!.add(album);
  }

  final result = <TopicHubDirectoryBucket>[];
  var cursor = 0;
  for (final d in defs) {
    final items = grouped[d.id]!;
    if (items.isEmpty) continue;
    result.add(
      TopicHubDirectoryBucket(
        id: d.id,
        labelKey: d.labelKey,
        albums: items,
        startIndex: cursor,
      ),
    );
    cursor += items.length;
  }
  return result;
}

/// Deterministic outer-hub grouping (Stage 8-TopicSmartGroup-1b1).
/// Pure: [nowMs] is injected, never read from the clock. Every
/// deduped input album appears in exactly one section.
TopicHubGroupingPlan buildTopicHubGroupingPlan({
  required List<TopicAlbum> albums,
  required int totalTabAlbumCount,
  required TopicHubGroupingMode mode,
  required int nowMs,
  Map<String, String> parentLabelByAlbumId = const {},
  int minAlbumsForSmart = 20,
  int featuredCap = 6,
  int compactCap = 12,
  int featuredMinWorks = 10,
  int featuredMinReadSeconds = 10800,
  int compactMaxWorks = 3,
  int compactMinReadSeconds = 600,
  int recentDays = 30,
  TopicSmartPriority smartPriority = TopicSmartPriority.balanced,
  bool groupFeaturedAsSeparateTier = true,
  String Function(TopicAlbum album)? titleOf,
  List<int> workCountThresholds = const [],
  TopicHubAlbumSort sort = TopicHubAlbumSort.recommended,
  TopicObservedUpdateIndex observedUpdates =
      const TopicObservedUpdateIndex.empty(),
}) {
  final seen = <String>{};
  final input = <TopicAlbum>[
    for (final a in albums)
      if (seen.add(a.id)) a,
  ];
  final zeroRatio = input.isEmpty
      ? 0.0
      : input.where((a) => a.totalReadSeconds <= 0).length / input.length;
  TopicHubGroupingPlan flat() => TopicHubGroupingPlan(
    mode: mode,
    strategy: TopicHubGroupingStrategy.flat,
    activated: false,
    totalInputAlbums: input.length,
    zeroReadRatio: zeroRatio,
    sections: input.isEmpty
        ? const []
        : [
            TopicHubGroupSection(
              id: 'flat',
              kind: TopicHubGroupSectionKind.flat,
              albums: input,
            ),
          ],
  );
  if (input.isEmpty) {
    return TopicHubGroupingPlan(
      mode: mode,
      strategy: mode == TopicHubGroupingMode.sourceAndCategory
          ? TopicHubGroupingStrategy.sourceAndCategory
          : TopicHubGroupingStrategy.flat,
      activated: false,
      totalInputAlbums: 0,
      zeroReadRatio: 0,
      sections: const [],
    );
  }
  if (mode == TopicHubGroupingMode.none) return flat();

  List<TopicHubGroupSection> sourceSections() {
    final buckets = <(String, String), List<TopicAlbum>>{};
    for (final a in input) {
      final key = (
        primarySourceKeyForTopicAlbum(a),
        parentLabelByAlbumId[a.id] ?? '',
      );
      buckets.putIfAbsent(key, () => []).add(a);
    }
    for (final list in buckets.values) {
      list.sort(
        (a, b) => _chainCmp([
          _pinnedFirst(a, b),
          b.totalReadSeconds.compareTo(a.totalReadSeconds),
          b.workCount.compareTo(a.workCount),
          b.favoriteCount.compareTo(a.favoriteCount),
          a.id.compareTo(b.id),
        ]),
      );
    }
    final entries = buckets.entries.toList()
      ..sort((x, y) {
        int pinned(List<TopicAlbum> l) => l.any((a) => a.isPinned) ? 1 : 0;
        int secs(List<TopicAlbum> l) =>
            l.fold(0, (s, a) => s + a.totalReadSeconds);
        return _chainCmp([
          pinned(y.value).compareTo(pinned(x.value)),
          y.value.length.compareTo(x.value.length),
          secs(y.value).compareTo(secs(x.value)),
          x.key.$1.compareTo(y.key.$1),
          x.key.$2.compareTo(y.key.$2),
        ]);
      });
    return [
      for (final e in entries)
        TopicHubGroupSection(
          id: 'src:${e.key.$1}:${e.key.$2}',
          kind: TopicHubGroupSectionKind.sourceCategory,
          albums: e.value,
          sourceKey: e.key.$1,
          parentLabel: e.key.$2,
          sectionStyleId: 'group:source_category',
        ),
    ];
  }

  TopicHubGroupingPlan sourcePlan() => TopicHubGroupingPlan(
    mode: mode,
    strategy: TopicHubGroupingStrategy.sourceAndCategory,
    activated: true,
    totalInputAlbums: input.length,
    zeroReadRatio: zeroRatio,
    sections: sourceSections(),
  );

  if (mode == TopicHubGroupingMode.sourceAndCategory) return sourcePlan();

  List<TopicAlbum> sortBucket(List<TopicAlbum> items) {
    if (sort != TopicHubAlbumSort.recommended) {
      return sortTopicHubAlbums(
        items,
        sort,
        nowMs: nowMs,
        priority: smartPriority,
        observedUpdates: observedUpdates,
        titleOf: titleOf,
      );
    }
    items.sort(
      (a, b) => compareTopicAlbumsByPriority(
        a,
        b,
        priority: smartPriority,
        nowMs: nowMs,
      ),
    );
    return items;
  }

  if (mode == TopicHubGroupingMode.byNameAz) {
    final buckets = <String, List<TopicAlbum>>{};
    for (final a in input) {
      final id = resolveTopicAlbumAzBucketId(a, displayTitle: titleOf?.call(a));
      buckets.putIfAbsent(id, () => <TopicAlbum>[]).add(a);
    }
    final intraSort = sort == TopicHubAlbumSort.recommended
        ? TopicHubAlbumSort.nameAsc
        : sort;
    return TopicHubGroupingPlan(
      mode: mode,
      strategy: TopicHubGroupingStrategy.manualBuckets,
      activated: true,
      totalInputAlbums: input.length,
      zeroReadRatio: zeroRatio,
      sections: [
        for (final id in _kAzBucketOrder)
          if (buckets[id] != null && buckets[id]!.isNotEmpty)
            TopicHubGroupSection(
              id: id,
              kind: TopicHubGroupSectionKind.manualBucket,
              albums: sortTopicHubAlbums(
                buckets[id]!,
                intraSort,
                nowMs: nowMs,
                priority: smartPriority,
                observedUpdates: observedUpdates,
                titleOf: titleOf,
              ),
              sectionStyleId: 'group:standard',
            ),
      ],
    );
  }

  if (mode == TopicHubGroupingMode.byObservedUpdates) {
    final buckets = <String, List<TopicAlbum>>{};
    for (final a in input) {
      final s = observedUpdates.summarizeAlbum(a);
      final id = _observedUpdateBucketId(
        nowMs: nowMs,
        latestEventAtMs: s.latestEventAtMs,
        hasDiff: s.diffWorkCount > 0,
        hasUnseen: s.unseenWorkCount > 0,
      );
      buckets.putIfAbsent(id, () => <TopicAlbum>[]).add(a);
    }
    final intraSort = sort == TopicHubAlbumSort.recommended
        ? TopicHubAlbumSort.recentObservedUpdates
        : sort;
    return TopicHubGroupingPlan(
      mode: mode,
      strategy: TopicHubGroupingStrategy.manualBuckets,
      activated: true,
      totalInputAlbums: input.length,
      zeroReadRatio: zeroRatio,
      sections: [
        for (final id in _kObservedUpdateBucketOrder)
          if (buckets[id] != null && buckets[id]!.isNotEmpty)
            TopicHubGroupSection(
              id: id,
              kind: TopicHubGroupSectionKind.manualBucket,
              albums: sortTopicHubAlbums(
                buckets[id]!,
                intraSort,
                nowMs: nowMs,
                priority: smartPriority,
                observedUpdates: observedUpdates,
                titleOf: titleOf,
              ),
              sectionStyleId: 'group:standard',
            ),
      ],
    );
  }

  if (mode == TopicHubGroupingMode.byCalendarPeriod) {
    final nowLocal = DateTime.fromMillisecondsSinceEpoch(nowMs);
    final todayStart = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
    final thisWeekStart = DateTime(
      todayStart.year,
      todayStart.month,
      todayStart.day - (todayStart.weekday - DateTime.monday),
    );
    final lastWeekStart = DateTime(
      thisWeekStart.year,
      thisWeekStart.month,
      thisWeekStart.day - 7,
    );
    final thisMonthStart = DateTime(nowLocal.year, nowLocal.month, 1);
    final past6Months = [
      for (var i = 1; i <= 6; i++)
        DateTime(nowLocal.year, nowLocal.month - i, 1),
    ];
    String ymId(DateTime d) =>
        'cal:month:${d.year}-${d.month.toString().padLeft(2, '0')}';
    final past6MonthIds = {for (final m in past6Months) (m.year, m.month): ymId(m)};
    final order = [
      'cal:this_week',
      'cal:last_week',
      'cal:this_month',
      for (final m in past6Months) ymId(m),
      'cal:earlier',
      'cal:unknown',
    ];
    final useAddedAt = sort == TopicHubAlbumSort.recentlyAdded;
    final buckets = <String, List<TopicAlbum>>{};
    for (final a in input) {
      final rawMs = useAddedAt
          ? (summarizeTopicAlbumDirectoryMetrics(a, nowMs).maxAddedAtMs ?? 0)
          : topicAlbumLastActivityMs(a);
      final String id;
      if (rawMs <= 0) {
        id = 'cal:unknown';
      } else {
        final dt = DateTime.fromMillisecondsSinceEpoch(math.min(rawMs, nowMs));
        if (!dt.isBefore(thisWeekStart)) {
          id = 'cal:this_week';
        } else if (!dt.isBefore(lastWeekStart)) {
          id = 'cal:last_week';
        } else if (!dt.isBefore(thisMonthStart)) {
          id = 'cal:this_month';
        } else {
          id = past6MonthIds[(dt.year, dt.month)] ?? 'cal:earlier';
        }
      }
      buckets.putIfAbsent(id, () => <TopicAlbum>[]).add(a);
    }
    return TopicHubGroupingPlan(
      mode: mode,
      strategy: TopicHubGroupingStrategy.manualBuckets,
      activated: true,
      totalInputAlbums: input.length,
      zeroReadRatio: zeroRatio,
      sections: [
        for (final id in order)
          if (buckets[id] != null && buckets[id]!.isNotEmpty)
            TopicHubGroupSection(
              id: id,
              kind: TopicHubGroupSectionKind.manualBucket,
              albums: sortBucket(buckets[id]!),
              sectionStyleId: 'group:standard',
            ),
      ],
    );
  }

  if (mode == TopicHubGroupingMode.byBacklog) {
    final backlogByAlbum = Map<TopicAlbum, int>.identity();
    for (final a in input) {
      backlogByAlbum[a] = summarizeTopicAlbumDirectoryMetrics(a, nowMs).backlog;
    }
    final defs = <(String, bool Function(TopicAlbum))>[
      ('bl:high', (a) => backlogByAlbum[a]! >= 5),
      ('bl:low', (a) => backlogByAlbum[a]! >= 1 && backlogByAlbum[a]! <= 4),
      ('bl:clear', (a) => backlogByAlbum[a]! <= 0),
    ];
    return TopicHubGroupingPlan(
      mode: mode,
      strategy: TopicHubGroupingStrategy.manualBuckets,
      activated: true,
      totalInputAlbums: input.length,
      zeroReadRatio: zeroRatio,
      sections: [
        for (final def in defs)
          if (input.any(def.$2))
            TopicHubGroupSection(
              id: def.$1,
              kind: TopicHubGroupSectionKind.manualBucket,
              albums: sortBucket(input.where(def.$2).toList()),
              sectionStyleId: 'group:standard',
            ),
      ],
    );
  }

  if (mode == TopicHubGroupingMode.byReadTime ||
      mode == TopicHubGroupingMode.byWorkCount ||
      mode == TopicHubGroupingMode.byRecentActivity) {
    final normalizedThresholds = normalizeTopicHubWorkCountThresholds(
      workCountThresholds,
    );
    final defs = switch (mode) {
      TopicHubGroupingMode.byReadTime => <(String, bool Function(TopicAlbum))>[
        ('rt:long', (a) => a.totalReadSeconds >= 10800),
        (
          'rt:medium',
          (a) => a.totalReadSeconds >= 1800 && a.totalReadSeconds < 10800,
        ),
        (
          'rt:light',
          (a) => a.totalReadSeconds >= 1 && a.totalReadSeconds < 1800,
        ),
        ('rt:unread', (a) => a.totalReadSeconds <= 0),
      ],
      TopicHubGroupingMode.byWorkCount =>
        normalizedThresholds.isEmpty
            ? <(String, bool Function(TopicAlbum))>[
                ('wc:large', (a) => a.workCount >= 20),
                ('wc:medium', (a) => a.workCount >= 5 && a.workCount < 20),
                ('wc:small', (a) => a.workCount >= 2 && a.workCount < 5),
                ('wc:single', (a) => a.workCount <= 1),
              ]
            : <(String, bool Function(TopicAlbum))>[
                (
                  'wc:custom:${normalizedThresholds.last}+',
                  (a) => a.workCount >= normalizedThresholds.last,
                ),
                for (var i = normalizedThresholds.length - 2; i >= 0; i--)
                  () {
                    final low = normalizedThresholds[i];
                    final upper = normalizedThresholds[i + 1] - 1;
                    return (
                      'wc:custom:$low-$upper',
                      (TopicAlbum a) =>
                          a.workCount >= low && a.workCount <= upper,
                    );
                  }(),
                () {
                  final upper = normalizedThresholds.first - 1;
                  return (
                    'wc:custom:0-$upper',
                    (TopicAlbum a) => a.workCount <= upper,
                  );
                }(),
              ],
      _ => <(String, bool Function(TopicAlbum))>[
        (
          'ra:week',
          (a) =>
              topicAlbumLastActivityMs(a) > 0 &&
              nowMs - math.min(topicAlbumLastActivityMs(a), nowMs) <=
                  7 * 86400000,
        ),
        (
          'ra:month',
          (a) =>
              topicAlbumLastActivityMs(a) > 0 &&
              nowMs - math.min(topicAlbumLastActivityMs(a), nowMs) >
                  7 * 86400000 &&
              nowMs - math.min(topicAlbumLastActivityMs(a), nowMs) <=
                  30 * 86400000,
        ),
        (
          'ra:earlier',
          (a) =>
              topicAlbumLastActivityMs(a) > 0 &&
              nowMs - math.min(topicAlbumLastActivityMs(a), nowMs) >
                  30 * 86400000,
        ),
        ('ra:none', (a) => topicAlbumLastActivityMs(a) <= 0),
      ],
    };
    return TopicHubGroupingPlan(
      mode: mode,
      strategy: TopicHubGroupingStrategy.manualBuckets,
      activated: true,
      totalInputAlbums: input.length,
      zeroReadRatio: zeroRatio,
      sections: [
        for (final def in defs)
          if (input.any(def.$2))
            TopicHubGroupSection(
              id: def.$1,
              kind: TopicHubGroupSectionKind.manualBucket,
              albums: sortBucket(input.where(def.$2).toList()),
              sectionStyleId: 'group:standard',
            ),
      ],
    );
  }

  // Smart mode: threshold is the whole tab, not the filtered list,
  // so filtering never flips the layout.
  if (totalTabAlbumCount < minAlbumsForSmart) return flat();

  final collectionAdaptive = zeroRatio >= 0.80;
  if (collectionAdaptive) {
    final distinct = <(String, String)>{
      for (final a in input)
        (primarySourceKeyForTopicAlbum(a), parentLabelByAlbumId[a.id] ?? ''),
    };
    if (distinct.length >= 2) return sourcePlan();
  }

  final recentWindowMs = math.max(0, recentDays) * 86400000;
  bool recentMs(int? ms) {
    if (ms == null || ms <= 0) return false;
    final clamped = math.min(ms, nowMs);
    final diff = nowMs - clamped;
    return diff >= 0 && diff <= recentWindowMs;
  }

  bool hasRecentRead(TopicAlbum a) =>
      recentMs(a.lastActivityMs) ||
      a.works.any((w) => recentMs(w.lastReadAtMs));
  bool hasEngagement(TopicAlbum a) =>
      a.inProgressCount > 0 ||
      a.totalReadSeconds >= compactMinReadSeconds ||
      hasRecentRead(a) ||
      a.works.any((w) => w.userRating != null || w.commentCount > 0);
  bool customOrPinned(TopicAlbum a) => a.isPinned || a.kind == TopicKind.custom;

  int featuredCmp(TopicAlbum a, TopicAlbum b) =>
      compareTopicAlbumsByPriority(a, b, priority: smartPriority, nowMs: nowMs);

  final featuredCandidates =
      input
          .where(
            (a) =>
                a.isPinned ||
                a.totalReadSeconds >= featuredMinReadSeconds ||
                a.workCount >= featuredMinWorks,
          )
          .toList()
        ..sort(featuredCmp);
  final fCap = featuredCap.clamp(1, 12);
  final featured = featuredCandidates.take(fCap).toList();
  final featuredOverflow = featuredCandidates.skip(fCap).toList();
  final featuredIds = featuredCandidates.map((a) => a.id).toSet();
  final afterFeatured = input
      .where((a) => !featuredIds.contains(a.id))
      .toList();

  final compactCandidates =
      afterFeatured
          .where(
            (a) =>
                a.workCount <= compactMaxWorks &&
                (hasEngagement(a) ||
                    customOrPinned(a) ||
                    (!collectionAdaptive && a.favoriteCount > 0)),
          )
          .toList()
        ..sort(featuredCmp);
  final cCap = compactCap.clamp(1, 24);
  final compact = compactCandidates.take(cCap).toList();
  final compactOverflow = compactCandidates.skip(cCap).toList();
  final compactIds = compactCandidates.map((a) => a.id).toSet();
  final afterCompact = afterFeatured
      .where((a) => !compactIds.contains(a.id))
      .toList();

  final longTail =
      afterCompact
          .where(
            (a) =>
                a.workCount <= compactMaxWorks &&
                !customOrPinned(a) &&
                !hasEngagement(a) &&
                (collectionAdaptive || a.favoriteCount == 0),
          )
          .toList()
        ..sort(
          (a, b) => _chainCmp([
            b.workCount.compareTo(a.workCount),
            b.favoriteCount.compareTo(a.favoriteCount),
            a.title.toLowerCase().compareTo(b.title.toLowerCase()),
            a.id.compareTo(b.id),
          ]),
        );
  final longTailIds = longTail.map((a) => a.id).toSet();
  final standardRest = <TopicAlbum>[
    ...featuredOverflow,
    ...compactOverflow,
    ...afterCompact.where((a) => !longTailIds.contains(a.id)),
  ]..sort(featuredCmp);
  final standard = groupFeaturedAsSeparateTier
      ? standardRest
      : <TopicAlbum>[...featured, ...standardRest];

  TopicHubGroupSection section(
    String id,
    TopicHubGroupSectionKind kind,
    List<TopicAlbum> list, {
    bool collapsed = false,
    String? styleId,
  }) => TopicHubGroupSection(
    id: id,
    kind: kind,
    albums: list,
    defaultCollapsed: collapsed,
    sectionStyleId: styleId,
  );
  return TopicHubGroupingPlan(
    mode: mode,
    strategy: collectionAdaptive
        ? TopicHubGroupingStrategy.collectionAdaptive
        : TopicHubGroupingStrategy.smartTiers,
    activated: true,
    totalInputAlbums: input.length,
    zeroReadRatio: zeroRatio,
    sections: [
      if (groupFeaturedAsSeparateTier && featured.isNotEmpty)
        section(
          'tier:featured',
          TopicHubGroupSectionKind.featured,
          featured,
          styleId: 'group:featured',
        ),
      if (standard.isNotEmpty)
        section(
          'tier:standard',
          TopicHubGroupSectionKind.standard,
          standard,
          styleId: 'group:standard',
        ),
      if (compact.isNotEmpty)
        section(
          'tier:compact',
          TopicHubGroupSectionKind.compactShowcase,
          compact,
          styleId: 'group:compact',
        ),
      if (longTail.isNotEmpty)
        section(
          'tier:long_tail',
          TopicHubGroupSectionKind.longTail,
          longTail,
          collapsed: true,
          styleId: 'group:long_tail',
        ),
    ],
  );
}

/// Flat row projection for lazy list building (1b1; UI in 1b2).
sealed class TopicHubFlatRow {
  const TopicHubFlatRow();
}

class TopicHubSectionHeaderRow extends TopicHubFlatRow {
  final TopicHubGroupSection section;
  final bool collapsed;
  const TopicHubSectionHeaderRow({
    required this.section,
    required this.collapsed,
  });
}

enum TopicHubMixedRowTier { large, small }

class TopicHubAlbumBatchRow extends TopicHubFlatRow {
  final String sectionId;
  final TopicHubGroupSectionKind kind;
  final List<TopicAlbum> albums;
  final TopicHubMixedRowTier? mixedTier;
  final int? explicitColumns;
  const TopicHubAlbumBatchRow({
    required this.sectionId,
    required this.kind,
    required this.albums,
    this.mixedTier,
    this.explicitColumns,
  });
}

class TopicHubChipBatchRow extends TopicHubFlatRow {
  final String sectionId;
  final List<TopicAlbum> albums;
  final int startIndex;
  const TopicHubChipBatchRow({
    required this.sectionId,
    required this.albums,
    required this.startIndex,
  });
}

class TopicHubMergedAlbumRow extends TopicHubFlatRow {
  final String sectionId;
  final List<TopicAlbum> albums;

  /// Second merged group rendered beside [albums] on wide panes.
  final List<TopicAlbum>? pairedAlbums;
  const TopicHubMergedAlbumRow({
    required this.sectionId,
    required this.albums,
    this.pairedAlbums,
  });
}

class TopicHubShowMoreRow extends TopicHubFlatRow {
  final String sectionId;
  final int visibleCount;
  final int totalCount;
  const TopicHubShowMoreRow({
    required this.sectionId,
    required this.visibleCount,
    required this.totalCount,
  });
  int get remaining => totalCount - visibleCount;
}

bool isTopicHubSectionEligibleForMixedGrid(TopicHubGroupSection section) {
  return switch (section.kind) {
    TopicHubGroupSectionKind.standard ||
    TopicHubGroupSectionKind.sourceCategory => true,
    TopicHubGroupSectionKind.manualBucket =>
      section.id != 'wc:small' && section.id != 'wc:single',
    TopicHubGroupSectionKind.flat ||
    TopicHubGroupSectionKind.featured ||
    TopicHubGroupSectionKind.compactShowcase ||
    TopicHubGroupSectionKind.longTail => false,
  };
}

TopicHubMixedRowTier classifyTopicHubMixedTier(
  TopicHubGroupSection section,
  TopicAlbum album,
) {
  if (album.isPinned) return TopicHubMixedRowTier.large;
  final minWorks = switch (section.id) {
    'rt:long' => 2,
    'rt:light' || 'rt:unread' || 'ra:earlier' || 'ra:none' => 6,
    _ => 3,
  };
  return album.workCount >= minWorks
      ? TopicHubMixedRowTier.large
      : TopicHubMixedRowTier.small;
}

({int largeCols, int smallCols}) computeTopicHubMixedGridColumns({
  required double width,
  required TopicHubCardSize size,
}) {
  final usable = math.max(120.0, width - 24.0);
  const largeGap = 12.0;
  const smallGap = 10.0;
  const smallReadableFloor = 104.0;
  final (largeMin, largeMax) = switch (size) {
    TopicHubCardSize.compact => (140.0, 185.0),
    TopicHubCardSize.standard => (160.0, 240.0),
    TopicHubCardSize.large => (195.0, 275.0),
  };
  final (smallMin, smallMax) = switch (size) {
    TopicHubCardSize.compact => (104.0, 128.0),
    TopicHubCardSize.standard => (104.0, 152.0),
    TopicHubCardSize.large => (112.0, 185.0),
  };

  int fitCols(
    double gap,
    double minW,
    double maxW,
    int minCols,
    int maxCols,
  ) {
    var cols = ((usable + gap) / (maxW + gap)).ceil().clamp(minCols, maxCols);
    while (cols > minCols && (usable - (cols - 1) * gap) / cols < minW) {
      cols--;
    }
    return cols;
  }

  final largeMinCols = width >= 320.0 ? 2 : 1;
  final largeCols = fitCols(largeGap, largeMin, largeMax, largeMinCols, 6);
  var smallCols = fitCols(smallGap, smallMin, smallMax, 1, 8);
  final minDesiredSmall = largeCols + 1;
  if (minDesiredSmall <= 8 &&
      smallCols < minDesiredSmall &&
      (usable - (minDesiredSmall - 1) * smallGap) / minDesiredSmall >=
          smallReadableFloor) {
    smallCols = minDesiredSmall;
  }
  while (smallCols > 1 &&
      (usable - (smallCols - 1) * smallGap) / smallCols < smallReadableFloor) {
    smallCols--;
  }
  return (largeCols: largeCols, smallCols: smallCols);
}

/// Structured Bento collage layout kinds (Phase 14-3a).
enum TopicHubBentoLayoutKind { narrow1Plus2, wide1Plus4 }

/// Role of a slot inside a [TopicHubBentoRow].
enum TopicHubBentoSlotRole { primary, secondary }

/// One slot in a structured Bento row; [recommendedMaxCovers] enforces the
/// 3:4 cover floor without ever padding placeholder slots.
class TopicHubBentoSlot {
  final TopicAlbum album;
  final TopicHubBentoSlotRole role;
  final int slotIndex;
  final int recommendedMaxCovers;
  const TopicHubBentoSlot({
    required this.album,
    required this.role,
    required this.slotIndex,
    required this.recommendedMaxCovers,
  });
}

/// Structured rectangular Bento collage row (1+2 narrow / 1+4 wide).
/// First element of [slots] is always [TopicHubBentoSlotRole.primary].
class TopicHubBentoRow extends TopicHubFlatRow {
  final String sectionId;
  final TopicHubGroupSectionKind kind;
  final TopicHubBentoLayoutKind layoutKind;
  final List<TopicHubBentoSlot> slots;
  const TopicHubBentoRow({
    required this.sectionId,
    required this.kind,
    required this.layoutKind,
    required this.slots,
  });
}

/// Responsive breakpoint and accessibility guard for Bento collage mode.
/// Returns `null` when width < 340dp or textScaleFactor > 1.3.
TopicHubBentoLayoutKind? resolveTopicHubBentoLayoutKind({
  required double width,
  double textScaleFactor = 1.0,
}) {
  if (width < 340.0 || textScaleFactor > 1.3) return null;
  if (width >= 720.0) return TopicHubBentoLayoutKind.wide1Plus4;
  return TopicHubBentoLayoutKind.narrow1Plus2;
}

/// Sections eligible for Bento collage layout (excludes flat, featured,
/// compactShowcase, longTail, and small/single manual buckets).
bool isTopicHubSectionEligibleForBento(TopicHubGroupSection section) {
  return switch (section.kind) {
    TopicHubGroupSectionKind.standard ||
    TopicHubGroupSectionKind.sourceCategory => true,
    TopicHubGroupSectionKind.manualBucket =>
      section.id != 'wc:small' && section.id != 'wc:single',
    TopicHubGroupSectionKind.flat ||
    TopicHubGroupSectionKind.featured ||
    TopicHubGroupSectionKind.compactShowcase ||
    TopicHubGroupSectionKind.longTail => false,
  };
}

/// Plans structured Bento rows for [section] while preserving user sort order.
/// Blocks containing only unpinned single-work albums fall back to equal-size
/// small grid batches; incomplete trailing remainders avoid awkward holes.
List<TopicHubFlatRow> buildTopicHubBentoSectionRows({
  required TopicHubGroupSection section,
  required TopicHubBentoLayoutKind layoutKind,
  required int tailColumns,
}) {
  final rows = <TopicHubFlatRow>[];
  final albums = section.albums;
  if (albums.isEmpty) return rows;

  final safeTailCols = math.max(1, tailColumns);
  final chunkSize = layoutKind == TopicHubBentoLayoutKind.wide1Plus4 ? 5 : 3;

  int? pickPrimaryIndex(List<TopicAlbum> chunk) {
    int? bestIdx;
    for (var i = 0; i < chunk.length; i++) {
      final a = chunk[i];
      if (!a.isPinned && a.workCount < 2) continue;
      if (bestIdx == null) {
        bestIdx = i;
        continue;
      }
      final best = chunk[bestIdx];
      final cmp = _chainCmp([
        (a.isPinned ? 0 : 1).compareTo(best.isPinned ? 0 : 1),
        (a.workCount >= 2 ? 0 : 1).compareTo(best.workCount >= 2 ? 0 : 1),
        best.totalReadSeconds.compareTo(a.totalReadSeconds),
        best.workCount.compareTo(a.workCount),
        i.compareTo(bestIdx),
      ]);
      if (cmp < 0) bestIdx = i;
    }
    return bestIdx;
  }

  TopicHubBentoRow buildRow(
    List<TopicAlbum> chunk,
    TopicHubBentoLayoutKind kind,
    int primaryIdx,
  ) {
    final primary = chunk[primaryIdx];
    final primaryCovers = primary.workCount >= 4
        ? 4
        : primary.workCount.clamp(1, 3);
    final slots = <TopicHubBentoSlot>[
      TopicHubBentoSlot(
        album: primary,
        role: TopicHubBentoSlotRole.primary,
        slotIndex: 0,
        recommendedMaxCovers: primaryCovers,
      ),
    ];
    var nextSlot = 1;
    for (var i = 0; i < chunk.length; i++) {
      if (i == primaryIdx) continue;
      slots.add(
        TopicHubBentoSlot(
          album: chunk[i],
          role: TopicHubBentoSlotRole.secondary,
          slotIndex: nextSlot++,
          recommendedMaxCovers: 1,
        ),
      );
    }
    return TopicHubBentoRow(
      sectionId: section.id,
      kind: section.kind,
      layoutKind: kind,
      slots: slots,
    );
  }

  void appendTail(List<TopicAlbum> rest) {
    for (var i = 0; i < rest.length; i += safeTailCols) {
      rows.add(
        TopicHubAlbumBatchRow(
          sectionId: section.id,
          kind: section.kind,
          albums: rest.sublist(i, math.min(i + safeTailCols, rest.length)),
          mixedTier: TopicHubMixedRowTier.small,
          explicitColumns: safeTailCols,
        ),
      );
    }
  }

  var offset = 0;
  while (albums.length - offset >= chunkSize) {
    final chunk = albums.sublist(offset, offset + chunkSize);
    final primaryIdx = pickPrimaryIndex(chunk);
    if (primaryIdx != null) {
      rows.add(buildRow(chunk, layoutKind, primaryIdx));
    } else {
      appendTail(chunk);
    }
    offset += chunkSize;
  }

  final remainder = albums.sublist(offset);
  if (remainder.isNotEmpty) {
    if (layoutKind == TopicHubBentoLayoutKind.wide1Plus4 &&
        remainder.length >= 3) {
      final primaryIdx = pickPrimaryIndex(remainder);
      if (primaryIdx != null) {
        final primary = remainder[primaryIdx];
        final others = <TopicAlbum>[
          for (var i = 0; i < remainder.length; i++)
            if (i != primaryIdx) remainder[i],
        ];
        final narrowChunk = <TopicAlbum>[primary, ...others.take(2)];
        rows.add(buildRow(narrowChunk, TopicHubBentoLayoutKind.narrow1Plus2, 0));
        final tail = others.skip(2).toList();
        if (tail.isNotEmpty) appendTail(tail);
      } else {
        appendTail(remainder);
      }
    } else {
      appendTail(remainder);
    }
  }
  return rows;
}

List<TopicHubFlatRow> buildTopicHubFlatRows(
  TopicHubGroupingPlan plan, {
  required int Function(TopicHubGroupSectionKind kind) columnsForKind,
  int Function(TopicHubGroupSection section)? columnsForSection,
  Set<String> expandedSectionIds = const {},
  Set<String> collapsedSectionIds = const {},
  int chipBatchRowSize = 4,
  int longTailVisibleLimit = 24,
  bool showSectionHeaderForFlat = false,
  bool mergeSmallTopics = false,
  int mergedColumns = 1,
  bool enableMixedGrid = false,
  ({int largeCols, int smallCols})? Function(TopicHubGroupSection section)?
  mixedColumnsForSection,
  bool enableBento = false,
  ({TopicHubBentoLayoutKind layoutKind, int tailColumns})? Function(
    TopicHubGroupSection section,
  )?
  bentoConfigForSection,
}) {
  final rows = <TopicHubFlatRow>[];
  for (final section in plan.sections) {
    final collapsed = section.defaultCollapsed
        ? !expandedSectionIds.contains(section.id)
        : collapsedSectionIds.contains(section.id);
    final isFlat = section.kind == TopicHubGroupSectionKind.flat;
    if (!isFlat || showSectionHeaderForFlat) {
      rows.add(
        TopicHubSectionHeaderRow(section: section, collapsed: collapsed),
      );
    }
    if (collapsed) continue;
    final bentoCfg =
        (enableBento &&
            bentoConfigForSection != null &&
            isTopicHubSectionEligibleForBento(section))
        ? bentoConfigForSection(section)
        : null;
    if (bentoCfg != null) {
      rows.addAll(
        buildTopicHubBentoSectionRows(
          section: section,
          layoutKind: bentoCfg.layoutKind,
          tailColumns: bentoCfg.tailColumns,
        ),
      );
      continue;
    }
    final mixedCols =
        (enableMixedGrid &&
            mixedColumnsForSection != null &&
            isTopicHubSectionEligibleForMixedGrid(section))
        ? mixedColumnsForSection(section)
        : null;
    if (section.kind == TopicHubGroupSectionKind.longTail) {
      final limit = math.max(0, longTailVisibleLimit);
      final visible = section.albums.take(limit).toList();
      final batch = math.max(1, chipBatchRowSize);
      for (var i = 0; i < visible.length; i += batch) {
        rows.add(
          TopicHubChipBatchRow(
            sectionId: section.id,
            albums: visible.sublist(i, math.min(i + batch, visible.length)),
            startIndex: i,
          ),
        );
      }
      if (section.albums.length > visible.length) {
        rows.add(
          TopicHubShowMoreRow(
            sectionId: section.id,
            visibleCount: visible.length,
            totalCount: section.albums.length,
          ),
        );
      }
    } else if (mixedCols != null) {
      final largeAlbums = <TopicAlbum>[];
      final smallAlbums = <TopicAlbum>[];
      for (final a in section.albums) {
        if (classifyTopicHubMixedTier(section, a) ==
            TopicHubMixedRowTier.large) {
          largeAlbums.add(a);
        } else {
          smallAlbums.add(a);
        }
      }
      final largeCols = mixedCols.largeCols.clamp(1, 999);
      final smallCols = mixedCols.smallCols.clamp(1, 999);
      for (var i = 0; i < largeAlbums.length; i += largeCols) {
        rows.add(
          TopicHubAlbumBatchRow(
            sectionId: section.id,
            kind: section.kind,
            albums: largeAlbums.sublist(
              i,
              math.min(i + largeCols, largeAlbums.length),
            ),
            mixedTier: TopicHubMixedRowTier.large,
            explicitColumns: largeCols,
          ),
        );
      }
      for (var i = 0; i < smallAlbums.length; i += smallCols) {
        rows.add(
          TopicHubAlbumBatchRow(
            sectionId: section.id,
            kind: section.kind,
            albums: smallAlbums.sublist(
              i,
              math.min(i + smallCols, smallAlbums.length),
            ),
            mixedTier: TopicHubMixedRowTier.small,
            explicitColumns: smallCols,
          ),
        );
      }
    } else if (mergeSmallTopics &&
        (section.id == 'tier:compact' ||
            section.id == 'wc:small' ||
            section.id == 'wc:single' ||
            section.kind == TopicHubGroupSectionKind.sourceCategory)) {
      final isSourceCategoryMerge =
          section.kind == TopicHubGroupSectionKind.sourceCategory;
      final eligible = <TopicAlbum>[];
      final regular = <TopicAlbum>[];
      for (final a in section.albums) {
        if (a.workCount <= 2 &&
            !a.isPinned &&
            a.kind != TopicKind.custom &&
            !a.id.startsWith('merged:')) {
          eligible.add(a);
        } else {
          regular.add(a);
        }
      }
      if (isSourceCategoryMerge && eligible.length < 2) {
        final columns =
            (columnsForSection?.call(section) ?? columnsForKind(section.kind))
                .clamp(1, 999);
        for (var i = 0; i < section.albums.length; i += columns) {
          rows.add(
            TopicHubAlbumBatchRow(
              sectionId: section.id,
              kind: section.kind,
              albums: section.albums.sublist(
                i,
                math.min(i + columns, section.albums.length),
              ),
            ),
          );
        }
        continue;
      }
      // Same primary source first, then similar reading-time band.
      eligible.sort((a, b) {
        int band(TopicAlbum x) => x.totalReadSeconds >= 10800
            ? 3
            : x.totalReadSeconds >= 1800
            ? 2
            : x.totalReadSeconds > 0
            ? 1
            : 0;
        return _chainCmp([
          primarySourceKeyForTopicAlbum(
            a,
          ).compareTo(primarySourceKeyForTopicAlbum(b)),
          band(b).compareTo(band(a)),
          b.totalReadSeconds.compareTo(a.totalReadSeconds),
          a.id.compareTo(b.id),
        ]);
      });
      final mergedGroups = <List<TopicAlbum>>[];
      var i = 0;
      while (i < eligible.length) {
        final remaining = eligible.length - i;
        if (remaining == 1) {
          regular.add(eligible[i]);
          break;
        }
        final take = remaining == 4 ? 2 : math.min(3, remaining);
        mergedGroups.add(eligible.sublist(i, i + take));
        i += take;
      }
      void appendMergedRows() {
        if (mergedColumns >= 2) {
          for (var g = 0; g < mergedGroups.length; g += 2) {
            rows.add(
              TopicHubMergedAlbumRow(
                sectionId: section.id,
                albums: mergedGroups[g],
                pairedAlbums: g + 1 < mergedGroups.length
                    ? mergedGroups[g + 1]
                    : null,
              ),
            );
          }
        } else {
          for (final group in mergedGroups) {
            rows.add(
              TopicHubMergedAlbumRow(sectionId: section.id, albums: group),
            );
          }
        }
      }

      void appendRegularRows() {
        final columns =
            (columnsForSection?.call(section) ?? columnsForKind(section.kind))
                .clamp(1, 999);
        for (var j = 0; j < regular.length; j += columns) {
          rows.add(
            TopicHubAlbumBatchRow(
              sectionId: section.id,
              kind: section.kind,
              albums: regular.sublist(j, math.min(j + columns, regular.length)),
            ),
          );
        }
      }

      if (isSourceCategoryMerge) {
        // Keep regular multi-work topics above merged mega-topics in source groups.
        appendRegularRows();
        appendMergedRows();
      } else {
        appendMergedRows();
        appendRegularRows();
      }
    } else {
      final columns =
          (columnsForSection?.call(section) ?? columnsForKind(section.kind))
              .clamp(1, 999);
      for (var i = 0; i < section.albums.length; i += columns) {
        rows.add(
          TopicHubAlbumBatchRow(
            sectionId: section.id,
            kind: section.kind,
            albums: section.albums.sublist(
              i,
              math.min(i + columns, section.albums.length),
            ),
          ),
        );
      }
    }
  }
  return rows;
}

/// Revisit signal: true revisit count wins, session chunks are the
/// honest fallback (Stage 8-TopicPolish-4).
/// Shallow-read display denoise predicate (SmartGroup-1a):
/// presentation only; never changes progress, counts, custom
/// evaluation, sorting or grouping. Zero seconds is excluded so
/// legacy records without a timer are not misclassified, and a
/// known single-chapter work is never shallow.
bool isShallowReadWork(TopicWorkItem w) =>
    w.readProgress != TopicReadProgress.finished &&
    w.totalReadSeconds > 0 &&
    w.totalReadSeconds < 60 &&
    (w.historyEp == null || w.historyEp! <= 1) &&
    (w.historyPage == null || w.historyPage! <= 1) &&
    (w.chapterCount == null || w.chapterCount! > 1) &&
    topicWorkRevisitSignal(w) < 2 &&
    w.userRating == null &&
    w.commentCount == 0;

int topicWorkRevisitSignal(TopicWorkItem w) =>
    w.revisitCount > 0 ? w.revisitCount : w.sessionChunks;

/// Deterministic cover-selection reading weight (Stage 14-6).
/// Pure (no clock dependency): reading duration dominates with diminishing
/// returns, refined by revisit depth, reading progress, rating/comments, and
/// favorite status.
double topicWorkCoverReadingWeight(TopicWorkItem w) {
  final duration = w.totalReadSeconds > 0
      ? math.min(60.0, math.sqrt(w.totalReadSeconds.toDouble()) * 0.8)
      : 0.0;
  final revisit = math.min(15.0, topicWorkRevisitSignal(w) * 3.0);
  final progress = w.readProgress == TopicReadProgress.finished
      ? 8.0
      : (w.readProgress == TopicReadProgress.reading
            ? 6.0
            : (w.hasProgress ? 4.0 : 0.0));
  final feedback =
      (w.userRating != null && w.userRating! >= 4.0 ? 8.0 : 0.0) +
      (w.commentCount > 0 ? 3.0 : 0.0);
  final favorite = w.inFavorite ? 4.0 : 0.0;
  return duration + revisit + progress + feedback + favorite;
}

/// Optional weighted cover slices (WeightedSlice-1): returns null
/// (uniform) when disabled, fewer than 2 covers, or scores are
/// near-identical; otherwise gently compressed positive weights.
List<double>? computeTopicCoverSliceWeights(
  TopicAlbum album,
  List<({String cover, String memberKey})> covers, {
  required bool enabled,
  int? nowMs,
}) {
  if (!enabled || covers.length < 2) return null;
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  double scoreFor(String memberKey) {
    TopicWorkItem? w;
    for (final item in album.works) {
      if (item.workKey == memberKey || item.memberKeys.contains(memberKey)) {
        w = item;
        break;
      }
    }
    if (w == null) return 1.0;
    var score =
        1.0 + math.log(1 + math.max(0, w.totalReadSeconds) / 60.0) * 0.9;
    final last = w.lastReadAtMs;
    if (last != null && last > 0) {
      final ageDays = math.max(0.0, (now - last) / 86400000.0);
      score += 1.4 * math.exp(-ageDays / 30.0);
    }
    if (w.readProgress == TopicReadProgress.reading) score += 0.8;
    score += math.log(1 + topicWorkRevisitSignal(w)) * 0.5;
    if (w.userRating != null) score += (w.userRating! / 5.0) * 0.8;
    if (w.inFavorite) score += 0.35;
    if (w.commentCount > 0) score += 0.35;
    return score;
  }

  final scores = [for (final c in covers) scoreFor(c.memberKey)];
  final minScore = scores.reduce(math.min);
  final maxScore = scores.reduce(math.max);
  if (maxScore - minScore < 0.15) return null;
  return [
    for (final score in scores)
      math.pow(score / minScore, 0.55).toDouble().clamp(1.0, 2.2),
  ];
}

/// Strict never-read: no progress/history/time/revisit signal at
/// all. Favorite state and added time never affect this.
bool isTopicWorkNeverRead(TopicWorkItem w) =>
    w.readProgress == TopicReadProgress.unread &&
    !w.inHistory &&
    !w.hasProgress &&
    w.totalReadSeconds <= 0 &&
    (w.lastReadAtMs == null || w.lastReadAtMs! <= 0) &&
    w.revisitCount <= 0 &&
    w.sessionChunks <= 0;

/// Single source of truth for whether a work counts as "in progress" across
/// album counters, stats cards and smart topics (Phase 14-1).
bool isTopicWorkInProgress(TopicWorkItem w) =>
    w.readProgress == TopicReadProgress.reading;

/// Mutually exclusive reading-depth layer for one work (Phase 14-1).
enum TopicWorkDepth { unread, finished, skimmed, dormant, reading }

/// Deterministic top-down classification into one exclusive [TopicWorkDepth]:
/// `unread -> finished -> skimmed -> dormant -> reading`.
TopicWorkDepth topicWorkDepth(TopicWorkItem w, int nowMs) {
  if (isTopicWorkNeverRead(w)) return TopicWorkDepth.unread;
  if (w.readProgress == TopicReadProgress.finished) {
    return TopicWorkDepth.finished;
  }
  final atKnownLastPage =
      w.historyMaxPage != null &&
      w.historyMaxPage! > 0 &&
      (w.historyPage ?? 0) >= w.historyMaxPage!;
  final isSkimmed =
      w.totalReadSeconds < 180 &&
      (w.historyEp ?? 0) <= 1 &&
      topicWorkRevisitSignal(w) < 2 &&
      w.userRating == null &&
      w.commentCount == 0 &&
      !atKnownLastPage &&
      (w.totalReadSeconds > 0 || (w.historyPage ?? 0) <= 3);
  if (isSkimmed) return TopicWorkDepth.skimmed;
  if (w.lastReadAtMs == null ||
      w.lastReadAtMs! <= 0 ||
      (nowMs - w.lastReadAtMs!) >= 30 * 86400000) {
    return TopicWorkDepth.dormant;
  }
  return TopicWorkDepth.reading;
}

class TopicWorkDepthCounts {
  final int reading;
  final int skimmed;
  final int dormant;
  final int finished;
  final int unread;

  const TopicWorkDepthCounts({
    this.reading = 0,
    this.skimmed = 0,
    this.dormant = 0,
    this.finished = 0,
    this.unread = 0,
  });

  int get total => reading + skimmed + dormant + finished + unread;
}

TopicWorkDepthCounts countTopicWorkDepths(
  Iterable<TopicWorkItem> works,
  int nowMs,
) {
  var reading = 0, skimmed = 0, dormant = 0, finished = 0, unread = 0;
  for (final w in works) {
    switch (topicWorkDepth(w, nowMs)) {
      case TopicWorkDepth.reading:
        reading++;
      case TopicWorkDepth.skimmed:
        skimmed++;
      case TopicWorkDepth.dormant:
        dormant++;
      case TopicWorkDepth.finished:
        finished++;
      case TopicWorkDepth.unread:
        unread++;
    }
  }
  return TopicWorkDepthCounts(
    reading: reading,
    skimmed: skimmed,
    dormant: dormant,
    finished: finished,
    unread: unread,
  );
}

/// Dormant: read before, not finished, last read at least 30 days
/// ago (exactly 30 days counts). Never-read, finished and
/// timestamp-less works are never dormant.
bool isTopicWorkDormant(TopicWorkItem w, int nowMs) =>
    !isTopicWorkNeverRead(w) &&
    w.readProgress != TopicReadProgress.finished &&
    w.lastReadAtMs != null &&
    w.lastReadAtMs! > 0 &&
    nowMs - w.lastReadAtMs! >= 30 * 86400000;

/// Weighted recommendation (moved verbatim from the hub page in
/// Stage 8-TopicPolish-4): in-progress and read time signal
/// continue-reading value, favorites signal intent, and richer
/// cross-source metadata breaks ties. Pure and deterministic.
double topicWorkRecommendedScore(TopicWorkItem w) {
  var score = 0.0;
  if (w.hasProgress) score += 40;
  if (w.inHistory) score += 10;
  if (w.inFavorite) score += 25;
  // Diminishing returns past ~2 hours of reading.
  final secs = w.totalReadSeconds.clamp(0, 7200);
  score += secs / 7200 * 30;
  score += w.maxSourceTier * 3;
  score += w.canonicalTags.length.clamp(0, 8) * 0.5;
  if ((w.author ?? '').isNotEmpty) score += 2;
  if ((w.cover ?? '').isNotEmpty) score += 2;
  if (w.memberKeys.length > 1) score += 3;
  return score;
}

/// Smart weighted score, capped at 100: state 28 + recency 22 +
/// duration 16 + revisit 14 + favorite 12 + quality 8. Only real
/// signals; unknown chapter counts never fabricate progress.
double topicWorkSmartScore(TopicWorkItem w, int nowMs) {
  final finished = w.readProgress == TopicReadProgress.finished;
  final reading =
      !finished &&
      (w.readProgress == TopicReadProgress.reading ||
          w.hasProgress ||
          w.totalReadSeconds > 0 ||
          w.inHistory);
  var score = finished ? 4.0 : (reading ? 28.0 : 14.0);
  double ageDays(int ms) => math.max(0.0, (nowMs - ms) / 86400000.0);
  final last = w.lastReadAtMs;
  if (last != null && last > 0) {
    final age = ageDays(last);
    score += reading
        ? 6 + 16 * math.exp(-age / 45)
        : finished
        ? 22 * math.exp(-age / 60)
        : 22 * math.exp(-age / 30);
  } else if (w.addedAtMs != null && w.addedAtMs! > 0) {
    score += math.min(10.0, 10 * math.exp(-ageDays(w.addedAtMs!) / 90));
  }
  final secs = math.min(math.max(w.totalReadSeconds, 0), 36000);
  score += 16 * math.log(1 + secs) / math.log(36001);
  score += 14 * math.min(topicWorkRevisitSignal(w), 10) / 10;
  if (w.inFavorite) score += 12;
  score += math.min(math.max(w.maxSourceTier, 0), 3) / 3 * 4;
  score += math.min(w.canonicalTags.length, 8) / 8 * 2;
  if ((w.author ?? '').trim().isNotEmpty) score += 1;
  if ((w.cover ?? '').trim().isNotEmpty) score += 1;
  return math.min(100.0, score);
}

/// Album work sorting (Stage 8-TopicPolish-4). Scores are
/// precomputed once (no exp/log inside the comparator) and the
/// original index is the final tiebreak, so ordering is stable
/// and deterministic. Sorting never adds or drops works.
List<TopicWorkItem> sortTopicAlbumWorks(
  List<TopicWorkItem> works,
  TopicAlbumSort sort, {
  int? nowMs,
  TopicFollowRuntimeStatus followStatus =
      const TopicFollowRuntimeStatus.empty(),
  TopicObservedUpdateIndex observedUpdates =
      const TopicObservedUpdateIndex.empty(),
}) {
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  final observedCache = sort == TopicAlbumSort.recentObservedUpdates
      ? Map<TopicWorkItem, TopicObservedWorkDiff?>.identity()
      : null;
  if (observedCache != null) {
    for (final w in works) {
      observedCache[w] = observedUpdates.lookupWork(w);
    }
  }
  int byTitle(TopicWorkItem a, TopicWorkItem b) {
    final t = (a.title ?? a.workKey).toLowerCase().compareTo(
      (b.title ?? b.workKey).toLowerCase(),
    );
    return t != 0 ? t : a.workKey.compareTo(b.workKey);
  }

  int descNum(num? a, num? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1; // null sinks
    if (b == null) return -1;
    return b.compareTo(a);
  }

  int ascNum(num? a, num? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return a.compareTo(b);
  }

  int chain(List<int> parts) {
    for (final p in parts) {
      if (p != 0) return p;
    }
    return 0;
  }

  bool knownProgress(TopicWorkItem w) =>
      (w.chapterCount ?? 0) > 0 && (w.historyEp ?? 0) > 0;
  double ratio(TopicWorkItem w) =>
      knownProgress(w) ? w.historyEp! / w.chapterCount! : 0;

  int dormantLayer(TopicWorkItem w) => isTopicWorkDormant(w, now)
      ? 0
      : w.readProgress == TopicReadProgress.finished
      ? 1
      : isTopicWorkNeverRead(w)
      ? 3
      : 2;
  int neverLayer(TopicWorkItem w) => isTopicWorkNeverRead(w)
      ? 0
      : w.readProgress == TopicReadProgress.finished
      ? 2
      : 1;
  int progressLayer(TopicWorkItem w) =>
      w.readProgress == TopicReadProgress.finished
      ? 3
      : knownProgress(w)
      ? 0
      : isTopicWorkNeverRead(w)
      ? 2
      : 1;

  final decorated = <({int index, TopicWorkItem work, double score})>[
    for (var i = 0; i < works.length; i++)
      (
        index: i,
        work: works[i],
        score: switch (sort) {
          TopicAlbumSort.recommended => topicWorkRecommendedScore(works[i]),
          TopicAlbumSort.smart => topicWorkSmartScore(works[i], now),
          _ => 0.0,
        },
      ),
  ];
  decorated.sort((x, y) {
    final a = x.work;
    final b = y.work;
    final primary = switch (sort) {
      TopicAlbumSort.recommended ||
      TopicAlbumSort.smart => y.score.compareTo(x.score),
      TopicAlbumSort.readingTime => b.totalReadSeconds.compareTo(
        a.totalReadSeconds,
      ),
      TopicAlbumSort.title => byTitle(a, b),
      TopicAlbumSort.addedTime => descNum(
        (a.addedAtMs ?? 0) > 0 ? a.addedAtMs : null,
        (b.addedAtMs ?? 0) > 0 ? b.addedAtMs : null,
      ),
      TopicAlbumSort.recentRead => chain([
        descNum(
          (a.lastReadAtMs ?? 0) > 0 ? a.lastReadAtMs : null,
          (b.lastReadAtMs ?? 0) > 0 ? b.lastReadAtMs : null,
        ),
        b.totalReadSeconds.compareTo(a.totalReadSeconds),
      ]),
      TopicAlbumSort.dormant => chain([
        dormantLayer(a).compareTo(dormantLayer(b)),
        if (dormantLayer(a) == 3 && dormantLayer(b) == 3)
          descNum(a.addedAtMs, b.addedAtMs)
        else ...[
          ascNum(
            (a.lastReadAtMs ?? 0) > 0 ? a.lastReadAtMs : null,
            (b.lastReadAtMs ?? 0) > 0 ? b.lastReadAtMs : null,
          ),
          b.totalReadSeconds.compareTo(a.totalReadSeconds),
          topicWorkRevisitSignal(b).compareTo(topicWorkRevisitSignal(a)),
        ],
      ]),
      TopicAlbumSort.neverRead => chain([
        neverLayer(a).compareTo(neverLayer(b)),
        if (neverLayer(a) == 0 && neverLayer(b) == 0) ...[
          (b.inFavorite ? 1 : 0).compareTo(a.inFavorite ? 1 : 0),
          descNum(a.addedAtMs, b.addedAtMs),
        ] else ...[
          descNum(a.lastReadAtMs, b.lastReadAtMs),
          b.totalReadSeconds.compareTo(a.totalReadSeconds),
        ],
      ]),
      TopicAlbumSort.revisit => chain([
        topicWorkRevisitSignal(b).compareTo(topicWorkRevisitSignal(a)),
        b.totalReadSeconds.compareTo(a.totalReadSeconds),
        descNum(a.lastReadAtMs, b.lastReadAtMs),
      ]),
      TopicAlbumSort.progress => chain([
        progressLayer(a).compareTo(progressLayer(b)),
        ratio(b).compareTo(ratio(a)),
        (b.historyEp ?? 0).compareTo(a.historyEp ?? 0),
        b.totalReadSeconds.compareTo(a.totalReadSeconds),
      ]),
      TopicAlbumSort.chapterCount => chain([
        descNum(
          (a.chapterCount ?? 0) > 0 ? a.chapterCount : null,
          (b.chapterCount ?? 0) > 0 ? b.chapterCount : null,
        ),
        (b.historyEp ?? 0).compareTo(a.historyEp ?? 0),
      ]),
      TopicAlbumSort.rating => chain([
        descNum(a.userRating, b.userRating),
        b.commentCount.compareTo(a.commentCount),
        descNum(a.lastCommentedAtMs, b.lastCommentedAtMs),
      ]),
      TopicAlbumSort.recentCommented => chain([
        descNum(
          (a.lastCommentedAtMs ?? 0) > 0 ? a.lastCommentedAtMs : null,
          (b.lastCommentedAtMs ?? 0) > 0 ? b.lastCommentedAtMs : null,
        ),
        b.commentCount.compareTo(a.commentCount),
        descNum(a.userRating, b.userRating),
      ]),
      TopicAlbumSort.commentCount => chain([
        descNum(
          a.commentCount > 0 ? a.commentCount : null,
          b.commentCount > 0 ? b.commentCount : null,
        ),
        descNum(a.lastCommentedAtMs, b.lastCommentedAtMs),
        descNum(a.userRating, b.userRating),
      ]),
      TopicAlbumSort.followStatus => chain([
        followStatus.followLayer(a).compareTo(followStatus.followLayer(b)),
        followStatus.catchUpUnread(b).compareTo(followStatus.catchUpUnread(a)),
      ]),
      TopicAlbumSort.recentObservedUpdates => () {
        final da = observedCache![a];
        final db = observedCache[b];
        final hasA = da?.hasObservedDiff ?? false;
        final hasB = db?.hasObservedDiff ?? false;
        final unseenA = hasA && (da?.unseen ?? false);
        final unseenB = hasB && (db?.unseen ?? false);
        return chain([
          (hasB ? 1 : 0).compareTo(hasA ? 1 : 0),
          (unseenB ? 1 : 0).compareTo(unseenA ? 1 : 0),
          (db?.latestEventAtMs ?? 0).compareTo(da?.latestEventAtMs ?? 0),
          (db?.addedChapterCount ?? 0).compareTo(da?.addedChapterCount ?? 0),
          (db?.lastCheckAtMs ?? 0).compareTo(da?.lastCheckAtMs ?? 0),
          descNum(
            (a.lastReadAtMs ?? 0) > 0 ? a.lastReadAtMs : null,
            (b.lastReadAtMs ?? 0) > 0 ? b.lastReadAtMs : null,
          ),
          a.workKey.compareTo(b.workKey),
        ]);
      }(),
    };
    if (primary != 0) return primary;
    if (sort == TopicAlbumSort.addedTime) {
      return x.index.compareTo(y.index);
    }
    // Historic tiebreak for the original three sorts, kept exact:
    // reading seconds desc, then title. New sorts share it after
    // their own primary keys (smart adds last-read first).
    if (sort == TopicAlbumSort.smart) {
      final last = descNum(a.lastReadAtMs, b.lastReadAtMs);
      if (last != 0) return last;
    }
    final secs = b.totalReadSeconds.compareTo(a.totalReadSeconds);
    if (secs != 0) return secs;
    final title = byTitle(a, b);
    return title != 0 ? title : x.index.compareTo(y.index);
  });
  return [for (final d in decorated) d.work];
}

/// One album-page work group. [primaryCount] is only set for
/// multi-tag grouping (scheme B): works before it are first hits,
/// the rest already appeared in an earlier group.
class TopicAlbumWorkGroup {
  final String id;

  /// Normalized raw identity for tag groups (`tag:<raw-lower>`),
  /// stable across display-translation toggles; null elsewhere.
  final String? canonicalId;
  final List<TopicWorkItem> works;
  final int? primaryCount;
  const TopicAlbumWorkGroup({
    required this.id,
    required this.works,
    this.primaryCount,
    this.canonicalId,
  });
}

/// Album work grouping (Stage 8-TopicPolish-4; tag/addedTime in
/// TopicDetailUpgrade-1): stable partition for historic modes,
/// input order kept inside a bucket, empty buckets omitted.
/// Scheme A tag grouping is exact-once; scheme B repeats works
/// across candidate tags with repeats sunk after [primaryCount].
List<TopicAlbumWorkGroup> groupTopicAlbumWorks(
  List<TopicWorkItem> works,
  TopicAlbumGroupBy groupBy, {
  required int nowMs,
  TopicAlbum? parentAlbum,
  bool tagMultiAssign = false,
  Map<String, String>? tagDictionary,
  bool translateTags = true,
  int minTagGroupCount = 2,
  TopicFollowRuntimeStatus followStatus =
      const TopicFollowRuntimeStatus.empty(),
  TopicObservedUpdateIndex observedUpdates =
      const TopicObservedUpdateIndex.empty(),
}) {
  if (works.isEmpty) return const [];
  if (groupBy == TopicAlbumGroupBy.none) {
    return [
      TopicAlbumWorkGroup(id: 'all', works: [...works]),
    ];
  }
  if (groupBy == TopicAlbumGroupBy.tag) {
    String norm(String v) => v.trim().toLowerCase();
    String display(String raw) => translateTopicTagForDisplay(
      raw.trim(),
      enabled: translateTags,
      dictionary: tagDictionary,
    ).trim();
    final parentKeys = <String>{};
    if (parentAlbum != null && parentAlbum.kind == TopicKind.tag) {
      final rawId = parentAlbum.id.startsWith('auto:tag:')
          ? parentAlbum.id.substring('auto:tag:'.length)
          : parentAlbum.id;
      for (final v in [rawId, parentAlbum.title]) {
        if (v.trim().isEmpty) continue;
        parentKeys.add(norm(v));
        parentKeys.add(norm(display(v)));
      }
    }
    final remainingByWork = <String, List<String>>{};
    final counts = <String, int>{};
    final labelByKey = <String, String>{};
    final rawKeyByKey = <String, String>{};
    for (final w in works) {
      final seen = <String>{};
      final tags = <String>[];
      for (final raw in w.canonicalTags) {
        final trimmed = raw.trim();
        if (trimmed.isEmpty) continue;
        final shown = display(trimmed);
        if (parentKeys.contains(norm(trimmed)) ||
            parentKeys.contains(norm(shown))) {
          continue;
        }
        final key = norm(shown);
        if (key.isEmpty || !seen.add(key)) continue;
        tags.add(key);
        labelByKey.putIfAbsent(key, () => shown);
        rawKeyByKey.putIfAbsent(key, () => norm(trimmed));
        counts[key] = (counts[key] ?? 0) + 1;
      }
      remainingByWork[w.workKey] = tags;
    }
    final threshold = minTagGroupCount < 1 ? 1 : minTagGroupCount;
    final candidates =
        [
          for (final e in counts.entries)
            if (e.value >= threshold) e.key,
        ]..sort((a, b) {
          final byCount = counts[b]!.compareTo(counts[a]!);
          if (byCount != 0) return byCount;
          final byLabel = norm(labelByKey[a]!).compareTo(norm(labelByKey[b]!));
          return byLabel != 0 ? byLabel : a.compareTo(b);
        });
    final candidateSet = candidates.toSet();
    final onlySelf = <TopicWorkItem>[];
    final other = <TopicWorkItem>[];
    final byCandidate = <String, List<TopicWorkItem>>{
      for (final c in candidates) c: [],
    };
    if (!tagMultiAssign) {
      for (final w in works) {
        final tags = remainingByWork[w.workKey] ?? const <String>[];
        if (tags.isEmpty) {
          onlySelf.add(w);
          continue;
        }
        String? chosen;
        for (final c in candidates) {
          if (tags.contains(c)) {
            chosen = c;
            break;
          }
        }
        if (chosen == null) {
          other.add(w);
        } else {
          byCandidate[chosen]!.add(w);
        }
      }
      return [
        for (final c in candidates)
          if (byCandidate[c]!.isNotEmpty)
            TopicAlbumWorkGroup(
              id: 'tag:${labelByKey[c]}',
              canonicalId: 'tag:${rawKeyByKey[c] ?? c}',
              works: byCandidate[c]!,
            ),
        if (onlySelf.isNotEmpty)
          TopicAlbumWorkGroup(id: 'tag:__only_self__', works: onlySelf),
        if (other.isNotEmpty)
          TopicAlbumWorkGroup(id: 'tag:__other_tags__', works: other),
      ];
    }
    for (final w in works) {
      final tags = remainingByWork[w.workKey] ?? const <String>[];
      if (tags.isEmpty) {
        onlySelf.add(w);
      } else if (!tags.any(candidateSet.contains)) {
        other.add(w);
      }
    }
    final seenWorkKeys = <String>{};
    final out = <TopicAlbumWorkGroup>[];
    for (final c in candidates) {
      final primary = <TopicWorkItem>[];
      final secondary = <TopicWorkItem>[];
      for (final w in works) {
        if (!(remainingByWork[w.workKey] ?? const <String>[]).contains(c)) {
          continue;
        }
        if (seenWorkKeys.add(w.workKey)) {
          primary.add(w);
        } else {
          secondary.add(w);
        }
      }
      if (primary.isEmpty && secondary.isEmpty) continue;
      out.add(
        TopicAlbumWorkGroup(
          id: 'tag:${labelByKey[c]}',
          canonicalId: 'tag:${rawKeyByKey[c] ?? c}',
          works: [...primary, ...secondary],
          primaryCount: primary.length,
        ),
      );
    }
    if (onlySelf.isNotEmpty) {
      out.add(TopicAlbumWorkGroup(id: 'tag:__only_self__', works: onlySelf));
    }
    if (other.isNotEmpty) {
      out.add(TopicAlbumWorkGroup(id: 'tag:__other_tags__', works: other));
    }
    return out;
  }
  String bucketOf(TopicWorkItem w) => switch (groupBy) {
    TopicAlbumGroupBy.none => 'all',
    TopicAlbumGroupBy.tag => 'tag:__other_tags__',
    TopicAlbumGroupBy.addedTime => () {
      final ms = w.addedAtMs;
      if (ms == null || ms <= 0) return 'added:unknown';
      final age = nowMs - ms;
      const day = 86400000;
      return switch (age) {
        <= 7 * day => 'added:7d',
        <= 30 * day => 'added:30d',
        <= 90 * day => 'added:90d',
        <= 365 * day => 'added:year',
        _ => 'added:earlier',
      };
    }(),
    TopicAlbumGroupBy.progress => switch (w.readProgress) {
      TopicReadProgress.reading => 'progress:reading',
      TopicReadProgress.unread =>
        (w.hasProgress || w.totalReadSeconds > 0 || w.inHistory)
            ? 'progress:reading'
            : 'progress:unread',
      TopicReadProgress.finished => 'progress:finished',
    },
    TopicAlbumGroupBy.readDuration => switch (w.totalReadSeconds) {
      >= 18000 => 'dur:5h+',
      >= 7200 => 'dur:2h-5h',
      >= 3600 => 'dur:1h-2h',
      >= 1800 => 'dur:30m-1h',
      >= 600 => 'dur:10m-30m',
      > 0 => 'dur:<10m',
      _ => 'dur:none',
    },
    TopicAlbumGroupBy.recency => () {
      final ms = w.lastReadAtMs;
      if (ms == null || ms <= 0) return 'recency:none';
      final now = DateTime.fromMillisecondsSinceEpoch(nowMs);
      final then = DateTime.fromMillisecondsSinceEpoch(ms);
      final diff = DateTime.utc(
        now.year,
        now.month,
        now.day,
      ).difference(DateTime.utc(then.year, then.month, then.day)).inDays;
      return switch (diff) {
        <= 0 => 'recency:today',
        1 => 'recency:yesterday',
        >= 2 && <= 6 => 'recency:2-6d',
        >= 7 && <= 29 => 'recency:7-29d',
        >= 30 && <= 89 => 'recency:30-89d',
        _ => 'recency:older',
      };
    }(),
    TopicAlbumGroupBy.source => () {
      final keys = w.memberKeys.isEmpty ? [w.workKey] : w.memberKeys;
      final sources = <String>{};
      for (final key in keys) {
        final sep = key.indexOf('@');
        if (sep > 0) sources.add(key.substring(0, sep));
      }
      if (sources.isEmpty) return 'source:__unknown__';
      if (sources.length >= 2) return 'source:__multi__';
      return 'source:${sources.single}';
    }(),
    TopicAlbumGroupBy.favorite => w.inFavorite ? 'fav:yes' : 'fav:no',
    TopicAlbumGroupBy.followStatus => switch (followStatus.followLayer(w)) {
      0 => 'follow:updated',
      1 => 'follow:catch_up',
      2 => 'follow:followed',
      _ => 'follow:unfollowed',
    },
    TopicAlbumGroupBy.readingDepth => switch (topicWorkDepth(w, nowMs)) {
      TopicWorkDepth.reading => 'depth:reading',
      TopicWorkDepth.dormant => 'depth:dormant',
      TopicWorkDepth.skimmed => 'depth:skimmed',
      TopicWorkDepth.finished => 'depth:finished',
      TopicWorkDepth.unread => 'depth:unread',
    },
    TopicAlbumGroupBy.nameAz => resolveTopicWorkAzBucketId(w),
    TopicAlbumGroupBy.observedUpdates => () {
      final d = observedUpdates.lookupWork(w);
      final hasDiff = d?.hasObservedDiff ?? false;
      return _observedUpdateBucketId(
        nowMs: nowMs,
        latestEventAtMs: d?.latestEventAtMs ?? 0,
        hasDiff: hasDiff,
        hasUnseen: hasDiff && (d?.unseen ?? false),
      );
    }(),
  };

  final buckets = <String, List<TopicWorkItem>>{};
  for (final w in works) {
    buckets.putIfAbsent(bucketOf(w), () => []).add(w);
  }
  const fixedOrder = <TopicAlbumGroupBy, List<String>>{
    TopicAlbumGroupBy.progress: [
      'progress:reading',
      'progress:unread',
      'progress:finished',
    ],
    TopicAlbumGroupBy.readDuration: [
      'dur:5h+',
      'dur:2h-5h',
      'dur:1h-2h',
      'dur:30m-1h',
      'dur:10m-30m',
      'dur:<10m',
      'dur:none',
    ],
    TopicAlbumGroupBy.recency: [
      'recency:today',
      'recency:yesterday',
      'recency:2-6d',
      'recency:7-29d',
      'recency:30-89d',
      'recency:older',
      'recency:none',
    ],
    TopicAlbumGroupBy.favorite: ['fav:yes', 'fav:no'],
    TopicAlbumGroupBy.followStatus: [
      'follow:updated',
      'follow:catch_up',
      'follow:followed',
      'follow:unfollowed',
    ],
    TopicAlbumGroupBy.addedTime: [
      'added:7d',
      'added:30d',
      'added:90d',
      'added:year',
      'added:earlier',
      'added:unknown',
    ],
    TopicAlbumGroupBy.readingDepth: [
      'depth:reading',
      'depth:dormant',
      'depth:skimmed',
      'depth:finished',
      'depth:unread',
    ],
    TopicAlbumGroupBy.nameAz: _kAzBucketOrder,
    TopicAlbumGroupBy.observedUpdates: _kObservedUpdateBucketOrder,
  };
  final List<String> order;
  if (groupBy == TopicAlbumGroupBy.source) {
    final singles =
        [
          for (final id in buckets.keys)
            if (id != 'source:__multi__' && id != 'source:__unknown__') id,
        ]..sort((a, b) {
          final byCount = buckets[b]!.length.compareTo(buckets[a]!.length);
          return byCount != 0 ? byCount : a.compareTo(b);
        });
    order = [
      ...singles,
      if (buckets.containsKey('source:__multi__')) 'source:__multi__',
      if (buckets.containsKey('source:__unknown__')) 'source:__unknown__',
    ];
  } else {
    order = [
      for (final id in fixedOrder[groupBy] ?? const <String>[])
        if (buckets.containsKey(id)) id,
    ];
  }
  return [
    for (final id in order) TopicAlbumWorkGroup(id: id, works: buckets[id]!),
  ];
}

/// Default collapsed group IDs when grouping by [TopicAlbumGroupBy.readingDepth]
/// on large albums (`>= 60` works) (Phase 14-2a).
Set<String> defaultCollapsedReadingDepthGroupIds(int totalWorks) =>
    totalWorks >= 60
    ? const {
        'depth:skimmed',
        'depth:dormant',
        'depth:finished',
        'depth:unread',
      }
    : const {};

/// Applies one of the 5 detail-page perspectives (filter + default ordering,
/// or [sortOverride] via [sortTopicAlbumWorks]) without mutating [works].
List<TopicWorkItem> applyTopicAlbumPerspective(
  List<TopicWorkItem> works, {
  required TopicAlbumPerspective perspective,
  required int nowMs,
  TopicAlbumSort? sortOverride,
}) {
  final filtered = <TopicWorkItem>[];
  for (final w in works) {
    final depth = topicWorkDepth(w, nowMs);
    final keep = switch (perspective) {
      TopicAlbumPerspective.continueReading => depth == TopicWorkDepth.reading,
      TopicAlbumPerspective.highlights =>
        depth != TopicWorkDepth.unread && depth != TopicWorkDepth.skimmed,
      TopicAlbumPerspective.backlog =>
        depth == TopicWorkDepth.unread || depth == TopicWorkDepth.skimmed,
      TopicAlbumPerspective.recall => depth == TopicWorkDepth.dormant,
      TopicAlbumPerspective.all => true,
    };
    if (keep) filtered.add(w);
  }
  if (sortOverride != null) {
    return sortTopicAlbumWorks(filtered, sortOverride, nowMs: nowMs);
  }
  int descNullableInt(int? a, int? b) {
    final av = (a != null && a > 0) ? a : null;
    final bv = (b != null && b > 0) ? b : null;
    if (av == null && bv == null) return 0;
    if (av == null) return 1;
    if (bv == null) return -1;
    return bv.compareTo(av);
  }

  int descNullableDouble(double? a, double? b) {
    final av = (a != null && a.isFinite) ? a : null;
    final bv = (b != null && b.isFinite) ? b : null;
    if (av == null && bv == null) return 0;
    if (av == null) return 1;
    if (bv == null) return -1;
    return bv.compareTo(av);
  }

  filtered.sort((a, b) => switch (perspective) {
    TopicAlbumPerspective.continueReading ||
    TopicAlbumPerspective.all => _chainCmp([
      descNullableInt(a.lastReadAtMs, b.lastReadAtMs),
      b.totalReadSeconds.compareTo(a.totalReadSeconds),
      a.workKey.compareTo(b.workKey),
    ]),
    TopicAlbumPerspective.highlights => _chainCmp([
      b.totalReadSeconds.compareTo(a.totalReadSeconds),
      descNullableInt(a.lastReadAtMs, b.lastReadAtMs),
      a.workKey.compareTo(b.workKey),
    ]),
    TopicAlbumPerspective.backlog => _chainCmp([
      descNullableInt(a.addedAtMs, b.addedAtMs),
      a.workKey.compareTo(b.workKey),
    ]),
    TopicAlbumPerspective.recall => _chainCmp([
      descNullableDouble(a.userRating, b.userRating),
      b.totalReadSeconds.compareTo(a.totalReadSeconds),
      descNullableInt(a.lastReadAtMs, b.lastReadAtMs),
      a.workKey.compareTo(b.workKey),
    ]),
  });
  return filtered;
}

/// Detail-page compact summary category (Phase 14-2a).
enum TopicAlbumSummaryCategory { readingSmart, author, tag, custom }

class TopicAlbumSummaryMetric {
  final String id;
  final String labelKey;
  final int? count;
  final double? doubleValue;
  final String? textValue;
  final int? durationSeconds;
  final int? timestampMs;
  final TopicAlbumPerspective? targetPerspective;

  const TopicAlbumSummaryMetric({
    required this.id,
    required this.labelKey,
    this.count,
    this.doubleValue,
    this.textValue,
    this.durationSeconds,
    this.timestampMs,
    this.targetPerspective,
  });
}

class TopicAlbumCompactSummary {
  final TopicAlbumSummaryCategory category;
  final int totalWorks;
  final TopicWorkDepthCounts depthCounts;
  final List<TopicAlbumSummaryMetric> collapsedMetrics;
  final List<TopicAlbumSummaryMetric> expandedMetrics;
  final int totalCommentCount;

  const TopicAlbumCompactSummary({
    required this.category,
    required this.totalWorks,
    required this.depthCounts,
    required this.collapsedMetrics,
    required this.expandedMetrics,
    required this.totalCommentCount,
  });
}

/// Builds a category-specific compact summary strip directly from [album.works]
/// and [topicWorkDepth] so header/bar counts never drift (Phase 14-2a).
TopicAlbumCompactSummary buildTopicAlbumCompactSummary(
  TopicAlbum album, {
  required int nowMs,
}) {
  const day = 86400000;
  final works = album.works;
  final total = works.length;
  final depthCounts = countTopicWorkDepths(works, nowMs);
  var totalReadSeconds = 0;
  var favoriteCount = 0;
  var totalComments = 0;
  var recent7d = 0;
  var recent30d = 0;
  var ratedWorks = 0;
  var ratingSum = 0.0;
  int? maxLastReadAtMs;
  TopicWorkItem? longestWork;
  final authorCounts = <String, int>{};

  for (final w in works) {
    totalReadSeconds += w.totalReadSeconds;
    if (w.inFavorite) favoriteCount++;
    totalComments += w.commentCount;
    final last = w.lastReadAtMs;
    if (last != null && last > 0) {
      if (maxLastReadAtMs == null || last > maxLastReadAtMs) {
        maxLastReadAtMs = last;
      }
      final age = nowMs - last;
      if (age <= 7 * day) recent7d++;
      if (age <= 30 * day) recent30d++;
    }
    if (w.userRating != null && w.userRating!.isFinite) {
      ratedWorks++;
      ratingSum += w.userRating!;
    }
    if (w.totalReadSeconds > 0 &&
        (longestWork == null ||
            w.totalReadSeconds > longestWork.totalReadSeconds ||
            (w.totalReadSeconds == longestWork.totalReadSeconds &&
                w.workKey.compareTo(longestWork.workKey) < 0))) {
      longestWork = w;
    }
    final author = w.author?.trim() ?? '';
    if (author.isNotEmpty) {
      authorCounts[author] = (authorCounts[author] ?? 0) + 1;
    }
  }

  final category = album.id == 'auto:smart:progress-reading'
      ? TopicAlbumSummaryCategory.readingSmart
      : album.kind == TopicKind.author
      ? TopicAlbumSummaryCategory.author
      : album.kind == TopicKind.tag
      ? TopicAlbumSummaryCategory.tag
      : TopicAlbumSummaryCategory.custom;

  final List<TopicAlbumSummaryMetric> collapsed;
  final List<TopicAlbumSummaryMetric> expanded;
  switch (category) {
    case TopicAlbumSummaryCategory.readingSmart:
      collapsed = [
        TopicAlbumSummaryMetric(
          id: 'active_reading',
          labelKey: 'Active reading',
          count: depthCounts.reading,
          targetPerspective: TopicAlbumPerspective.continueReading,
        ),
        TopicAlbumSummaryMetric(
          id: 'recent_7d',
          labelKey: 'Last 7 days',
          count: recent7d,
        ),
        TopicAlbumSummaryMetric(
          id: 'dormant',
          labelKey: 'Dormant',
          count: depthCounts.dormant,
          targetPerspective: TopicAlbumPerspective.recall,
        ),
      ];
      expanded = [
        TopicAlbumSummaryMetric(
          id: 'skimmed',
          labelKey: 'Skimmed',
          count: depthCounts.skimmed,
          targetPerspective: TopicAlbumPerspective.backlog,
        ),
        if (depthCounts.finished > 0)
          TopicAlbumSummaryMetric(
            id: 'finished',
            labelKey: 'Finished',
            count: depthCounts.finished,
          ),
        TopicAlbumSummaryMetric(
          id: 'comments',
          labelKey: 'comments',
          count: totalComments,
        ),
      ];
    case TopicAlbumSummaryCategory.author:
      collapsed = [
        TopicAlbumSummaryMetric(
          id: 'works',
          labelKey: 'works',
          count: total,
        ),
        TopicAlbumSummaryMetric(
          id: 'started',
          labelKey: 'Started',
          count: total - depthCounts.unread,
        ),
        TopicAlbumSummaryMetric(
          id: 'read_time',
          labelKey: 'Reading time',
          durationSeconds: totalReadSeconds,
        ),
      ];
      final longestTitle = longestWork?.title?.trim();
      expanded = [
        if (ratedWorks > 0)
          TopicAlbumSummaryMetric(
            id: 'avg_rating',
            labelKey: 'Rating',
            doubleValue: ratingSum / ratedWorks,
          ),
        TopicAlbumSummaryMetric(
          id: 'favorites',
          labelKey: 'Favorites',
          count: favoriteCount,
        ),
        if (longestWork != null)
          TopicAlbumSummaryMetric(
            id: 'longest_work',
            labelKey: 'Most read',
            textValue: (longestTitle != null && longestTitle.isNotEmpty)
                ? longestTitle
                : longestWork.workKey,
          ),
      ];
    case TopicAlbumSummaryCategory.tag:
      collapsed = [
        TopicAlbumSummaryMetric(
          id: 'works',
          labelKey: 'works',
          count: total,
        ),
        TopicAlbumSummaryMetric(
          id: 'to_read',
          labelKey: 'To read',
          count: depthCounts.unread + depthCounts.skimmed,
          targetPerspective: TopicAlbumPerspective.backlog,
        ),
        TopicAlbumSummaryMetric(
          id: 'favorites',
          labelKey: 'Favorites',
          count: favoriteCount,
        ),
      ];
      final topAuthors = authorCounts.entries.toList()
        ..sort((a, b) {
          final byCount = b.value.compareTo(a.value);
          return byCount != 0 ? byCount : a.key.compareTo(b.key);
        });
      expanded = [
        TopicAlbumSummaryMetric(
          id: 'recent_30d',
          labelKey: 'Last 30 days',
          count: recent30d,
        ),
        if (topAuthors.isNotEmpty)
          TopicAlbumSummaryMetric(
            id: 'top_authors',
            labelKey: 'Authors',
            textValue: topAuthors.take(2).map((e) => e.key).join(' / '),
          ),
      ];
    case TopicAlbumSummaryCategory.custom:
      collapsed = [
        TopicAlbumSummaryMetric(
          id: 'works',
          labelKey: 'works',
          count: total,
        ),
        if (depthCounts.finished > 0 && total > 0)
          TopicAlbumSummaryMetric(
            id: 'finished_ratio',
            labelKey: 'Finished',
            count: depthCounts.finished,
            doubleValue: depthCounts.finished / total,
          )
        else
          TopicAlbumSummaryMetric(
            id: 'active_reading',
            labelKey: 'Active reading',
            count: depthCounts.reading,
            targetPerspective: TopicAlbumPerspective.continueReading,
          ),
        if (maxLastReadAtMs != null)
          TopicAlbumSummaryMetric(
            id: 'last_activity',
            labelKey: 'Recent activity',
            timestampMs: maxLastReadAtMs,
          ),
      ];
      expanded = [
        TopicAlbumSummaryMetric(
          id: 'unread',
          labelKey: 'Unread',
          count: depthCounts.unread,
          targetPerspective: TopicAlbumPerspective.backlog,
        ),
        TopicAlbumSummaryMetric(
          id: 'skimmed',
          labelKey: 'Skimmed',
          count: depthCounts.skimmed,
          targetPerspective: TopicAlbumPerspective.backlog,
        ),
        TopicAlbumSummaryMetric(
          id: 'comments',
          labelKey: 'comments',
          count: totalComments,
        ),
      ];
  }
  return TopicAlbumCompactSummary(
    category: category,
    totalWorks: total,
    depthCounts: depthCounts,
    collapsedMetrics: List.unmodifiable(collapsed),
    expandedMetrics: List.unmodifiable(expanded),
    totalCommentCount: totalComments,
  );
}

/// Converts an album-page subgroup into a standard topic album
/// unit for subgroup cards / subpages (TopicDetailUpgrade-1).
TopicAlbum buildSubgroupTopicAlbum({
  required TopicAlbum parent,
  required TopicAlbumWorkGroup group,
  required TopicAlbumGroupBy groupBy,
  String? title,
}) {
  int? lastActivity;
  for (final w in group.works) {
    final ms = w.lastReadAtMs;
    if (ms != null && ms > 0 && (lastActivity == null || ms > lastActivity)) {
      lastActivity = ms;
    }
  }
  final fallbackTitle = group.id.startsWith('tag:')
      ? group.id.substring('tag:'.length)
      : group.id;
  return TopicAlbum(
    id: 'subgroup:${parent.id}:${groupBy.name}:${group.id}',
    title: (title == null || title.trim().isEmpty) ? fallbackTitle : title,
    kind: groupBy == TopicAlbumGroupBy.tag ? TopicKind.tag : TopicKind.custom,
    works: group.works,
    favoriteCount: group.works.where((w) => w.inFavorite).length,
    inProgressCount: group.works
        .where(
          (w) =>
              w.readProgress == TopicReadProgress.reading ||
              w.hasProgress ||
              w.totalReadSeconds > 0,
        )
        .length,
    totalReadSeconds: group.works.fold(0, (sum, w) => sum + w.totalReadSeconds),
    lastActivityMs: lastActivity,
  );
}

/// Effective album-page view (Stage 8-TopicDetail-1): per-field
/// three-layer resolution override > auto-adapt > global.
({
  TopicHubCardStyle style,
  TopicHubCardSize size,
  TopicWorkMetaMode metaMode,
  TopicAlbumGroupBy groupBy,
  TopicAlbumSort sort,
  bool showCoverBadges,
  bool showHeaderBanner,
  bool showStatsPanel,

  /// Effective placement: never [TopicStatsPanelPlacement.auto]
  /// (auto is resolved against the album), so hosts can switch
  /// on top/bottom directly.
  TopicStatsPanelPlacement statsPanelPlacement,

  /// Effective header/stats styles: never auto.
  TopicAlbumHeaderStyle headerStyle,
  TopicAlbumStatsStyle statsStyle,
  TopicAlbumStatsPerspective statsPerspective,
  bool denoiseShallowProgress,
  double? workCardTargetWidth,
  TopicHubCardSize? headerBannerSize,
  bool tagGroupMultiAssign,
  bool groupAsSubtopics,
  TopicHubCardStyle subgroupCardStyle,
  int directoryColumns,
  bool directoryShowCovers,
  bool? showGroupIndexBar,
  bool isOverridden,
  bool isAuto,
})
resolveAlbumWorkViewDefaults(TopicScopeConfig scope, TopicAlbum album) {
  final override = scope.albumViewById[album.id];
  TopicHubCardStyle? autoStyle;
  TopicAlbumSort? autoSort;
  TopicAlbumGroupBy? autoGroup;
  if (scope.albumAutoAdaptByTopic) {
    final id = album.id;
    void setAuto(
      TopicHubCardStyle style,
      TopicAlbumSort sort,
      TopicAlbumGroupBy group,
    ) {
      autoStyle = style;
      autoSort = sort;
      autoGroup = group;
    }

    if (id == 'auto:smart:recent-7d' ||
        id == 'auto:smart:last-week' ||
        id.startsWith('auto:smart:month-')) {
      setAuto(
        TopicHubCardStyle.timeline,
        TopicAlbumSort.recentRead,
        TopicAlbumGroupBy.none,
      );
    } else if (id == 'auto:smart:high-rated') {
      setAuto(
        TopicHubCardStyle.grid,
        TopicAlbumSort.rating,
        TopicAlbumGroupBy.none,
      );
    } else if (id == 'auto:smart:recent-commented') {
      setAuto(
        TopicHubCardStyle.timeline,
        TopicAlbumSort.recentCommented,
        TopicAlbumGroupBy.none,
      );
    } else if (id == 'auto:smart:most-commented') {
      setAuto(
        TopicHubCardStyle.detailedList,
        TopicAlbumSort.commentCount,
        TopicAlbumGroupBy.none,
      );
    } else if (id == 'auto:smart:frequent') {
      setAuto(
        TopicHubCardStyle.detailedList,
        TopicAlbumSort.revisit,
        TopicAlbumGroupBy.none,
      );
    } else if (id == 'auto:smart:progress-reading') {
      setAuto(
        TopicHubCardStyle.detailedList,
        TopicAlbumSort.progress,
        TopicAlbumGroupBy.none,
      );
    } else if (id == 'auto:smart:progress-finished') {
      setAuto(
        TopicHubCardStyle.grid,
        TopicAlbumSort.recentRead,
        TopicAlbumGroupBy.readDuration,
      );
    } else if (id == 'auto:smart:progress-unread') {
      setAuto(
        TopicHubCardStyle.detailedList,
        TopicAlbumSort.neverRead,
        TopicAlbumGroupBy.source,
      );
    } else if ((album.kind == TopicKind.tag ||
            album.kind == TopicKind.custom) &&
        album.works.length >= 20) {
      setAuto(
        TopicHubCardStyle.detailedList,
        TopicAlbumSort.smart,
        TopicAlbumGroupBy.progress,
      );
    } else if (album.kind == TopicKind.author) {
      setAuto(
        TopicHubCardStyle.grid,
        TopicAlbumSort.smart,
        TopicAlbumGroupBy.none,
      );
    }
    // Phase 14-2b: do not auto-enable large header banner or expanded stats
    // panel; compact summary bar leads by default and users/global settings
    // can still opt in explicitly.
  }
  // Header/stats style auto mapping (Detail-3). An explicit
  // per-album auto override opts into mapping even when global
  // auto-adapt is off; a global auto with adapt off falls back
  // to the historic slanted / compactBar presentation.
  final rawHeader = override?.headerStyle ?? scope.albumHeaderStyle;
  final rawStats = override?.statsStyle ?? scope.albumStatsStyle;
  final headerAutoOptIn =
      scope.albumAutoAdaptByTopic ||
      override?.headerStyle == TopicAlbumHeaderStyle.auto;
  final statsAutoOptIn =
      scope.albumAutoAdaptByTopic ||
      override?.statsStyle == TopicAlbumStatsStyle.auto;
  final id = album.id;
  final isTimeSmart =
      id == 'auto:smart:recent-7d' ||
      id == 'auto:smart:last-week' ||
      id.startsWith('auto:smart:month-') ||
      id == 'auto:smart:frequent';
  final isProgressSmart = id.startsWith('auto:smart:progress-');
  final isRatingSmart =
      id == 'auto:smart:high-rated' ||
      id == 'auto:smart:recent-commented' ||
      id == 'auto:smart:most-commented';
  final autoHeaderStyle = isTimeSmart || isRatingSmart
      ? TopicAlbumHeaderStyle.wideHero
      : isProgressSmart
      ? TopicAlbumHeaderStyle.slanted
      : album.kind == TopicKind.author
      ? TopicAlbumHeaderStyle.splitFullCover
      : album.kind == TopicKind.custom && album.works.length >= 20
      ? TopicAlbumHeaderStyle.coverTrack
      : TopicAlbumHeaderStyle.slanted;
  final autoStatsStyle = isTimeSmart
      ? TopicAlbumStatsStyle.timelineChart
      : isProgressSmart
      ? TopicAlbumStatsStyle.progressCards
      : isRatingSmart || album.kind == TopicKind.author
      ? TopicAlbumStatsStyle.kpiGrid
      : album.kind == TopicKind.custom && album.works.length >= 20
      ? TopicAlbumStatsStyle.progressCards
      : TopicAlbumStatsStyle.textSummary;
  final effectiveHeaderStyle = rawHeader != TopicAlbumHeaderStyle.auto
      ? rawHeader
      : headerAutoOptIn
      ? autoHeaderStyle
      : TopicAlbumHeaderStyle.slanted;
  final effectiveStatsStyle = rawStats != TopicAlbumStatsStyle.auto
      ? rawStats
      : statsAutoOptIn
      ? autoStatsStyle
      : TopicAlbumStatsStyle.textSummary;
  // isAuto only when a non-fallback auto rule actually hit, so
  // a small custom album stays on global defaults (isAuto false).
  final headerAutoHit =
      rawHeader == TopicAlbumHeaderStyle.auto &&
      headerAutoOptIn &&
      autoHeaderStyle != TopicAlbumHeaderStyle.slanted;
  final statsAutoHit =
      rawStats == TopicAlbumStatsStyle.auto &&
      statsAutoOptIn &&
      autoStatsStyle != TopicAlbumStatsStyle.textSummary;
  final isAuto = autoStyle != null || headerAutoHit || statsAutoHit;
  final effectiveSort =
      override?.sort ?? autoSort ?? scope.albumWorkDefaultSort;
  final effectiveGroup =
      override?.groupBy ?? autoGroup ?? scope.albumWorkGroupBy;
  final effectiveBanner =
      override?.showHeaderBanner ?? scope.albumShowHeaderBanner;
  final placementSetting =
      override?.statsPanelPlacement ?? scope.albumStatsPanelPlacement;
  // Auto placement (TopicDetail-2): smart and time-driven
  // albums (recent / reading-time / commented sorts, duration
  // or recency grouping), banner albums and large albums lead
  // with stats; small plain albums trail them at the bottom.
  final autoTop =
      album.kind == TopicKind.smart ||
      effectiveBanner ||
      album.works.length >= 20 ||
      effectiveSort == TopicAlbumSort.recentRead ||
      effectiveSort == TopicAlbumSort.readingTime ||
      effectiveSort == TopicAlbumSort.recentCommented ||
      effectiveGroup == TopicAlbumGroupBy.readDuration ||
      effectiveGroup == TopicAlbumGroupBy.recency;
  final effectivePlacement = switch (placementSetting) {
    TopicStatsPanelPlacement.top => TopicStatsPanelPlacement.top,
    TopicStatsPanelPlacement.bottom => TopicStatsPanelPlacement.bottom,
    TopicStatsPanelPlacement.auto =>
      autoTop ? TopicStatsPanelPlacement.top : TopicStatsPanelPlacement.bottom,
  };
  return (
    style: sanitizeAlbumWorkCardStyle(
      override?.style ??
          autoStyle ??
          sanitizeAlbumWorkCardStyle(scope.albumWorkCardStyle),
    ),
    size: override?.size ?? scope.albumWorkCardSize,
    metaMode: override?.metaMode ?? scope.albumWorkMetaMode,
    groupBy: effectiveGroup,
    sort: effectiveSort,
    showCoverBadges: override?.showCoverBadges ?? scope.albumShowCoverBadges,
    showHeaderBanner: effectiveBanner,
    showStatsPanel: override?.showStatsPanel ?? scope.albumShowStatsPanel,
    statsPanelPlacement: effectivePlacement,
    headerStyle: effectiveHeaderStyle,
    statsStyle: effectiveStatsStyle,
    statsPerspective: override?.statsPerspective ?? scope.albumStatsPerspective,
    denoiseShallowProgress:
        override?.denoiseShallowProgress ?? scope.albumDenoiseShallowProgress,
    workCardTargetWidth: override?.workCardTargetWidth != null
        ? (override!.workCardTargetWidth! <= 0
              ? null
              : clampAlbumWorkCardTargetWidth(override.workCardTargetWidth))
        : clampAlbumWorkCardTargetWidth(scope.albumWorkCardTargetWidth),
    headerBannerSize: override?.headerBannerSizeAuto == true
        ? null
        : override?.headerBannerSize ?? scope.albumHeaderBannerSize,
    tagGroupMultiAssign:
        override?.tagGroupMultiAssign ?? scope.albumTagGroupMultiAssign,
    groupAsSubtopics: override?.groupAsSubtopics ?? scope.albumGroupAsSubtopics,
    subgroupCardStyle: sanitizeSubgroupCardStyle(
      override?.subgroupCardStyle ?? scope.albumSubgroupCardStyle,
    ),
    directoryColumns: override?.directoryColumns != null
        ? sanitizeTopicDirectoryColumns(override!.directoryColumns)
        : sanitizeTopicDirectoryColumns(scope.albumDirectoryColumns),
    directoryShowCovers:
        override?.directoryShowCovers ?? scope.albumDirectoryShowCovers,
    showGroupIndexBar:
        override?.showGroupIndexBar ?? scope.albumShowGroupIndexBar,
    isOverridden: override != null && !override.isEmpty,
    isAuto: isAuto,
  );
}

/// Pure album stats aggregation (Stage 8-TopicDetail-2) over
/// the unfiltered work set. [topRead] is the chart input: up to
/// four works with real reading time, longest first, ties by
/// title then workKey. Zero signals stay zero (hosts hide them).
({
  int total,
  int reading,
  int finished,
  int unread,
  int totalReadSeconds,
  int favorites,
  int comments,
  int ratedCount,
  double? averageRating,
  int revisits,
  int sourceCount,
  List<String> topTags,
  List<TopicWorkItem> topRead,
})
buildTopicAlbumStats(List<TopicWorkItem> works) {
  var reading = 0, finished = 0, unread = 0, seconds = 0;
  var favorites = 0, comments = 0, rated = 0, revisits = 0;
  var ratingWeighted = 0.0;
  final sources = <String>{};
  final tagCounts = <String, int>{};
  for (final w in works) {
    if (isTopicWorkInProgress(w)) {
      reading++;
    } else if (w.readProgress == TopicReadProgress.finished) {
      finished++;
    } else {
      unread++;
    }
    seconds += w.totalReadSeconds;
    if (w.inFavorite) favorites++;
    comments += w.commentCount;
    if (w.userRating != null && w.ratedCount > 0) {
      rated += w.ratedCount;
      ratingWeighted += w.userRating! * w.ratedCount;
    }
    revisits += topicWorkRevisitSignal(w);
    for (final k in w.memberKeys.isEmpty ? [w.workKey] : w.memberKeys) {
      final sep = k.indexOf('@');
      if (sep > 0) sources.add(k.substring(0, sep));
    }
    for (final t in w.canonicalTags) {
      tagCounts[t] = (tagCounts[t] ?? 0) + 1;
    }
  }
  final topTags = tagCounts.entries.toList()
    ..sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      return byCount != 0 ? byCount : a.key.compareTo(b.key);
    });
  final read =
      [
        for (final w in works)
          if (w.totalReadSeconds > 0) w,
      ]..sort((a, b) {
        final byTime = b.totalReadSeconds.compareTo(a.totalReadSeconds);
        if (byTime != 0) return byTime;
        final byTitle = (a.title ?? '').compareTo(b.title ?? '');
        return byTitle != 0 ? byTitle : a.workKey.compareTo(b.workKey);
      });
  return (
    total: works.length,
    reading: reading,
    finished: finished,
    unread: unread,
    totalReadSeconds: seconds,
    favorites: favorites,
    comments: comments,
    ratedCount: rated,
    averageRating: rated > 0 ? ratingWeighted / rated : null,
    revisits: revisits,
    sourceCount: sources.length,
    topTags: [for (final e in topTags.take(3)) e.key],
    topRead: read.take(4).toList(),
  );
}

/// Adaptive album stats (Stage 9-TopicDetailStats-1). Pure
/// aggregation; tag counts may overlap across tags by design.
class TopicAlbumAdaptiveStats {
  final bool hasReadingSignals;
  final List<
    ({
      String tag,
      String groupId,
      int count,
      double ratio,
      int readSeconds,
      TopicWorkItem? sampleWork,
    })
  >
  tagDistribution;
  final int onlySelfTagCount;
  final List<({String sourceKey, int count, double ratio})> sourceDistribution;
  final List<({String bucketId, int count, double ratio})>
  addedTimeDistribution;
  final double addedTimeCoverage;
  final List<({String bucketId, int count, double ratio})> recencyDistribution;
  const TopicAlbumAdaptiveStats({
    required this.hasReadingSignals,
    required this.tagDistribution,
    required this.onlySelfTagCount,
    required this.sourceDistribution,
    required this.addedTimeDistribution,
    required this.addedTimeCoverage,
    required this.recencyDistribution,
  });
  TopicAlbumStatsPerspective resolveEffectivePerspective(
    TopicAlbumStatsPerspective configured,
  ) => switch (configured) {
    TopicAlbumStatsPerspective.works => TopicAlbumStatsPerspective.works,
    TopicAlbumStatsPerspective.tags => TopicAlbumStatsPerspective.tags,
    TopicAlbumStatsPerspective.auto =>
      hasReadingSignals
          ? TopicAlbumStatsPerspective.works
          : TopicAlbumStatsPerspective.tags,
  };
}

TopicAlbumAdaptiveStats buildTopicAlbumAdaptiveStats(
  TopicAlbum album, {
  required int nowMs,
  Map<String, String>? tagDictionary,
  bool translateTags = true,
  int maxTags = 6,
}) {
  final base = buildTopicAlbumStats(album.works);
  final total = album.works.length;
  double ratio(int n) => total > 0 ? n / total : 0;
  String norm(String v) => v.trim().toLowerCase();
  String display(String raw) => translateTopicTagForDisplay(
    raw.trim(),
    enabled: translateTags,
    dictionary: tagDictionary,
  ).trim();
  final parentKeys = <String>{};
  if (album.kind == TopicKind.tag) {
    final rawId = album.id.startsWith('auto:tag:')
        ? album.id.substring('auto:tag:'.length)
        : album.id;
    for (final v in [rawId, album.title]) {
      if (v.trim().isEmpty) continue;
      parentKeys.add(norm(v));
      parentKeys.add(norm(display(v)));
    }
  }
  final tagAgg =
      <
        String,
        ({String tag, int count, int readSeconds, TopicWorkItem? sample})
      >{};
  var onlySelf = 0;
  for (final w in album.works) {
    final seen = <String>{};
    var kept = 0;
    for (final raw in w.canonicalTags) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      final shown = display(trimmed);
      if (parentKeys.contains(norm(trimmed)) ||
          parentKeys.contains(norm(shown))) {
        continue;
      }
      final key = norm(shown);
      if (key.isEmpty || !seen.add(key)) continue;
      kept++;
      final old = tagAgg[key];
      tagAgg[key] = (
        tag: old?.tag ?? shown,
        count: (old?.count ?? 0) + 1,
        readSeconds: (old?.readSeconds ?? 0) + w.totalReadSeconds,
        sample: old?.sample ?? w,
      );
    }
    if (kept == 0) onlySelf++;
  }
  final tags = tagAgg.values.toList()
    ..sort((a, b) {
      final byCount = b.count.compareTo(a.count);
      if (byCount != 0) return byCount;
      final byRead = b.readSeconds.compareTo(a.readSeconds);
      return byRead != 0 ? byRead : a.tag.compareTo(b.tag);
    });
  final sources = <String, int>{};
  for (final w in album.works) {
    final seen = <String>{};
    for (final k in w.memberKeys.isEmpty ? [w.workKey] : w.memberKeys) {
      final sep = k.indexOf('@');
      if (sep <= 0) continue;
      final src = k.substring(0, sep).trim();
      if (src.isNotEmpty) seen.add(src);
    }
    for (final src in seen) {
      sources[src] = (sources[src] ?? 0) + 1;
    }
  }
  final sourceDist =
      [for (final e in sources.entries) (sourceKey: e.key, count: e.value)]
        ..sort((a, b) {
          final c = b.count.compareTo(a.count);
          return c != 0 ? c : a.sourceKey.compareTo(b.sourceKey);
        });
  const day = 86400000;
  final addedCounts = <String, int>{};
  var addedValid = 0;
  for (final w in album.works) {
    final ms = w.addedAtMs;
    if (ms == null || ms <= 0) continue;
    addedValid++;
    final age = nowMs - ms;
    final id = age <= 7 * day
        ? 'added:7d'
        : age <= 30 * day
        ? 'added:30d'
        : age <= 90 * day
        ? 'added:90d'
        : age <= 365 * day
        ? 'added:year'
        : 'added:earlier';
    addedCounts[id] = (addedCounts[id] ?? 0) + 1;
  }
  final hasReading =
      base.totalReadSeconds > 0 || base.reading > 0 || base.finished > 0;
  final recencyCounts = <String, int>{};
  if (hasReading) {
    for (final w in album.works) {
      final ms = w.lastReadAtMs;
      final id = (ms == null || ms <= 0)
          ? (isTopicWorkNeverRead(w) ? 'recency:unread' : 'recency:unknown')
          : nowMs - ms <= 7 * day
          ? 'recency:7d'
          : nowMs - ms <= 30 * day
          ? 'recency:30d'
          : 'recency:earlier';
      recencyCounts[id] = (recencyCounts[id] ?? 0) + 1;
    }
  }
  List<({String bucketId, int count, double ratio})> dist(
    Map<String, int> counts,
    List<String> order,
  ) => [
    for (final id in order)
      if ((counts[id] ?? 0) > 0)
        (bucketId: id, count: counts[id]!, ratio: ratio(counts[id]!)),
  ];
  return TopicAlbumAdaptiveStats(
    hasReadingSignals: hasReading,
    tagDistribution: [
      for (final t in tags.take(maxTags < 0 ? 0 : maxTags))
        (
          tag: t.tag,
          groupId: 'tag:${t.tag}',
          count: t.count,
          ratio: ratio(t.count),
          readSeconds: t.readSeconds,
          sampleWork: t.sample,
        ),
    ],
    onlySelfTagCount: onlySelf,
    sourceDistribution: [
      for (final e in sourceDist)
        (sourceKey: e.sourceKey, count: e.count, ratio: ratio(e.count)),
    ],
    addedTimeDistribution: dist(addedCounts, const [
      'added:7d',
      'added:30d',
      'added:90d',
      'added:year',
      'added:earlier',
    ]),
    addedTimeCoverage: ratio(addedValid),
    recencyDistribution: dist(recencyCounts, const [
      'recency:7d',
      'recency:30d',
      'recency:earlier',
      'recency:unknown',
      'recency:unread',
    ]),
  );
}

/// Full in-memory album statistics (Stage 8-TopicSubpages-1).
/// Pure aggregation over the album's works; zero DB access and
/// deterministic ordering for every list/map view.
class TopicAlbumFullStats {
  final ({
    int total,
    int reading,
    int finished,
    int unread,
    int totalReadSeconds,
    int favorites,
    int comments,
    int ratedCount,
    double? averageRating,
    int revisits,
    int sourceCount,
    List<String> topTags,
    List<TopicWorkItem> topRead,
  })
  base;
  final int readingCount;
  final int finishedCount;
  final int unreadCount;
  final Map<int, int> ratingHistogram;
  final int ratedWorksCount;
  final double? avgRating;
  final List<({String sourceKey, int count})> sourceDistribution;
  final List<TopicWorkItem> topReadWorks;
  final List<({String tag, int count})> coOccurringTags;
  final List<TopicWorkItem> commentedWorks;
  const TopicAlbumFullStats({
    required this.base,
    required this.readingCount,
    required this.finishedCount,
    required this.unreadCount,
    required this.ratingHistogram,
    required this.ratedWorksCount,
    required this.avgRating,
    required this.sourceDistribution,
    required this.topReadWorks,
    required this.coOccurringTags,
    required this.commentedWorks,
  });
}

TopicAlbumFullStats buildTopicAlbumFullStats(TopicAlbum album) {
  final base = buildTopicAlbumStats(album.works);
  final histogram = <int, int>{for (var i = 1; i <= 5; i++) i: 0};
  var ratedWorks = 0;
  var ratingSum = 0.0;
  final sources = <String, int>{};
  final ownTag = album.kind == TopicKind.tag ? album.title.trim() : '';
  final tags = <String, int>{};
  for (final w in album.works) {
    final rating = w.userRating;
    if (rating != null && rating.isFinite && rating > 0) {
      ratedWorks++;
      ratingSum += rating;
      final bucket = rating.round().clamp(1, 5);
      histogram[bucket] = (histogram[bucket] ?? 0) + 1;
    }
    final seenSources = <String>{};
    for (final k in w.memberKeys.isEmpty ? [w.workKey] : w.memberKeys) {
      final sep = k.indexOf('@');
      if (sep <= 0) continue;
      final source = k.substring(0, sep).trim();
      if (source.isNotEmpty) seenSources.add(source);
    }
    for (final source in seenSources) {
      sources[source] = (sources[source] ?? 0) + 1;
    }
    for (final raw in w.canonicalTags) {
      final tag = raw.trim();
      if (tag.isEmpty || tag == ownTag) continue;
      tags[tag] = (tags[tag] ?? 0) + 1;
    }
  }
  final sourceDistribution =
      [for (final e in sources.entries) (sourceKey: e.key, count: e.value)]
        ..sort((a, b) {
          final byCount = b.count.compareTo(a.count);
          return byCount != 0 ? byCount : a.sourceKey.compareTo(b.sourceKey);
        });
  final topReadWorks =
      [
        for (final w in album.works)
          if (w.totalReadSeconds > 0) w,
      ]..sort((a, b) {
        final byTime = b.totalReadSeconds.compareTo(a.totalReadSeconds);
        if (byTime != 0) return byTime;
        final byTitle = (a.title ?? '').compareTo(b.title ?? '');
        return byTitle != 0 ? byTitle : a.workKey.compareTo(b.workKey);
      });
  final coOccurringTags =
      [for (final e in tags.entries) (tag: e.key, count: e.value)]
        ..sort((a, b) {
          final byCount = b.count.compareTo(a.count);
          return byCount != 0 ? byCount : a.tag.compareTo(b.tag);
        });
  final commentedWorks =
      [
        for (final w in album.works)
          if (w.commentCount > 0 ||
              (w.lastCommentExcerpt?.trim().isNotEmpty ?? false))
            w,
      ]..sort((a, b) {
        final byRecent = (b.lastCommentedAtMs ?? 0).compareTo(
          a.lastCommentedAtMs ?? 0,
        );
        if (byRecent != 0) return byRecent;
        final byCount = b.commentCount.compareTo(a.commentCount);
        return byCount != 0 ? byCount : a.workKey.compareTo(b.workKey);
      });
  return TopicAlbumFullStats(
    base: base,
    readingCount: base.reading,
    finishedCount: base.finished,
    unreadCount: base.unread,
    ratingHistogram: Map.unmodifiable(histogram),
    ratedWorksCount: ratedWorks,
    avgRating: ratedWorks == 0 ? null : ratingSum / ratedWorks,
    sourceDistribution: List.unmodifiable(sourceDistribution),
    topReadWorks: List.unmodifiable(topReadWorks.take(10)),
    coOccurringTags: List.unmodifiable(coOccurringTags.take(12)),
    commentedWorks: List.unmodifiable(commentedWorks),
  );
}

/// Last-read-day histogram (Stage 8-TopicDetail-3): buckets the
/// works' real [TopicWorkItem.lastReadAtMs] by local calendar
/// day over the last [days] days ending today (per [nowMs]).
/// Future timestamps clamp to [nowMs]; null / non-positive are
/// excluded. Honest label: this is last-read day, not per-day
/// reading duration (that would need session data).
({
  List<({String dateLabel, int count})> buckets,
  int maxCount,
  List<TopicWorkItem> recentEvents,
})
buildTopicAlbumLastReadHistogram(
  List<TopicWorkItem> works, {
  required int nowMs,
  int days = 14,
}) {
  final n = days < 1 ? 1 : days;
  final now = DateTime.fromMillisecondsSinceEpoch(nowMs);
  final today = DateTime(now.year, now.month, now.day);
  String two(int v) => v.toString().padLeft(2, '0');
  final counts = List<int>.filled(n, 0);
  final dated = <TopicWorkItem>[];
  for (final w in works) {
    final raw = w.lastReadAtMs;
    if (raw == null || raw <= 0) continue;
    final ms = raw > nowMs ? nowMs : raw;
    dated.add(w);
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    if (diff >= 0 && diff < n) counts[n - 1 - diff]++;
  }
  dated.sort((a, b) {
    int clampMs(TopicWorkItem w) {
      final v = w.lastReadAtMs!;
      return v > nowMs ? nowMs : v;
    }

    final c = clampMs(b).compareTo(clampMs(a));
    return c != 0 ? c : a.workKey.compareTo(b.workKey);
  });
  var maxCount = 0;
  final buckets = <({String dateLabel, int count})>[];
  for (var i = 0; i < n; i++) {
    final day = today.subtract(Duration(days: n - 1 - i));
    if (counts[i] > maxCount) maxCount = counts[i];
    buckets.add((
      dateLabel: '${two(day.month)}-${two(day.day)}',
      count: counts[i],
    ));
  }
  return (
    buckets: buckets,
    maxCount: maxCount,
    recentEvents: dated.take(5).toList(),
  );
}

/// Home topics shelf selection (Stage 8-TopicArch-3): pinned topics
/// first in [TopicScopeConfig.pinnedTopicIds] order, then albums
/// flagged [TopicAlbum.isPinned] (FollowFinalPolish, so a pinned
/// album never falls into the sampled tail / unbuilt shelf area),
/// the rest by
/// deterministic exponential-race sampling. Each album's key depends
/// only on [seed] and its own id, so adding/removing other albums
/// never reshuffles the relative order of the survivors.
TopicDiscoverWeights resolveHomeShelfWeights(TopicScopeConfig scope) =>
    scope.homeShelfWeights ?? scope.discoverWeights;

List<TopicAlbum> selectHomeShelfTopics(
  List<TopicAlbum> allAlbums, {
  required TopicScopeConfig scope,
  required int seed,
  int limit = 10,
  TopicDiscoverWeights weights = const TopicDiscoverWeights(),
  int? nowMs,
}) {
  if (limit <= 0 || allAlbums.isEmpty) return const [];
  final byId = <String, TopicAlbum>{};
  for (final album in allAlbums) {
    byId.putIfAbsent(album.id, () => album);
  }
  final out = <TopicAlbum>[];
  final taken = <String>{};
  for (final id in scope.pinnedTopicIds) {
    final album = byId[id];
    if (album == null || !taken.add(id)) continue;
    out.add(album);
    if (out.length >= limit) return out;
  }
  for (final album in byId.values) {
    if (!album.isPinned || !taken.add(album.id)) continue;
    out.add(album);
    if (out.length >= limit) return out;
  }
  final pinnedSources = scope.pinnedSourceKeys.toSet();
  bool hasPinnedSource(TopicAlbum album) {
    if (pinnedSources.isEmpty) return false;
    for (final work in album.works) {
      for (final key in [work.workKey, ...work.memberKeys]) {
        final sep = key.indexOf('@');
        if (sep > 0 && pinnedSources.contains(key.substring(0, sep))) {
          return true;
        }
      }
    }
    return false;
  }

  final scored = <({double key, TopicAlbum album})>[];
  for (final album in byId.values) {
    if (taken.contains(album.id)) continue;
    double weight;
    if (weights.isDefault) {
      weight =
          1.0 +
          math.log(1 + album.totalReadSeconds / 60.0) +
          math.log(1 + album.workCount) * 0.5 +
          math.log(1 + album.favoriteCount) * 0.6;
      if (hasPinnedSource(album)) weight *= 2.0;
    } else {
      final historyCount = album.works.where((w) => w.inHistory).length;
      final revisitSum = album.works.fold(
        0,
        (sum, w) => sum + (w.revisitCount > 0 ? w.revisitCount : 0),
      );
      var ratedCount = 0;
      var ratingSum = 0.0;
      var unreadWorks = 0;
      for (final w in album.works) {
        if (w.userRating != null && w.ratedCount > 0) {
          ratedCount += w.ratedCount;
          ratingSum += w.userRating! * w.ratedCount;
        }
        if (w.readProgress == TopicReadProgress.unread) unreadWorks++;
      }
      final avgRating = ratedCount > 0 ? ratingSum / ratedCount : 0.0;
      final unreadRatio = album.works.isEmpty
          ? 0.0
          : unreadWorks / album.works.length;
      var sum =
          weights.readTime * math.log(1 + album.totalReadSeconds / 60.0) +
          weights.favorite * 0.6 * math.log(1 + album.favoriteCount) +
          weights.workCount * 0.5 * math.log(1 + album.workCount) +
          weights.inProgress * 0.8 * math.log(1 + album.inProgressCount) +
          weights.history * 0.4 * math.log(1 + historyCount) +
          weights.revisit * 0.35 * math.log(1 + revisitSum) +
          weights.rating * 1.2 * math.log(1 + ratedCount) * (avgRating / 5.0) +
          weights.unreadExplore * 1.5 * unreadRatio;
      final last = album.lastActivityMs;
      if (last != null && last > 0) {
        final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
        final ageDays = math.max(0, now - last) / 86400000.0;
        sum += weights.recency * 1.5 * math.exp(-ageDays / 30.0);
      }
      weight = 1.0 + sum;
      if (!weight.isFinite || weight <= 0) weight = 1.0;
      final strength = weights.randomnessStrength;
      final ignorePinned =
          strength != null && strength.clamp(0.0, 1.0) >= 0.999;
      if (!ignorePinned && hasPinnedSource(album)) weight *= 2.0;
      if (strength != null) {
        final st = strength.clamp(0.0, 1.0);
        weight = st >= 0.999 ? 1.0 : math.pow(weight, 1.0 - st).toDouble();
        if (!weight.isFinite || weight <= 0) weight = 1.0;
      }
    }
    final u = math.Random(
      seed ^ album.id.hashCode,
    ).nextDouble().clamp(1e-9, 1.0);
    scored.add((key: -math.log(u) / weight, album: album));
  }
  scored.sort((a, b) {
    final byKey = a.key.compareTo(b.key);
    return byKey != 0 ? byKey : a.album.id.compareTo(b.album.id);
  });
  for (final entry in scored) {
    if (out.length >= limit) break;
    out.add(entry.album);
  }
  return out;
}

bool _albumHasSource(TopicAlbum album, Set<String> sources) {
  if (sources.isEmpty) return false;
  for (final work in album.works) {
    for (final key in [work.workKey, ...work.memberKeys]) {
      final sep = key.indexOf('@');
      if (sep > 0 && sources.contains(key.substring(0, sep))) return true;
    }
  }
  return false;
}

/// Repeatable Discover feed (Stage 8-TopicHubRedesign-2): every
/// pinned topic first in pinned order (never truncated), then an
/// exponential-race weighted sample. Seed is caller state only and
/// is never persisted in [TopicScopeConfig].
List<TopicAlbum> selectDiscoveryTopics(
  List<TopicAlbum> allAlbums, {
  required TopicScopeConfig scope,
  required int seed,
  int sampleLimit = 12,
  int? nowMs,
  TopicDiscoverWeights weights = const TopicDiscoverWeights(),
}) {
  final byId = <String, TopicAlbum>{};
  for (final album in allAlbums) {
    if (!scope.excludedAlbumIds.contains(album.id)) {
      byId.putIfAbsent(album.id, () => album);
    }
  }
  final out = <TopicAlbum>[];
  final taken = <String>{};
  for (final id in scope.pinnedTopicIds) {
    final album = byId[id];
    if (album != null && taken.add(id)) out.add(album);
  }
  if (sampleLimit <= 0) return out;
  final pinnedSources = scope.pinnedSourceKeys.toSet();
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  final scored = <({double key, TopicAlbum album})>[];
  for (final album in byId.values) {
    if (taken.contains(album.id)) continue;
    final historyCount = album.works.where((w) => w.inHistory).length;
    final albumRevisitSum = album.works.fold(
      0,
      (sum, w) => sum + (w.revisitCount > 0 ? w.revisitCount : 0),
    );
    var ratedCount = 0;
    var ratingSum = 0.0;
    var unreadWorks = 0;
    for (final w in album.works) {
      if (w.userRating != null && w.ratedCount > 0) {
        ratedCount += w.ratedCount;
        ratingSum += w.userRating! * w.ratedCount;
      }
      if (w.readProgress == TopicReadProgress.unread) unreadWorks++;
    }
    final avgRating = ratedCount > 0 ? ratingSum / ratedCount : 0.0;
    final unreadRatio = album.works.isEmpty
        ? 0.0
        : unreadWorks / album.works.length;
    var sum =
        weights.readTime * math.log(1 + album.totalReadSeconds / 60.0) +
        weights.favorite * 0.6 * math.log(1 + album.favoriteCount) +
        weights.workCount * 0.5 * math.log(1 + album.workCount) +
        weights.inProgress * 0.8 * math.log(1 + album.inProgressCount) +
        weights.history * 0.4 * math.log(1 + historyCount) +
        weights.revisit * 0.35 * math.log(1 + albumRevisitSum) +
        weights.rating * 1.2 * math.log(1 + ratedCount) * (avgRating / 5.0) +
        weights.unreadExplore * 1.5 * unreadRatio;
    final last = album.lastActivityMs;
    if (last != null && last > 0) {
      final ageDays = math.max(0, now - last) / 86400000.0;
      sum += weights.recency * 1.5 * math.exp(-ageDays / 30.0);
    }
    var weight = 1.0 + sum;
    if (!weight.isFinite || weight <= 0) weight = 1.0;
    final strength = weights.randomnessStrength;
    final ignorePinnedBoost = strength != null
        ? strength.clamp(0.0, 1.0) >= 0.999
        : scope.discoverRandomness == TopicDiscoverRandomness.pureRandom;
    if (!ignorePinnedBoost && _albumHasSource(album, pinnedSources)) {
      weight *= 2.0;
    }
    var effectiveWeight = strength != null
        ? (strength.clamp(0.0, 1.0) >= 0.999
              ? 1.0
              : math.pow(weight, 1.0 - strength.clamp(0.0, 1.0)).toDouble())
        : switch (scope.discoverRandomness) {
            TopicDiscoverRandomness.balanced => weight,
            TopicDiscoverRandomness.explore =>
              math.pow(weight, 0.35).toDouble(),
            TopicDiscoverRandomness.pureRandom => 1.0,
          };
    if (!effectiveWeight.isFinite || effectiveWeight <= 0) {
      effectiveWeight = 1.0;
    }
    final u = math.Random(
      seed ^ album.id.hashCode,
    ).nextDouble().clamp(1e-9, 1.0);
    scored.add((key: -math.log(u) / effectiveWeight, album: album));
  }
  scored.sort((a, b) {
    final byKey = a.key.compareTo(b.key);
    return byKey != 0 ? byKey : a.album.id.compareTo(b.album.id);
  });
  out.addAll(scored.take(sampleLimit).map((e) => e.album));
  return out;
}

/// Discover mixed-portal plan (Stage 8-TopicVisual-2): strict
/// single allocation Hero -> Hot -> Author -> Spotlight, real
/// local data only. Eligibility gate keeps small libraries on the
/// unified list so existing behaviour is untouched.
class TopicDiscoverPortalPlan {
  final List<TopicAlbum> pinned;
  final List<TopicAlbum> hero;
  final List<TopicAlbum> hot;
  final List<TopicAlbum> authors;
  final List<TopicAlbum> spotlight;
  final List<TopicWorkItem> recentlyActive;
  final int distinctCount;
  final bool eligible;
  const TopicDiscoverPortalPlan({
    this.pinned = const [],
    this.hero = const [],
    this.hot = const [],
    this.authors = const [],
    this.spotlight = const [],
    this.recentlyActive = const [],
    this.distinctCount = 0,
    this.eligible = false,
  });
}

TopicDiscoverPortalPlan buildDiscoverPortalPlan({
  required List<TopicAlbum> customAlbums,
  required List<TopicAlbum> tagAlbums,
  required List<TopicAlbum> authorAlbums,
  required List<TopicAlbum> smartAlbums,
  required List<TopicAlbum> discoveryAlbums,
  required List<TopicWorkItem> works,
  required TopicScopeConfig scope,
}) {
  final excluded = scope.excludedAlbumIds.toSet();
  final allById = <String, TopicAlbum>{};
  for (final a in [
    ...customAlbums,
    ...tagAlbums,
    ...authorAlbums,
    ...smartAlbums,
    ...discoveryAlbums,
  ]) {
    if (!excluded.contains(a.id)) allById.putIfAbsent(a.id, () => a);
  }
  final distinctCount = allById.length;
  final taken = <String>{};
  List<TopicAlbum> claim(Iterable<TopicAlbum> pool, int limit) {
    final out = <TopicAlbum>[];
    for (final a in pool) {
      if (out.length >= limit) break;
      if (excluded.contains(a.id) || !taken.add(a.id)) continue;
      out.add(a);
    }
    return out;
  }

  // Pinned topics are claimed first, in pinned order and never
  // truncated, into their own portal section below Author; the
  // Hero stays a pure random-exploration surface (Visual-3).
  final pinned = claim([
    for (final id in scope.pinnedTopicIds)
      if (allById[id] != null) allById[id]!,
  ], 1 << 30);
  final hero = claim(discoveryAlbums, scope.discoverHeroCount.clamp(3, 8));
  int revisitSum(TopicAlbum a) =>
      a.works.fold(0, (s, w) => s + (w.revisitCount > 0 ? w.revisitCount : 0));
  int hotCompare(TopicAlbum a, TopicAlbum b) {
    var c = b.totalReadSeconds.compareTo(a.totalReadSeconds);
    if (c != 0) return c;
    c = b.favoriteCount.compareTo(a.favoriteCount);
    if (c != 0) return c;
    c = b.inProgressCount.compareTo(a.inProgressCount);
    if (c != 0) return c;
    c = revisitSum(b).compareTo(revisitSum(a));
    if (c != 0) return c;
    c = (b.lastActivityMs ?? 0).compareTo(a.lastActivityMs ?? 0);
    return c != 0 ? c : a.id.compareTo(b.id);
  }

  // Hot: discovery remainder first (Shuffle-responsive), then the
  // remaining tag/custom pool by real activity signals.
  final hotPool = <TopicAlbum>[];
  final hotSeen = <String>{};
  for (final a in discoveryAlbums) {
    if ((a.kind == TopicKind.tag || a.kind == TopicKind.custom) &&
        hotSeen.add(a.id)) {
      hotPool.add(a);
    }
  }
  final hotRest = [
    for (final a in [...tagAlbums, ...customAlbums])
      if ((a.kind == TopicKind.tag || a.kind == TopicKind.custom) &&
          !hotSeen.contains(a.id))
        a,
  ]..sort(hotCompare);
  hotPool.addAll(hotRest);
  final hot = claim(hotPool, 8);
  final authorPool = [...authorAlbums]
    ..sort((a, b) {
      var c = b.totalReadSeconds.compareTo(a.totalReadSeconds);
      if (c != 0) return c;
      c = b.workCount.compareTo(a.workCount);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
  final authors = claim(authorPool, 10);
  final spotlight = claim(smartAlbums, 6);
  final recentByKey = <String, TopicWorkItem>{};
  for (final w in works) {
    if (w.lastReadAtMs == null || w.lastReadAtMs! <= 0) continue;
    final old = recentByKey[w.workKey];
    if (old == null || (w.lastReadAtMs ?? 0) > (old.lastReadAtMs ?? 0)) {
      recentByKey[w.workKey] = w;
    }
  }
  final recentlyActive = recentByKey.values.toList()
    ..sort((a, b) {
      var c = (b.lastReadAtMs ?? 0).compareTo(a.lastReadAtMs ?? 0);
      if (c != 0) return c;
      c = b.totalReadSeconds.compareTo(a.totalReadSeconds);
      return c != 0 ? c : a.workKey.compareTo(b.workKey);
    });
  final recent = recentlyActive.take(12).toList();
  final nonEmpty = [
    hot.isNotEmpty,
    authors.isNotEmpty,
    spotlight.isNotEmpty,
    recent.isNotEmpty,
  ].where((e) => e).length;
  return TopicDiscoverPortalPlan(
    pinned: pinned,
    hero: hero,
    hot: hot,
    authors: authors,
    spotlight: spotlight,
    recentlyActive: recent,
    distinctCount: distinctCount,
    eligible: distinctCount >= 8 && hero.isNotEmpty && nonEmpty >= 2,
  );
}

/// Smart-discover section kinds (Stage 8-Discover-2), in
/// canonical tiebreak order.
enum TopicSmartDiscoverSectionKind {
  continueReading,
  recentActive,
  dormantRecall,
  highRated,
  mostDiscussed,
  unreadFavorites,
  explore,
}

/// Real local reading profile derived from deduped works only.
class TopicReadingProfile {
  final int totalWorks;
  final int inProgressCount;
  final int recent7dCount;
  final int dormantCount;
  final int readUnfinishedCount;
  final int ratedOrCommentedCount;
  final int unreadFavoriteCount;
  final int highRatedCount;
  final int commentedCount;
  final int totalComments;
  final double? averageRating;
  const TopicReadingProfile({
    this.totalWorks = 0,
    this.inProgressCount = 0,
    this.recent7dCount = 0,
    this.dormantCount = 0,
    this.readUnfinishedCount = 0,
    this.ratedOrCommentedCount = 0,
    this.unreadFavoriteCount = 0,
    this.highRatedCount = 0,
    this.commentedCount = 0,
    this.totalComments = 0,
    this.averageRating,
  });
  double get inProgressRatio =>
      totalWorks == 0 ? 0 : inProgressCount / totalWorks;
  double get recent7dRatio => totalWorks == 0 ? 0 : recent7dCount / totalWorks;
  double get dormantRatio =>
      readUnfinishedCount == 0 ? 0 : dormantCount / readUnfinishedCount;
  double get ratingCommentCoverage =>
      totalWorks == 0 ? 0 : ratedOrCommentedCount / totalWorks;
  double get unreadFavoriteRatio =>
      totalWorks == 0 ? 0 : unreadFavoriteCount / totalWorks;
}

class TopicSmartDiscoverSection {
  final TopicSmartDiscoverSectionKind kind;
  final List<TopicAlbum> albums;
  final double score;
  const TopicSmartDiscoverSection({
    required this.kind,
    required this.albums,
    required this.score,
  });
}

class TopicSmartDiscoverPlan {
  final List<TopicAlbum> pinned;
  final List<TopicSmartDiscoverSection> sections;
  final TopicReadingProfile profile;
  final int distinctCount;
  final bool eligible;
  const TopicSmartDiscoverPlan({
    this.pinned = const [],
    this.sections = const [],
    this.profile = const TopicReadingProfile(),
    this.distinctCount = 0,
    this.eligible = false,
  });
}

/// Smart discover (Stage 8-Discover-2): pure, seeded, real local
/// signals only. Pinned topics claim first into their own
/// section; dynamic sections then claim in profile-score order
/// with zero cross-section album repeats. [seed] jitters only
/// the order inside a section, never the section order itself.
TopicSmartDiscoverPlan buildSmartDiscoverPlan({
  required List<TopicAlbum> customAlbums,
  required List<TopicAlbum> tagAlbums,
  required List<TopicAlbum> authorAlbums,
  required List<TopicAlbum> smartAlbums,
  required List<TopicAlbum> discoveryAlbums,
  required List<TopicWorkItem> works,
  required TopicScopeConfig scope,
  required int nowMs,
  required int seed,
}) {
  const dayMs = 86400000;
  int clampMs(int? ms) => ms == null ? 0 : math.min(ms, nowMs);
  bool inProgress(TopicWorkItem w) =>
      w.readProgress != TopicReadProgress.finished &&
      (w.readProgress == TopicReadProgress.reading || w.hasProgress);
  bool recent7(TopicWorkItem w) {
    final last = clampMs(w.lastReadAtMs);
    return last > 0 && nowMs - last <= 7 * dayMs;
  }

  bool rated(TopicWorkItem w) => w.ratedCount > 0 || w.userRating != null;
  bool highRated(TopicWorkItem w) => (w.userRating ?? 0) >= 4.0;
  bool unreadFav(TopicWorkItem w) =>
      w.inFavorite && isTopicWorkNeverRead(w) && w.addedAtMs != null;

  // Dedupe works by key, keeping the richest record.
  final byWork = <String, TopicWorkItem>{};
  for (final w in works) {
    final old = byWork[w.workKey];
    if (old == null ||
        w.totalReadSeconds > old.totalReadSeconds ||
        clampMs(w.lastReadAtMs) > clampMs(old.lastReadAtMs)) {
      byWork[w.workKey] = w;
    }
  }
  final deduped = byWork.values.toList();
  var ratingWeighted = 0.0;
  var ratingWeight = 0;
  for (final w in deduped) {
    if (w.userRating != null) {
      final weight = w.ratedCount > 0 ? w.ratedCount : 1;
      ratingWeighted += w.userRating! * weight;
      ratingWeight += weight;
    }
  }
  final readUnfinished = deduped
      .where(
        (w) =>
            !isTopicWorkNeverRead(w) &&
            w.readProgress != TopicReadProgress.finished,
      )
      .length;
  final profile = TopicReadingProfile(
    totalWorks: deduped.length,
    inProgressCount: deduped.where(inProgress).length,
    recent7dCount: deduped.where(recent7).length,
    dormantCount: deduped.where((w) => isTopicWorkDormant(w, nowMs)).length,
    readUnfinishedCount: readUnfinished,
    ratedOrCommentedCount: deduped
        .where((w) => rated(w) || w.commentCount > 0)
        .length,
    unreadFavoriteCount: deduped.where(unreadFav).length,
    highRatedCount: deduped.where(highRated).length,
    commentedCount: deduped.where((w) => w.commentCount > 0).length,
    totalComments: deduped.fold(0, (s, w) => s + math.max(0, w.commentCount)),
    averageRating: ratingWeight == 0 ? null : ratingWeighted / ratingWeight,
  );

  final excluded = scope.excludedAlbumIds.toSet();
  final allById = <String, TopicAlbum>{};
  for (final a in [
    ...customAlbums,
    ...tagAlbums,
    ...authorAlbums,
    ...smartAlbums,
    ...discoveryAlbums,
  ]) {
    if (!excluded.contains(a.id)) allById.putIfAbsent(a.id, () => a);
  }
  final taken = <String>{};
  final pinned = <TopicAlbum>[];
  for (final id in scope.pinnedTopicIds) {
    final album = allById[id];
    if (album != null && taken.add(id)) pinned.add(album);
  }
  final discoveryOrder = <String, int>{
    for (var i = 0; i < discoveryAlbums.length; i++) discoveryAlbums[i].id: i,
  };

  double feature(TopicSmartDiscoverSectionKind kind, TopicAlbum a) {
    final ws = a.works;
    if (ws.isEmpty) return 0;
    final inProg = ws.where(inProgress).length;
    final recent = ws.where(recent7).length;
    final dormant = ws.where((w) => isTopicWorkDormant(w, nowMs)).length;
    final high = ws.where(highRated).length;
    final comments = ws.fold(0, (s, w) => s + math.max(0, w.commentCount));
    final commented = ws.where((w) => w.commentCount > 0).length;
    final unreadFavs = ws.where(unreadFav).length;
    final unread = ws.where(isTopicWorkNeverRead).length;
    var ratingSum = 0.0;
    var ratingN = 0;
    for (final w in ws) {
      if (w.userRating != null) {
        ratingSum += w.userRating!;
        ratingN++;
      }
    }
    final avg = ratingN == 0 ? 0.0 : ratingSum / ratingN;
    return switch (kind) {
      TopicSmartDiscoverSectionKind.continueReading =>
        inProg * 3.0 + recent * 2.0 + math.log(1 + a.totalReadSeconds / 60),
      TopicSmartDiscoverSectionKind.recentActive =>
        recent * 3.0 +
            (a.lastActivityMs != null && a.lastActivityMs! > 0
                ? 2.0 *
                      math.exp(
                        -math.max(0, nowMs - clampMs(a.lastActivityMs)) /
                            (14.0 * dayMs),
                      )
                : 0),
      TopicSmartDiscoverSectionKind.dormantRecall =>
        dormant * 3.0 + (ws.isEmpty ? 0 : dormant / ws.length * 2),
      TopicSmartDiscoverSectionKind.highRated => high * 3.0 + avg,
      TopicSmartDiscoverSectionKind.mostDiscussed =>
        math.log(1 + comments) * 2 + commented * 1.5,
      TopicSmartDiscoverSectionKind.unreadFavorites =>
        unreadFavs * 3.0 +
            ws
                .where(unreadFav)
                .fold(
                  0.0,
                  (s, w) =>
                      s +
                      math.exp(
                        -math.max(0, nowMs - clampMs(w.addedAtMs)) /
                            (30.0 * dayMs),
                      ),
                ),
      TopicSmartDiscoverSectionKind.explore =>
        math.log(1 + a.workCount) +
            (ws.isEmpty ? 0 : unread / ws.length) +
            (discoveryOrder.containsKey(a.id) ? 0.5 : 0),
    };
  }

  double sectionScore(TopicSmartDiscoverSectionKind kind) => switch (kind) {
    TopicSmartDiscoverSectionKind.continueReading =>
      profile.inProgressRatio * 2 +
          math.min(profile.recent7dCount, 10) / 10 * 0.5,
    TopicSmartDiscoverSectionKind.recentActive =>
      profile.recent7dRatio * 2 + profile.inProgressRatio * 0.3,
    TopicSmartDiscoverSectionKind.dormantRecall => profile.dormantRatio * 2,
    TopicSmartDiscoverSectionKind.highRated =>
      profile.ratingCommentCoverage * ((profile.averageRating ?? 0) / 5) * 1.5 +
          (profile.totalWorks == 0
              ? 0
              : profile.highRatedCount / profile.totalWorks),
    TopicSmartDiscoverSectionKind.mostDiscussed =>
      (profile.totalWorks == 0
                  ? 0
                  : profile.commentedCount / profile.totalWorks) *
              1.5 +
          math.min(profile.totalComments, 20) / 20 * 0.5,
    TopicSmartDiscoverSectionKind.unreadFavorites =>
      profile.unreadFavoriteRatio * 1.5 +
          math.min(profile.unreadFavoriteCount, 10) / 10 * 0.3,
    TopicSmartDiscoverSectionKind.explore => 0.15,
  };

  final orderedKinds = [...TopicSmartDiscoverSectionKind.values]
    ..sort((a, b) {
      final c = sectionScore(b).compareTo(sectionScore(a));
      return c != 0 ? c : a.index.compareTo(b.index);
    });

  final sections = <TopicSmartDiscoverSection>[];
  for (final kind in orderedKinds) {
    final scored = <({double key, TopicAlbum album})>[];
    for (final album in allById.values) {
      if (taken.contains(album.id)) continue;
      final f = feature(kind, album);
      if (kind != TopicSmartDiscoverSectionKind.explore && f <= 0) continue;
      final jitter =
          math.Random(
            seed ^ (kind.index * 1000003) ^ album.id.hashCode,
          ).nextDouble() *
          0.35;
      scored.add((key: f + jitter, album: album));
    }
    scored.sort((a, b) {
      final c = b.key.compareTo(a.key);
      return c != 0 ? c : a.album.id.compareTo(b.album.id);
    });
    final limit = kind == TopicSmartDiscoverSectionKind.explore ? 12 : 8;
    final claimed = <TopicAlbum>[];
    for (final entry in scored) {
      if (claimed.length >= limit) break;
      if (taken.add(entry.album.id)) claimed.add(entry.album);
    }
    if (claimed.isNotEmpty) {
      sections.add(
        TopicSmartDiscoverSection(
          kind: kind,
          albums: claimed,
          score: sectionScore(kind),
        ),
      );
    }
  }
  return TopicSmartDiscoverPlan(
    pinned: pinned,
    sections: sections,
    profile: profile,
    distinctCount: allById.length,
    eligible: allById.length >= 8 && sections.length >= 2,
  );
}

/// Canonical (parent) tag resolution with case-insensitive and
/// namespace-stripped fallbacks. Parent name always wins. The
/// lowercase lookup table is built once per resolver so hot loops
/// do not reallocate it per tag (Stage 8-TopicSourceFix-B).
class CanonicalTagResolver {
  CanonicalTagResolver(this.lookup)
    : _norm = {
        for (final e in lookup.entries) e.key.trim().toLowerCase(): e.value,
      };
  final Map<String, String> lookup;
  final Map<String, String> _norm;

  String resolve(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || lookup.isEmpty) {
      final sep = plainTagSeparatorIndex(trimmed);
      return sep > 0 ? trimmed.substring(sep + 1).trim() : trimmed;
    }
    String? hit(String v) => lookup[v] ?? _norm[v.toLowerCase()];
    final direct = hit(trimmed);
    if (direct != null) return direct.trim();
    final sep = plainTagSeparatorIndex(trimmed);
    if (sep > 0 && sep < trimmed.length - 1) {
      final bare = trimmed.substring(sep + 1).trim();
      final mapped = hit(bare);
      if (mapped != null) return mapped.trim();
      return bare;
    }
    return trimmed;
  }
}

String resolveCanonicalTagWithLookup(String raw, Map<String, String> lookup) =>
    CanonicalTagResolver(lookup).resolve(raw);

bool _isAuthorCategory(String key, Map<String, String> dimensions) =>
    resolveTagDimensionPure(dimensions, key) == kAuthorDimension;

/// Strict author extraction (Stage 8-TopicSourceFix-A): only values
/// declared under an author category — user-designated author parent
/// or built-in author/artist namespace — count. Free-form
/// favorite.author / history.subtitle and unbacked meta.author
/// (including washed tier-3 cache values) never produce an author.
String? resolveCleanTopicAuthor({
  ComicMetaRecord? meta,
  List<String> favoriteTags = const [],
  Map<String, List<String>> rescueTags = const {},
  Map<String, String> dimensions = const {},
  Map<String, String> tagLookup = const {},
  // Legacy parameters retained for call-site compatibility; ignored.
  String? title,
  String? favoriteAuthor,
  String? historySubtitle,
}) {
  String? found;
  void scanStructured(Map<String, List<String>> tags) {
    if (found != null) return;
    for (final e in tags.entries) {
      if (!_isAuthorCategory(e.key, dimensions)) continue;
      for (final v in e.value) {
        if (v.trim().isNotEmpty) {
          found = v.trim();
          return;
        }
      }
    }
  }

  void scanFlat(Iterable<String> tags) {
    if (found != null) return;
    for (final t in tags) {
      final sep = plainTagSeparatorIndex(t);
      if (sep <= 0 || sep >= t.length - 1) continue;
      final ns = t.substring(0, sep).trim();
      if (!_isAuthorCategory(ns, dimensions)) continue;
      final v = t.substring(sep + 1).trim();
      if (v.isNotEmpty) {
        found = v;
        return;
      }
    }
  }

  if (meta != null) scanStructured(meta.tags);
  if (found == null && meta != null) scanFlat(meta.plainTags);
  if (found == null) scanFlat(favoriteTags);
  if (found == null) scanStructured(rescueTags);
  if (found == null) return null;
  // Mapped parent author name wins; try namespaced forms too.
  final resolver = CanonicalTagResolver(tagLookup);
  final bare = CanonicalTagResolver(const {});
  for (final candidate in ['author:$found', 'artist:$found', found!]) {
    final mapped = resolver.resolve(candidate);
    if (mapped != bare.resolve(candidate)) return mapped;
  }
  return resolver.resolve(found!);
}

String? _resolveWorkAuthor(
  List<TopicSourceEntry> members, {
  required Map<String, Map<String, String>> dimensionsBySource,
  required Map<String, String> tagLookup,
}) {
  for (final e in members) {
    final author = resolveCleanTopicAuthor(
      meta: e.meta,
      favoriteTags: e.favoriteTags,
      rescueTags: e.rescueTags,
      dimensions: dimensionsBySource[e.sourceKey] ?? const {},
      tagLookup: tagLookup,
    );
    if (author != null && author.isNotEmpty) return author;
  }
  return null;
}

bool _entryParticipates(TopicSourceEntry e, TopicScopeConfig scope) {
  final tier = e.meta?.sourceTier ?? 0;
  if (scope.includeFavorites && e.inFavorite) return true;
  if (scope.includeHistoryAndStats && (e.inHistory || e.totalReadSeconds > 0)) {
    return true;
  }
  if (scope.includeDetailViewed && tier >= kTierDetail) return true;
  if (scope.includeListPassBy && tier == kTierList) return true;
  if (scope.includeReviewed && e.hasReview) return true;
  return false;
}

int _entryPriority(TopicSourceEntry e) =>
    (e.inFavorite ? 100 : 0) + (e.meta?.sourceTier ?? 0);

/// Filter by participation layers, then merge entries into logical
/// works by alias lookup. Tag caliber matches Stage 7B-1-Fix exactly
/// (shared [extractMetaTagsForDimension]); favorite flat tags count
/// only for genre/all and skip author prefixes via the same split.
/// Shared raw (pre-canonical) tag extraction for one work's member
/// entries. Single caliber for works and the tag library counts.
Set<String> rawTagsForWorkMembers(
  List<TopicSourceEntry> members, {
  required TopicScopeConfig scope,
  Map<String, Map<String, String>> dimensionsBySource = const {},
  Map<String, List<String>> customTagsByKey = const {},
}) {
  final rawTags = <String>{};
  for (final e in members) {
    final dimensions = dimensionsBySource[e.sourceKey] ?? const {};
    if (e.meta != null) {
      rawTags.addAll(
        extractMetaTagsForDimension(
          e.meta!,
          dimension: scope.dimension,
          dimensions: dimensions,
        ),
      );
    }
    if ((e.meta?.tags.isEmpty ?? true) && e.rescueTags.isNotEmpty) {
      rawTags.addAll(
        extractMetaTagsForDimension(
          ComicMetaRecord(
            sourceKey: e.sourceKey,
            comicId: e.comicId,
            tags: e.rescueTags,
          ),
          dimension: scope.dimension,
          dimensions: dimensions,
        ),
      );
    }
    if (e.favoriteTags.isNotEmpty) {
      final thin = ComicMetaRecord(
        sourceKey: e.sourceKey,
        comicId: e.comicId,
        plainTags: e.favoriteTags,
      );
      rawTags.addAll(
        extractMetaTagsForDimension(
          thin,
          dimension: scope.dimension,
          dimensions: dimensions,
        ),
      );
    }
    for (final t in customTagsByKey[e.key] ?? const <String>[]) {
      final clean = t.trim();
      if (clean.isNotEmpty &&
          (scope.dimension == 'genre' || scope.dimension == 'all')) {
        rawTags.add(clean);
      }
    }
  }
  return rawTags;
}

/// Participating entries grouped into logical works (alias merged).
Map<String, List<TopicSourceEntry>> _groupParticipating(
  Iterable<TopicSourceEntry> entries, {
  required TopicScopeConfig scope,
  Map<String, String> aliasLookup = const {},
  Set<String> curatedMemberKeys = const {},
}) {
  final byWork = <String, List<TopicSourceEntry>>{};
  for (final e in entries) {
    if (!isUsableComicKey(e.key)) continue;
    final curated =
        curatedMemberKeys.contains(e.key) ||
        curatedMemberKeys.contains(aliasLookup[e.key] ?? e.key);
    if (!curated &&
        (scope.sourceOverrides[e.sourceKey]?.enabled == false ||
            !_entryParticipates(e, scope))) {
      continue;
    }
    byWork.putIfAbsent(aliasLookup[e.key] ?? e.key, () => []).add(e);
  }
  return byWork;
}

/// Honest progress: unknown chapterCount never yields finished.
/// Grouped chapters use readEpisode coverage as a degraded proxy
/// (group sizes are unknown, so this can over/under-count).
TopicReadProgress resolveEntryReadProgress(TopicSourceEntry e) {
  if (!e.inHistory && !e.hasProgress && e.totalReadSeconds <= 0) {
    return TopicReadProgress.unread;
  }
  final cc = e.meta?.chapterCount;
  if (cc != null && cc > 0) {
    final maxPage = e.historyMaxPage ?? 0;
    final atLastPage = maxPage > 0 && (e.historyPage ?? 0) >= maxPage;
    if (atLastPage) {
      if (e.historyGroup == null) {
        if ((e.historyEp ?? 0) >= cc) return TopicReadProgress.finished;
      } else {
        final covered = <String>{};
        for (final v in e.historyReadEpisode) {
          final parts = v.split('-');
          if (parts.length != 2) continue;
          final g = int.tryParse(parts[0]);
          final c = int.tryParse(parts[1]);
          if (g != null && c != null && g > 0 && c > 0) covered.add(v);
        }
        if (covered.length >= cc) return TopicReadProgress.finished;
      }
    }
  }
  return TopicReadProgress.reading;
}

class TopicWorkTimeStats {
  final int last7dSeconds;
  final int? last7dLastReadAtMs;
  final int lastWeekSeconds;
  final int? lastWeekLastReadAtMs;
  final Map<String, int> monthLastReadAtMs;
  final Map<String, int> monthSeconds;
  final int sessionChunks;
  const TopicWorkTimeStats({
    this.last7dSeconds = 0,
    this.last7dLastReadAtMs,
    this.lastWeekSeconds = 0,
    this.lastWeekLastReadAtMs,
    this.monthLastReadAtMs = const {},
    this.monthSeconds = const {},
    this.sessionChunks = 0,
  });
}

List<TopicWorkItem> buildTopicWorks(
  Iterable<TopicSourceEntry> entries, {
  required TopicScopeConfig scope,
  Map<String, String> aliasLookup = const {},
  Map<String, Map<String, String>> dimensionsBySource = const {},
  Map<String, String> tagLookup = const {},
  Map<String, List<String>> customTagsByKey = const {},
  Map<String, String> canonicalTitlesByWorkKey = const {},
  Set<String> curatedMemberKeys = const {},
}) {
  final excluded = scope.excludedTags.map((t) => t.trim()).toSet();
  // Curated members stay resolvable even outside the auto scope;
  // callers must keep auto/rule evaluation on the scoped works so
  // this never leaks scope-excluded works into auto topics.
  final byWork = _groupParticipating(
    entries,
    scope: scope,
    aliasLookup: aliasLookup,
    curatedMemberKeys: curatedMemberKeys,
  );
  final resolver = CanonicalTagResolver(tagLookup);
  final works = <TopicWorkItem>[];
  byWork.forEach((workKey, members) {
    final sorted = [...members]
      ..sort((a, b) => _entryPriority(b).compareTo(_entryPriority(a)));
    final rawTags = rawTagsForWorkMembers(
      members,
      scope: scope,
      dimensionsBySource: dimensionsBySource,
      customTagsByKey: customTagsByKey,
    );
    final canonicalTags = <String>{
      for (final raw in rawTags) resolver.resolve(raw),
    }..removeWhere((t) => t.isEmpty || excluded.contains(t));
    int? lastRead;
    int? addedAt;
    for (final e in members) {
      final v = e.lastReadAtMs;
      if (v != null && (lastRead == null || v > lastRead)) lastRead = v;
      final a = e.addedAtMs;
      if (a != null && a > 0 && (addedAt == null || a > addedAt)) {
        addedAt = a;
      }
    }
    // Single-member history position: most recent member wins;
    // fall back to the first member carrying any history position.
    TopicSourceEntry? historyMember;
    for (final e in members) {
      if (e.lastReadAtMs == null) continue;
      if (!e.inHistory &&
          e.historyEp == null &&
          e.historyPage == null &&
          e.historyMaxPage == null) {
        continue;
      }
      if (historyMember == null ||
          e.lastReadAtMs! > historyMember.lastReadAtMs!) {
        historyMember = e;
      }
    }
    historyMember ??= () {
      for (final e in sorted) {
        if (e.historyEp != null ||
            e.historyPage != null ||
            e.historyMaxPage != null) {
          return e;
        }
      }
      return null;
    }();
    int? chapterCount = historyMember?.meta?.chapterCount;
    if (chapterCount == null || chapterCount <= 0) {
      chapterCount = null;
      for (final e in members) {
        final v = e.meta?.chapterCount;
        if (v != null && v > 0 && (chapterCount == null || v > chapterCount)) {
          chapterCount = v;
        }
      }
    }
    final totalComments = members.fold(0, (s, e) => s + e.commentCount);
    final totalRated = members.fold(0, (s, e) => s + e.ratedCount);
    final totalRatingSum = members.fold(0, (s, e) => s + e.ratingSum);
    int? lastCommented;
    String? lastCommentExcerpt;
    int? excerptAt;
    for (final e in members) {
      final v = e.lastCommentedAtMs;
      if (v != null && v > 0 && (lastCommented == null || v > lastCommented)) {
        lastCommented = v;
      }
      final excerpt = e.lastCommentExcerpt?.trim() ?? '';
      if (excerpt.isNotEmpty && (excerptAt == null || (v ?? 0) > excerptAt)) {
        excerptAt = v ?? 0;
        lastCommentExcerpt = excerpt;
      }
    }
    works.add(
      TopicWorkItem(
        workKey: workKey,
        memberKeys: {for (final e in members) e.key}.toList()..sort(),
        title: () {
          final candidates = <({String title, String id, String source})>[
            if ((canonicalTitlesByWorkKey[workKey]?.trim().isNotEmpty ?? false))
              (
                title: canonicalTitlesByWorkKey[workKey]!.trim(),
                id: sorted.first.comicId,
                source: sorted.first.sourceKey,
              ),
            for (final e in sorted) ...[
              if ((e.title?.trim().isNotEmpty ?? false))
                (title: e.title!.trim(), id: e.comicId, source: e.sourceKey),
              if ((e.meta?.title?.trim().isNotEmpty ?? false))
                (
                  title: e.meta!.title!.trim(),
                  id: e.comicId,
                  source: e.sourceKey,
                ),
            ],
          ];
          for (final c in candidates) {
            if (!isPlaceholderComicTitle(
              c.title,
              comicId: c.id,
              sourceKey: c.source,
            )) {
              return c.title;
            }
          }
          return candidates.isEmpty ? null : candidates.first.title;
        }(),
        cover: () {
          // Per-member fallback: an empty-string cover must not
          // shadow the same member's non-empty meta cover.
          for (final e in sorted) {
            for (final v in [e.cover, e.meta?.cover]) {
              final trimmed = v?.trim() ?? '';
              if (trimmed.isNotEmpty) return trimmed;
            }
          }
          return null;
        }(),
        author: _resolveWorkAuthor(
          members,
          dimensionsBySource: dimensionsBySource,
          tagLookup: tagLookup,
        ),
        inFavorite: members.any((e) => e.inFavorite),
        inHistory: members.any((e) => e.inHistory),
        hasProgress: members.any((e) => e.hasProgress),
        totalReadSeconds: members.fold(
          0,
          (s, e) => s + math.max(0, e.totalReadSeconds),
        ),
        maxSourceTier: members.fold(
          0,
          (m, e) => math.max(m, e.meta?.sourceTier ?? 0),
        ),
        lastReadAtMs: lastRead,
        favoriteGroups: {for (final e in members) ...e.favoriteGroups}.toList()
          ..sort(),
        canonicalTags: canonicalTags,
        readProgress: () {
          var result = TopicReadProgress.unread;
          for (final e in members) {
            final v = resolveEntryReadProgress(e);
            if (v == TopicReadProgress.finished) {
              return TopicReadProgress.finished;
            }
            if (v == TopicReadProgress.reading) {
              result = TopicReadProgress.reading;
            }
          }
          return result;
        }(),
        addedAtMs: addedAt,
        historyEp: historyMember?.historyEp,
        historyPage: historyMember?.historyPage,
        historyMaxPage: historyMember?.historyMaxPage,
        chapterCount: chapterCount,
        commentCount: totalComments,
        ratedCount: totalRated,
        userRating: totalRated > 0 ? totalRatingSum / totalRated : null,
        lastCommentedAtMs: lastCommented,
        lastCommentExcerpt: lastCommentExcerpt,
      ),
    );
  });
  works.sort((a, b) => a.workKey.compareTo(b.workKey));
  return works;
}

int _workSort(TopicWorkItem a, TopicWorkItem b) {
  if (a.inFavorite != b.inFavorite) return a.inFavorite ? -1 : 1;
  final s = b.totalReadSeconds.compareTo(a.totalReadSeconds);
  if (s != 0) return s;
  final r = (b.lastReadAtMs ?? 0).compareTo(a.lastReadAtMs ?? 0);
  if (r != 0) return r;
  return a.workKey.compareTo(b.workKey);
}

TopicAlbum _album(
  String id,
  String title,
  TopicKind kind,
  List<TopicWorkItem> works,
  TopicScopeConfig scope, {
  bool preserveOrder = false,
}) {
  final sorted = preserveOrder ? [...works] : ([...works]..sort(_workSort));
  int? lastActivity;
  for (final w in sorted) {
    final v = w.lastReadAtMs;
    if (v != null && (lastActivity == null || v > lastActivity)) {
      lastActivity = v;
    }
  }
  return TopicAlbum(
    id: id,
    title: title,
    kind: kind,
    works: sorted,
    favoriteCount: sorted.where((w) => w.inFavorite).length,
    inProgressCount: sorted.where(isTopicWorkInProgress).length,
    totalReadSeconds: sorted.fold(0, (s, w) => s + w.totalReadSeconds),
    lastActivityMs: lastActivity,
    isPinned: scope.pinnedTopicIds.contains(id),
  );
}

/// Auto albums by canonical tag and by normalized author.
List<TopicAlbum> buildAutoTopics(
  List<TopicWorkItem> works, {
  required TopicScopeConfig scope,
}) {
  final byTag = <String, List<TopicWorkItem>>{};
  final byAuthor = <String, List<TopicWorkItem>>{};
  final authorDisplay = <String, Map<String, int>>{};
  for (final w in works) {
    for (final tag in w.canonicalTags) {
      byTag.putIfAbsent(tag, () => []).add(w);
    }
    final author = w.author?.trim();
    if (author != null && author.isNotEmpty) {
      final norm = author.toLowerCase();
      byAuthor.putIfAbsent(norm, () => []).add(w);
      final counts = authorDisplay.putIfAbsent(norm, () => {});
      counts[author] = (counts[author] ?? 0) + 1;
    }
  }
  final albums = <TopicAlbum>[];
  final disabledParents = {
    for (final p in scope.disabledParents)
      if (p.trim().isNotEmpty) p.trim(),
  };
  final excludedAlbumIds = scope.excludedAlbumIds.toSet();
  byTag.forEach((tag, ws) {
    final id = 'auto:tag:$tag';
    if (disabledParents.contains(tag) || excludedAlbumIds.contains(id)) {
      return;
    }
    var threshold = scope.minItemsByParent[tag] ?? scope.minItemsPerTopic;
    final sourceKeys = <String>{
      for (final w in ws)
        for (final key in w.memberKeys)
          if (key.contains('@')) key.substring(0, key.indexOf('@')),
    };
    if (sourceKeys.length == 1) {
      final override =
          scope.sourceOverrides[sourceKeys.single]?.minItemsOverride;
      if (override != null) threshold = math.max(threshold, override);
    }
    if (ws.length >= threshold) {
      albums.add(_album(id, tag, TopicKind.tag, ws, scope));
    }
  });
  byAuthor.forEach((norm, ws) {
    if (excludedAlbumIds.contains('auto:author:$norm')) return;
    if (ws.length < (scope.minItemsPerAuthor ?? scope.minItemsPerTopic)) {
      return;
    }
    final counts = authorDisplay[norm]!;
    final display = counts.entries.toList()
      ..sort((a, b) {
        final c = b.value.compareTo(a.value);
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    albums.add(
      _album(
        'auto:author:$norm',
        display.first.key,
        TopicKind.author,
        ws,
        scope,
      ),
    );
  });
  albums.sort((a, b) {
    if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
    final s = b.totalReadSeconds.compareTo(a.totalReadSeconds);
    if (s != 0) return s;
    final c = b.workCount.compareTo(a.workCount);
    if (c != 0) return c;
    return a.id.compareTo(b.id);
  });
  return albums;
}

/// Smart albums: progress + time buckets. Order is preserved
/// (time-desc) and never re-sorted by _workSort.
List<TopicAlbum> buildSmartTopics(
  List<TopicWorkItem> works, {
  required TopicScopeConfig scope,
  Map<String, TopicWorkTimeStats> timeStatsByWorkKey = const {},
  Map<String, int> revisitCountsByWorkKey = const {},
  TopicFrequentSource frequentSource = TopicFrequentSource.events,
  int? nowMs,
}) {
  final excluded = scope.excludedAlbumIds.toSet();
  final albums = <TopicAlbum>[];
  void add(String id, String title, List<TopicWorkItem> ws) {
    if (ws.isEmpty || excluded.contains(id)) return;
    albums.add(
      _album(id, title, TopicKind.smart, ws, scope, preserveOrder: true),
    );
  }

  int byLastRead(TopicWorkItem a, TopicWorkItem b) {
    final c = (b.lastReadAtMs ?? 0).compareTo(a.lastReadAtMs ?? 0);
    if (c != 0) return c;
    final s = b.totalReadSeconds.compareTo(a.totalReadSeconds);
    return s != 0 ? s : a.workKey.compareTo(b.workKey);
  }

  add(
    'auto:smart:progress-reading',
    'In progress',
    works.where((w) => w.readProgress == TopicReadProgress.reading).toList()
      ..sort(byLastRead),
  );
  // Unread keeps the default work sort via a pre-sorted list.
  add(
    'auto:smart:progress-unread',
    'Unread',
    works.where((w) => w.readProgress == TopicReadProgress.unread).toList()
      ..sort(_workSort),
  );
  add(
    'auto:smart:progress-finished',
    'Finished',
    works.where((w) => w.readProgress == TopicReadProgress.finished).toList()
      ..sort(byLastRead),
  );
  TopicWorkTimeStats? stats(TopicWorkItem w) => timeStatsByWorkKey[w.workKey];
  add(
    'auto:smart:recent-7d',
    'Last 7 days',
    works.where((w) => stats(w)?.last7dLastReadAtMs != null).toList()
      ..sort((a, b) {
        final c = stats(
          b,
        )!.last7dLastReadAtMs!.compareTo(stats(a)!.last7dLastReadAtMs!);
        return c != 0 ? c : a.workKey.compareTo(b.workKey);
      }),
  );
  add(
    'auto:smart:last-week',
    'Last week',
    works.where((w) => stats(w)?.lastWeekLastReadAtMs != null).toList()
      ..sort((a, b) {
        final c = stats(
          b,
        )!.lastWeekLastReadAtMs!.compareTo(stats(a)!.lastWeekLastReadAtMs!);
        return c != 0 ? c : a.workKey.compareTo(b.workKey);
      }),
  );
  // Frequently revisited: all comics equally, no gallery filter.
  int revisitOf(TopicWorkItem w) =>
      revisitCountsByWorkKey[w.workKey] ?? w.revisitCount;
  int chunksOf(TopicWorkItem w) => stats(w)?.sessionChunks ?? 0;
  final frequent =
      works.where((w) {
        return frequentSource == TopicFrequentSource.events
            ? revisitOf(w) >= 2
            : chunksOf(w) >= 3;
      }).toList()..sort((a, b) {
        final primary = frequentSource == TopicFrequentSource.events
            ? revisitOf(b).compareTo(revisitOf(a))
            : chunksOf(b).compareTo(chunksOf(a));
        if (primary != 0) return primary;
        final sec = b.totalReadSeconds.compareTo(a.totalReadSeconds);
        if (sec != 0) return sec;
        final last = (b.lastReadAtMs ?? 0).compareTo(a.lastReadAtMs ?? 0);
        return last != 0 ? last : a.workKey.compareTo(b.workKey);
      });
  add('auto:smart:frequent', 'Frequently revisited', frequent);
  int byWorkKey(TopicWorkItem a, TopicWorkItem b) =>
      a.workKey.compareTo(b.workKey);
  add(
    'auto:smart:high-rated',
    'High rated',
    works.where((w) => (w.userRating ?? 0) >= 4.0).toList()..sort((a, b) {
      var c = b.userRating!.compareTo(a.userRating!);
      if (c != 0) return c;
      c = b.commentCount.compareTo(a.commentCount);
      if (c != 0) return c;
      c = (b.lastCommentedAtMs ?? 0).compareTo(a.lastCommentedAtMs ?? 0);
      return c != 0 ? c : byWorkKey(a, b);
    }),
  );
  add(
    'auto:smart:recent-commented',
    'Recently commented',
    works.where((w) => w.commentCount > 0).toList()..sort((a, b) {
      var c = (b.lastCommentedAtMs ?? 0).compareTo(a.lastCommentedAtMs ?? 0);
      if (c != 0) return c;
      c = b.commentCount.compareTo(a.commentCount);
      if (c != 0) return c;
      c = (b.userRating ?? -1).compareTo(a.userRating ?? -1);
      return c != 0 ? c : byWorkKey(a, b);
    }),
  );
  add(
    'auto:smart:most-commented',
    'Most commented',
    works.where((w) => w.commentCount >= 2).toList()..sort((a, b) {
      var c = b.commentCount.compareTo(a.commentCount);
      if (c != 0) return c;
      c = (b.lastCommentedAtMs ?? 0).compareTo(a.lastCommentedAtMs ?? 0);
      if (c != 0) return c;
      c = (b.userRating ?? -1).compareTo(a.userRating ?? -1);
      return c != 0 ? c : byWorkKey(a, b);
    }),
  );
  final months = <String, List<TopicWorkItem>>{};
  for (final w in works) {
    for (final ym in stats(w)?.monthLastReadAtMs.keys ?? const <String>[]) {
      months.putIfAbsent(ym, () => []).add(w);
    }
  }
  final monthKeys = months.keys.toList()..sort((a, b) => b.compareTo(a));
  for (final ym in monthKeys) {
    final ws = months[ym]!
      ..sort((a, b) {
        final c = (stats(b)?.monthLastReadAtMs[ym] ?? 0).compareTo(
          stats(a)?.monthLastReadAtMs[ym] ?? 0,
        );
        return c != 0 ? c : a.workKey.compareTo(b.workKey);
      });
    add('auto:smart:month-$ym', ym, ws);
  }
  return albums;
}

/// One day of real reading-session seconds (SmartTopics-4).
typedef TopicDailyReading = ({String dateLabel, int seconds, int workCount});

/// Pure smart-workbench aggregation (Stage 8-SmartTopics-4).
/// Every number comes from [works], the smart albums, or the
/// read-only period/daily sidecars; missing sidecars stay null
/// instead of being replaced by lifetime totals.
class TopicSmartWorkbenchPlan {
  final TopicAlbum? heroAlbum;
  final int totalWorks;
  final int inProgressCount;
  final int inProgressSeconds;
  final double inProgressRatio;
  final int finishedCount;
  final int finishedSeconds;
  final double finishedRatio;
  final int recent7dWorkCount;

  /// Real last-7-days period seconds, or null without a sidecar.
  final int? recent7dSeconds;
  final List<TopicDailyReading> daily7d;
  final int frequentWorkCount;
  final int frequentRevisits;
  final int frequentSeconds;
  final List<TopicAlbum> picks;
  final List<({TopicAlbum album, int? periodSeconds})> timeTrack;
  final List<TopicWorkItem> commentedWorks;
  final TopicWorkItem? latestCommentWork;

  const TopicSmartWorkbenchPlan({
    this.heroAlbum,
    this.totalWorks = 0,
    this.inProgressCount = 0,
    this.inProgressSeconds = 0,
    this.inProgressRatio = 0,
    this.finishedCount = 0,
    this.finishedSeconds = 0,
    this.finishedRatio = 0,
    this.recent7dWorkCount = 0,
    this.recent7dSeconds,
    this.daily7d = const [],
    this.frequentWorkCount = 0,
    this.frequentRevisits = 0,
    this.frequentSeconds = 0,
    this.picks = const [],
    this.timeTrack = const [],
    this.commentedWorks = const [],
    this.latestCommentWork,
  });
}

TopicSmartWorkbenchPlan buildSmartWorkbenchPlan({
  required List<TopicAlbum> smartAlbums,
  required List<TopicWorkItem> works,
  Map<String, int> periodSecondsByAlbumId = const {},
  List<TopicDailyReading> daily7d = const [],
}) {
  final byId = <String, TopicAlbum>{};
  for (final a in smartAlbums) {
    if (a.works.isNotEmpty) byId.putIfAbsent(a.id, () => a);
  }
  final dedup = <String, TopicWorkItem>{};
  for (final w in works) {
    dedup.putIfAbsent(w.workKey, () => w);
  }
  final pool = dedup.values.toList();
  int countOf(TopicReadProgress p) =>
      pool.where((w) => w.readProgress == p).length;
  int secondsOf(TopicReadProgress p) => pool
      .where((w) => w.readProgress == p)
      .fold(0, (s, w) => s + math.max(0, w.totalReadSeconds));
  double ratio(int n) => pool.isEmpty ? 0 : n / pool.length;
  final inProgress = countOf(TopicReadProgress.reading);
  final finished = countOf(TopicReadProgress.finished);
  final recent = byId['auto:smart:recent-7d'];
  final frequent = byId['auto:smart:frequent'];
  const pickPriority = [
    'auto:smart:high-rated',
    'auto:smart:frequent',
    'auto:smart:most-commented',
    'auto:smart:progress-reading',
    'auto:smart:progress-unread',
    'auto:smart:recent-commented',
  ];
  final picks = <TopicAlbum>[];
  final picked = <String>{};
  for (final id in pickPriority) {
    final a = byId[id];
    if (a != null && picked.add(a.id)) picks.add(a);
    if (picks.length >= 3) break;
  }
  if (picks.length < 3) {
    for (final a in smartAlbums) {
      if (a.works.isEmpty || !picked.add(a.id)) continue;
      picks.add(a);
      if (picks.length >= 3) break;
    }
  }
  final monthIds = [
    for (final id in byId.keys)
      if (id.startsWith('auto:smart:month-')) id,
  ]..sort((a, b) => b.compareTo(a));
  final timeIds = [
    if (byId.containsKey('auto:smart:recent-7d')) 'auto:smart:recent-7d',
    if (byId.containsKey('auto:smart:last-week')) 'auto:smart:last-week',
    ...monthIds,
  ];
  final commented = pool.where((w) => w.commentCount > 0).toList()
    ..sort((a, b) {
      final c = (b.lastCommentedAtMs ?? 0).compareTo(a.lastCommentedAtMs ?? 0);
      if (c != 0) return c;
      final n = b.commentCount.compareTo(a.commentCount);
      return n != 0 ? n : a.workKey.compareTo(b.workKey);
    });
  TopicWorkItem? latest;
  for (final w in commented) {
    if ((w.lastCommentExcerpt?.trim().isNotEmpty ?? false)) {
      latest = w;
      break;
    }
  }
  latest ??= commented.isEmpty ? null : commented.first;
  return TopicSmartWorkbenchPlan(
    heroAlbum:
        byId['auto:smart:progress-reading'] ??
        (byId.isEmpty
            ? null
            : smartAlbums.firstWhere((a) => a.works.isNotEmpty)),
    totalWorks: pool.length,
    inProgressCount: inProgress,
    inProgressSeconds: secondsOf(TopicReadProgress.reading),
    inProgressRatio: ratio(inProgress),
    finishedCount: finished,
    finishedSeconds: secondsOf(TopicReadProgress.finished),
    finishedRatio: ratio(finished),
    recent7dWorkCount: recent?.works.length ?? 0,
    recent7dSeconds:
        periodSecondsByAlbumId['auto:smart:recent-7d'] ??
        (daily7d.isEmpty
            ? null
            : daily7d.fold<int>(0, (s, d) => s + math.max(0, d.seconds))),
    daily7d: daily7d,
    frequentWorkCount: frequent?.works.length ?? 0,
    frequentRevisits:
        frequent?.works.fold<int>(0, (s, w) => s + topicWorkRevisitSignal(w)) ??
        0,
    frequentSeconds: frequent?.totalReadSeconds ?? 0,
    picks: picks,
    timeTrack: [
      for (final id in timeIds)
        (album: byId[id]!, periodSeconds: periodSecondsByAlbumId[id]),
    ],
    commentedWorks: commented.take(8).toList(),
    latestCommentWork: latest,
  );
}

/// Parent/tag pairs for one entry, single caliber shared by parent
/// groups and work parent selectors. Flat tags keep parent ''.
Set<({String parent, String tag})> _parentPairsForEntry(
  TopicSourceEntry e, {
  required TopicScopeConfig scope,
  Map<String, String> dimensions = const {},
}) {
  final pairs = <({String parent, String tag})>{};
  if (e.meta != null) {
    pairs.addAll(
      extractMetaTagParentsForDimension(
        e.meta!,
        dimension: scope.dimension,
        dimensions: dimensions,
      ),
    );
  }
  if ((e.meta?.tags.isEmpty ?? true) && e.rescueTags.isNotEmpty) {
    pairs.addAll(
      extractMetaTagParentsForDimension(
        ComicMetaRecord(
          sourceKey: e.sourceKey,
          comicId: e.comicId,
          tags: e.rescueTags,
        ),
        dimension: scope.dimension,
        dimensions: dimensions,
      ),
    );
  }
  if (e.favoriteTags.isNotEmpty) {
    pairs.addAll(
      extractMetaTagParentsForDimension(
        ComicMetaRecord(
          sourceKey: e.sourceKey,
          comicId: e.comicId,
          plainTags: e.favoriteTags,
        ),
        dimension: scope.dimension,
        dimensions: dimensions,
      ),
    );
  }
  return pairs;
}

/// Every participating work's (source, parent) selectors, without
/// any auto-album min-items threshold, so low-threshold works can
/// still join a cross-source parent group. Keyed by workKey and by
/// each member key.
Map<String, Set<TopicParentSelector>> buildWorkParentSelectors(
  Iterable<TopicSourceEntry> entries, {
  required TopicScopeConfig scope,
  Map<String, String> aliasLookup = const {},
  Map<String, Map<String, String>> dimensionsBySource = const {},
  Set<String> curatedMemberKeys = const {},
}) {
  final byWork = _groupParticipating(
    entries,
    scope: scope,
    aliasLookup: aliasLookup,
    curatedMemberKeys: curatedMemberKeys,
  );
  final out = <String, Set<TopicParentSelector>>{};
  byWork.forEach((workKey, members) {
    final selectors = <TopicParentSelector>{};
    for (final e in members) {
      for (final pair in _parentPairsForEntry(
        e,
        scope: scope,
        dimensions: dimensionsBySource[e.sourceKey] ?? const {},
      )) {
        selectors.add(
          TopicParentSelector(
            sourceKey: e.sourceKey,
            parent: pair.parent.trim(),
          ),
        );
      }
    }
    if (selectors.isEmpty) return;
    out[workKey] = selectors;
    for (final e in members) {
      out.putIfAbsent(e.key, () => selectors);
    }
  });
  return out;
}

/// Source -> parent -> albums groups (Stage 8-TopicHubRedesign-2).
/// Same-named parents from different sources stay separate; flat
/// tags appear under parent ''. Albums deduplicated by id per group.
List<({String sourceKey, String parent, List<TopicAlbum> albums})>
buildTopicSourceParentGroups(
  Iterable<TopicSourceEntry> entries, {
  required List<TopicAlbum> autoAlbums,
  required TopicScopeConfig scope,
  Map<String, String> aliasLookup = const {},
  Map<String, Map<String, String>> dimensionsBySource = const {},
  Map<String, String> tagLookup = const {},
}) {
  final tagAlbums = <String, TopicAlbum>{
    for (final a in autoAlbums)
      if (a.kind == TopicKind.tag) a.title: a,
  };
  if (tagAlbums.isEmpty) return const [];
  final excluded = scope.excludedTags.map((t) => t.trim()).toSet();
  final resolver = CanonicalTagResolver(tagLookup);
  final byGroup = <TopicParentSelector, Map<String, TopicAlbum>>{};
  final byWork = _groupParticipating(
    entries,
    scope: scope,
    aliasLookup: aliasLookup,
  );
  for (final members in byWork.values) {
    for (final e in members) {
      for (final pair in _parentPairsForEntry(
        e,
        scope: scope,
        dimensions: dimensionsBySource[e.sourceKey] ?? const {},
      )) {
        final canonical = resolver.resolve(pair.tag);
        final album = tagAlbums[canonical];
        if (canonical.isEmpty ||
            excluded.contains(canonical) ||
            album == null) {
          continue;
        }
        final selector = TopicParentSelector(
          sourceKey: e.sourceKey,
          parent: pair.parent.trim(),
        );
        byGroup.putIfAbsent(selector, () => {})[album.id] = album;
      }
    }
  }
  final groups = <({String sourceKey, String parent, List<TopicAlbum> albums})>[
    for (final e in byGroup.entries)
      if (e.value.isNotEmpty)
        (
          sourceKey: e.key.sourceKey,
          parent: e.key.parent,
          albums: e.value.values.toList()..sort((a, b) => a.id.compareTo(b.id)),
        ),
  ];
  groups.sort((a, b) {
    final bySource = a.sourceKey.toLowerCase().compareTo(
      b.sourceKey.toLowerCase(),
    );
    if (bySource != 0) return bySource;
    final c = b.albums.length.compareTo(a.albums.length);
    return c != 0
        ? c
        : a.parent.toLowerCase().compareTo(b.parent.toLowerCase());
  });
  return groups;
}

/// Dynamic parent-category groups for auto tag albums
/// (Stage 8-TopicArch-2, display layer only). Compatibility wrapper
/// over [buildTopicSourceParentGroups]; flat (parent '') groups are
/// omitted exactly as before.
List<({String parent, List<TopicAlbum> albums})> buildTopicParentGroups(
  Iterable<TopicSourceEntry> entries, {
  required List<TopicAlbum> autoAlbums,
  required TopicScopeConfig scope,
  Map<String, Map<String, String>> dimensionsBySource = const {},
  Map<String, String> tagLookup = const {},
}) {
  final byParent = <String, Map<String, TopicAlbum>>{};
  for (final g in buildTopicSourceParentGroups(
    entries,
    autoAlbums: autoAlbums,
    scope: scope,
    dimensionsBySource: dimensionsBySource,
    tagLookup: tagLookup,
  )) {
    if (g.parent.isEmpty) continue;
    final map = byParent.putIfAbsent(g.parent, () => {});
    for (final a in g.albums) {
      map[a.id] = a;
    }
  }
  final groups = <({String parent, List<TopicAlbum> albums})>[
    for (final e in byParent.entries)
      if (e.value.isNotEmpty)
        (
          parent: e.key,
          albums: e.value.values.toList()..sort((a, b) => a.id.compareTo(b.id)),
        ),
  ];
  groups.sort((a, b) {
    final c = b.albums.length.compareTo(a.albums.length);
    return c != 0
        ? c
        : a.parent.toLowerCase().compareTo(b.parent.toLowerCase());
  });
  return groups;
}

/// One row of the tag-library picker: a canonical (parent) tag and
/// its deduplicated work count inside the current topic scope pool.
class TopicTagLibraryEntry {
  final String canonicalName;
  final int workCount;
  final bool isMappedParent;
  final List<String> memberAliases;
  final Map<String, int> memberCounts;

  const TopicTagLibraryEntry({
    required this.canonicalName,
    required this.workCount,
    this.isMappedParent = false,
    this.memberAliases = const [],
    this.memberCounts = const {},
  });
}

/// Aggregate canonical tag counts over the scoped pool. Raw tags come
/// from the same [rawTagsForWorkMembers] caliber as [buildTopicWorks],
/// so a work carrying two aliases of one parent counts once for the
/// parent while each alias keeps its own member count. Mapped parent
/// groups with zero works are retained at the tail for browsing.
List<TopicTagLibraryEntry> buildTopicTagLibrary(
  Iterable<TopicSourceEntry> entries, {
  required TopicScopeConfig scope,
  Map<String, String> aliasLookup = const {},
  Map<String, Map<String, String>> dimensionsBySource = const {},
  Map<String, String> tagLookup = const {},
  Map<String, List<String>> customTagsByKey = const {},
  List<({String canonicalName, List<String> members})> mappedGroups = const [],
}) {
  final excluded = scope.excludedTags.map((t) => t.trim()).toSet();
  final resolver = CanonicalTagResolver(tagLookup);
  final byWork = _groupParticipating(
    entries,
    scope: scope,
    aliasLookup: aliasLookup,
  );
  final workKeysByCanonical = <String, Set<String>>{};
  final memberWorkKeys = <String, Map<String, Set<String>>>{};
  // alias (lowercase) -> (parent, alias as stored in the group)
  final aliasParent = <String, (String, String)>{};
  for (final g in mappedGroups) {
    for (final m in g.members) {
      aliasParent[m.trim().toLowerCase()] = (g.canonicalName, m);
    }
  }
  byWork.forEach((workKey, members) {
    final rawTags = rawTagsForWorkMembers(
      members,
      scope: scope,
      dimensionsBySource: dimensionsBySource,
      customTagsByKey: customTagsByKey,
    );
    for (final raw in rawTags) {
      final canonical = resolver.resolve(raw);
      if (canonical.isEmpty || excluded.contains(canonical)) continue;
      workKeysByCanonical.putIfAbsent(canonical, () => {}).add(workKey);
      final sep = plainTagSeparatorIndex(raw.trim());
      final bare = sep > 0 ? raw.trim().substring(sep + 1).trim() : raw.trim();
      final hit =
          aliasParent[bare.toLowerCase()] ??
          aliasParent[raw.trim().toLowerCase()];
      if (hit != null && hit.$1 == canonical) {
        memberWorkKeys
            .putIfAbsent(canonical, () => {})
            .putIfAbsent(hit.$2, () => {})
            .add(workKey);
      }
    }
  });
  final mappedNames = {for (final g in mappedGroups) g.canonicalName};
  final aliasesByParent = {
    for (final g in mappedGroups) g.canonicalName: g.members,
  };
  final names = <String>{...workKeysByCanonical.keys, ...mappedNames};
  final result = [
    for (final name in names)
      if (!excluded.contains(name))
        TopicTagLibraryEntry(
          canonicalName: name,
          workCount: workKeysByCanonical[name]?.length ?? 0,
          isMappedParent: mappedNames.contains(name),
          memberAliases: aliasesByParent[name] ?? const [],
          memberCounts: {
            for (final e in (memberWorkKeys[name] ?? const {}).entries)
              e.key: e.value.length,
          },
        ),
  ];
  result.sort((a, b) {
    final c = b.workCount.compareTo(a.workCount);
    if (c != 0) return c;
    if (a.isMappedParent != b.isMappedParent) {
      return a.isMappedParent ? -1 : 1;
    }
    return a.canonicalName.toLowerCase().compareTo(
      b.canonicalName.toLowerCase(),
    );
  });
  return result;
}

/// Deduplicated work counts per canonical author, descending.
Map<String, int> buildTopicAuthorCounts(List<TopicWorkItem> works) {
  final counts = <String, int>{};
  for (final w in works) {
    final author = w.author?.trim();
    if (author == null || author.isEmpty) continue;
    counts[author] = (counts[author] ?? 0) + 1;
  }
  final entries = counts.entries.toList()
    ..sort((a, b) {
      final c = b.value.compareTo(a.value);
      return c != 0 ? c : a.key.toLowerCase().compareTo(b.key.toLowerCase());
    });
  return {for (final e in entries) e.key: e.value};
}

class CustomTopicDefinition {
  final String id;
  final String title;
  final CustomTopicMode mode;
  final List<String> includeTags;
  final List<String> includeAuthors;
  final List<String> keywords;
  final List<String> memberKeys;
  final TopicScopeConfig? scopeOverride;
  final bool tagMatchAll;
  final List<TopicParentSelector> parentSelectors;
  final List<TopicReadProgress> includeProgress;
  final String? timeWindow;
  final double? minRating;
  final bool? hasComments;

  /// Source keys (part before '@' in member/work keys); any match.
  final List<String> includeSources;

  /// Favorite groups: a local folder name or
  /// `network:<sourceKey>:<folderId>`; any match.
  final List<String> includeFavoriteGroups;

  /// Inclusive last-read history bounds (epoch ms); either may be
  /// set alone. Inverted bounds are normalized when matching.
  final int? historyFromMs;
  final int? historyToMs;

  /// Manually forced-in / forced-out work keys (rule mode).
  final List<String> extraMemberKeys;
  final List<String> excludedMemberKeys;

  const CustomTopicDefinition({
    required this.id,
    required this.title,
    this.mode = CustomTopicMode.curated,
    this.includeTags = const [],
    this.includeAuthors = const [],
    this.keywords = const [],
    this.memberKeys = const [],
    this.scopeOverride,
    this.tagMatchAll = false,
    this.parentSelectors = const [],
    this.includeProgress = const [],
    this.timeWindow,
    this.minRating,
    this.hasComments,
    this.includeSources = const [],
    this.includeFavoriteGroups = const [],
    this.historyFromMs,
    this.historyToMs,
    this.extraMemberKeys = const [],
    this.excludedMemberKeys = const [],
  });

  CustomTopicDefinition copyWith({
    String? title,
    CustomTopicMode? mode,
    List<String>? includeTags,
    List<String>? includeAuthors,
    List<String>? keywords,
    List<String>? memberKeys,
    bool? tagMatchAll,
    List<TopicParentSelector>? parentSelectors,
    List<TopicReadProgress>? includeProgress,
    String? timeWindow,
    bool clearTimeWindow = false,
    double? minRating,
    bool clearMinRating = false,
    bool? hasComments,
    bool clearHasComments = false,
    List<String>? includeSources,
    List<String>? includeFavoriteGroups,
    Object? historyFromMs = _topicScopeUnset,
    Object? historyToMs = _topicScopeUnset,
    List<String>? extraMemberKeys,
    List<String>? excludedMemberKeys,
  }) => CustomTopicDefinition(
    id: id,
    title: title ?? this.title,
    mode: mode ?? this.mode,
    includeTags: includeTags ?? this.includeTags,
    includeAuthors: includeAuthors ?? this.includeAuthors,
    keywords: keywords ?? this.keywords,
    memberKeys: memberKeys ?? this.memberKeys,
    scopeOverride: scopeOverride,
    tagMatchAll: tagMatchAll ?? this.tagMatchAll,
    parentSelectors: parentSelectors ?? this.parentSelectors,
    includeProgress: includeProgress ?? this.includeProgress,
    timeWindow: clearTimeWindow ? null : (timeWindow ?? this.timeWindow),
    minRating: clearMinRating
        ? null
        : ((minRating ?? this.minRating) == null ||
                  (minRating ?? this.minRating)! <= 0
              ? null
              : (minRating ?? this.minRating)),
    hasComments: clearHasComments ? null : (hasComments ?? this.hasComments),
    includeSources: includeSources ?? this.includeSources,
    includeFavoriteGroups: includeFavoriteGroups ?? this.includeFavoriteGroups,
    historyFromMs: identical(historyFromMs, _topicScopeUnset)
        ? this.historyFromMs
        : historyFromMs as int?,
    historyToMs: identical(historyToMs, _topicScopeUnset)
        ? this.historyToMs
        : historyToMs as int?,
    extraMemberKeys: extraMemberKeys ?? this.extraMemberKeys,
    excludedMemberKeys: excludedMemberKeys ?? this.excludedMemberKeys,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'mode': mode.name,
    'includeTags': includeTags,
    'includeAuthors': includeAuthors,
    'keywords': keywords,
    'memberKeys': memberKeys,
    'tagMatchAll': tagMatchAll,
    'parentSelectors': [for (final e in parentSelectors) e.toJson()],
    'includeProgress': [for (final e in includeProgress) e.name],
    if (timeWindow != null && timeWindow!.isNotEmpty) 'timeWindow': timeWindow,
    if (minRating != null && minRating! > 0) 'minRating': minRating,
    if (hasComments != null) 'hasComments': hasComments,
    if (includeSources.isNotEmpty) 'includeSources': includeSources,
    if (includeFavoriteGroups.isNotEmpty)
      'includeFavoriteGroups': includeFavoriteGroups,
    if (historyFromMs != null && historyFromMs! > 0)
      'historyFromMs': historyFromMs,
    if (historyToMs != null && historyToMs! > 0) 'historyToMs': historyToMs,
    if (extraMemberKeys.isNotEmpty) 'extraMemberKeys': extraMemberKeys,
    if (excludedMemberKeys.isNotEmpty) 'excludedMemberKeys': excludedMemberKeys,
    if (scopeOverride != null) 'scopeOverride': scopeOverride!.toJson(),
  };

  static CustomTopicDefinition? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}'.trim();
    final title = '${raw['title'] ?? ''}'.trim();
    if (id.isEmpty || title.isEmpty) return null;
    List<String> strings(dynamic v) => v is List
        ? [
            for (final e in v)
              if ('$e'.trim().isNotEmpty) '$e'.trim(),
          ]
        : const [];
    List<String> dedupStrings(dynamic v) {
      final seen = <String>{};
      return [
        for (final e in strings(v))
          if (seen.add(e)) e,
      ];
    }

    int? positiveMs(dynamic v) {
      final n = v is num ? v.toInt() : null;
      return n == null || n <= 0 ? null : n;
    }

    var historyFromMs = positiveMs(raw['historyFromMs']);
    var historyToMs = positiveMs(raw['historyToMs']);
    if (historyFromMs != null &&
        historyToMs != null &&
        historyFromMs > historyToMs) {
      final tmp = historyFromMs;
      historyFromMs = historyToMs;
      historyToMs = tmp;
    }
    return CustomTopicDefinition(
      id: id,
      title: title,
      mode: raw['mode'] == 'rule'
          ? CustomTopicMode.rule
          : CustomTopicMode.curated,
      includeTags: strings(raw['includeTags']),
      includeAuthors: strings(raw['includeAuthors']),
      keywords: strings(raw['keywords']),
      memberKeys: strings(raw['memberKeys']),
      scopeOverride: raw['scopeOverride'] is Map
          ? TopicScopeConfig.fromJson(raw['scopeOverride'])
          : null,
      tagMatchAll: raw['tagMatchAll'] == true,
      parentSelectors: TopicParentSelector.listFromJson(raw['parentSelectors']),
      includeProgress: [
        if (raw['includeProgress'] is List)
          for (final e in raw['includeProgress'] as List)
            for (final v in TopicReadProgress.values)
              if (v.name == '$e'.trim()) v,
      ],
      timeWindow: () {
        final v = '${raw['timeWindow'] ?? ''}'.trim();
        return v.isEmpty ? null : v;
      }(),
      minRating: () {
        final v = (raw['minRating'] as num?)?.toDouble();
        return v == null || v <= 0 ? null : v;
      }(),
      hasComments: raw['hasComments'] is bool
          ? raw['hasComments'] as bool
          : null,
      includeSources: dedupStrings(raw['includeSources']),
      includeFavoriteGroups: dedupStrings(raw['includeFavoriteGroups']),
      historyFromMs: historyFromMs,
      historyToMs: historyToMs,
      extraMemberKeys: dedupStrings(raw['extraMemberKeys']),
      excludedMemberKeys: dedupStrings(raw['excludedMemberKeys']),
    );
  }
}

TopicAlbum evaluateCustomTopic(
  CustomTopicDefinition def,
  List<TopicWorkItem> works, {
  Map<String, String> aliasLookup = const {},
  Map<String, String> tagLookup = const {},
  TopicScopeConfig scope = const TopicScopeConfig(),
  Map<String, Set<TopicParentSelector>> workParentSelectors = const {},
  Map<String, TopicWorkTimeStats> timeStatsByWorkKey = const {},
}) {
  final effectiveScope = def.scopeOverride ?? scope;
  List<TopicWorkItem> matched;
  if (def.mode == CustomTopicMode.curated) {
    final wantedWorks = <String>{
      for (final k in def.memberKeys) aliasLookup[k.trim()] ?? k.trim(),
    };
    matched = [
      for (final w in works)
        if (wantedWorks.contains(w.workKey) ||
            w.memberKeys.any(wantedWorks.contains))
          w,
    ];
  } else {
    final resolver = CanonicalTagResolver(tagLookup);
    final tags = def.includeTags.map(resolver.resolve).toSet();
    final authors = def.includeAuthors
        .map((a) => resolver.resolve(a).toLowerCase())
        .toSet();
    final keywords = def.keywords.map((k) => k.trim().toLowerCase()).toList();
    final timeWindow = def.timeWindow?.trim();
    bool timeMatches(TopicWorkItem w) {
      if (timeWindow == null || timeWindow.isEmpty) return true;
      final stats = timeStatsByWorkKey[w.workKey];
      if (stats == null) return false;
      if (timeWindow == 'recent-7d') return stats.last7dLastReadAtMs != null;
      if (timeWindow == 'last-week') return stats.lastWeekLastReadAtMs != null;
      if (timeWindow.startsWith('month-')) {
        return stats.monthLastReadAtMs.containsKey(
          timeWindow.substring('month-'.length),
        );
      }
      return false;
    }

    final includeSources = {
      for (final e in def.includeSources)
        if (e.trim().isNotEmpty) e.trim(),
    };
    final includeFavoriteGroups = {
      for (final e in def.includeFavoriteGroups)
        if (e.trim().isNotEmpty) e.trim(),
    };
    var historyLo = (def.historyFromMs != null && def.historyFromMs! > 0)
        ? def.historyFromMs
        : null;
    var historyHi = (def.historyToMs != null && def.historyToMs! > 0)
        ? def.historyToMs
        : null;
    if (historyLo != null && historyHi != null && historyLo > historyHi) {
      final tmp = historyLo;
      historyLo = historyHi;
      historyHi = tmp;
    }
    bool sourceMatches(TopicWorkItem w) {
      if (includeSources.isEmpty) return true;
      final keys = w.memberKeys.isEmpty ? [w.workKey] : w.memberKeys;
      return keys.any((k) {
        final sep = k.indexOf('@');
        final source = (sep >= 0 ? k.substring(0, sep) : k).trim();
        return includeSources.contains(source);
      });
    }

    bool historyMatches(TopicWorkItem w) {
      if (historyLo == null && historyHi == null) return true;
      final last = w.lastReadAtMs;
      if (last == null || last <= 0) return false;
      if (historyLo != null && last < historyLo) return false;
      if (historyHi != null && last > historyHi) return false;
      return true;
    }

    final extraKeys = {
      for (final e in def.extraMemberKeys)
        if (e.trim().isNotEmpty) aliasLookup[e.trim()] ?? e.trim(),
    };
    final excludedKeys = {
      for (final e in def.excludedMemberKeys)
        if (e.trim().isNotEmpty) aliasLookup[e.trim()] ?? e.trim(),
    };
    bool keyHit(TopicWorkItem w, Set<String> keys) =>
        keys.contains(w.workKey) || w.memberKeys.any(keys.contains);
    final hasRuleConditions =
        tags.isNotEmpty ||
        authors.isNotEmpty ||
        keywords.isNotEmpty ||
        def.parentSelectors.isNotEmpty ||
        def.includeProgress.isNotEmpty ||
        (def.minRating != null && def.minRating! > 0) ||
        def.hasComments != null ||
        includeSources.isNotEmpty ||
        includeFavoriteGroups.isNotEmpty ||
        historyLo != null ||
        historyHi != null ||
        (timeWindow != null && timeWindow.isNotEmpty);
    if (!hasRuleConditions) {
      // No rule conditions: only manually forced-in works (merged
      // below) belong; an all-empty definition stays empty.
      matched = const [];
    } else {
      matched = [
        for (final w in works)
          if ((def.parentSelectors.isEmpty ||
                  def.parentSelectors.any(
                    (sel) =>
                        (workParentSelectors[w.workKey]?.contains(sel) ??
                            false) ||
                        w.memberKeys.any(
                          (k) => workParentSelectors[k]?.contains(sel) ?? false,
                        ),
                  )) &&
              (tags.isEmpty ||
                  (def.tagMatchAll
                      ? tags.every(w.canonicalTags.contains)
                      : w.canonicalTags.any(tags.contains))) &&
              (authors.isEmpty ||
                  authors.contains(w.author?.trim().toLowerCase())) &&
              (keywords.isEmpty ||
                  keywords.any(
                    (k) =>
                        (w.title ?? '').toLowerCase().contains(k) ||
                        w.canonicalTags.any((t) => t.toLowerCase().contains(k)),
                  )) &&
              (def.includeProgress.isEmpty ||
                  def.includeProgress.contains(w.readProgress)) &&
              (def.minRating == null ||
                  def.minRating! <= 0 ||
                  (w.userRating != null && w.userRating! >= def.minRating!)) &&
              (def.hasComments == null ||
                  (def.hasComments!
                      ? w.commentCount > 0
                      : w.commentCount == 0)) &&
              sourceMatches(w) &&
              (includeFavoriteGroups.isEmpty ||
                  w.favoriteGroups.any(includeFavoriteGroups.contains)) &&
              historyMatches(w) &&
              timeMatches(w))
            w,
      ];
    }
    if (extraKeys.isNotEmpty || excludedKeys.isNotEmpty) {
      final seen = <String>{for (final w in matched) w.workKey};
      matched = [
        for (final w in matched)
          if (!keyHit(w, excludedKeys)) w,
        for (final w in works)
          if (keyHit(w, extraKeys) &&
              !keyHit(w, excludedKeys) &&
              seen.add(w.workKey))
            w,
      ];
    }
  }
  return _album(def.id, def.title, TopicKind.custom, matched, effectiveScope);
}

/// Anti-hallucination check: keep only keys that exist (directly or via
/// alias lookup); fabricated ids are dropped and reported.
({List<String> validKeys, List<String> droppedKeys}) validateTopicMemberKeys(
  Iterable<String> rawKeys,
  Set<String> knownKeys, {
  Map<String, String> aliasLookup = const {},
}) {
  final knownWorkKeys = <String>{
    for (final k in knownKeys) aliasLookup[k] ?? k,
  };
  final valid = <String>[];
  final dropped = <String>[];
  final seen = <String>{};
  for (final raw in rawKeys) {
    final key = raw.trim();
    if (key.isEmpty || !seen.add(key)) continue;
    final workKey = aliasLookup[key];
    if (knownKeys.contains(key) ||
        (workKey != null &&
            (knownKeys.contains(workKey) || knownWorkKeys.contains(workKey)))) {
      valid.add(key);
    } else {
      dropped.add(key);
    }
  }
  return (validKeys: valid, droppedKeys: dropped);
}

/// Portable AI-organizer settings carried in a topic envelope
/// (Stage 8-TopicImportLLM-1). Deliberately excludes provider
/// routing and every credential-shaped field: importing a shared
/// package can never redirect requests or leak local secrets.
class TopicAiPortableConfig {
  final String customSystemPrompt;
  final String memoryText;
  final int maxItems;

  const TopicAiPortableConfig({
    this.customSystemPrompt = '',
    this.memoryText = '',
    this.maxItems = 80,
  });

  bool get isEmpty =>
      customSystemPrompt.trim().isEmpty &&
      memoryText.trim().isEmpty &&
      maxItems == 80;

  Map<String, dynamic> toJson() => {
    'customSystemPrompt': customSystemPrompt,
    'memoryText': memoryText,
    'maxItems': maxItems.clamp(10, 200),
  };

  static TopicAiPortableConfig? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final mi = raw['maxItems'];
    final out = TopicAiPortableConfig(
      customSystemPrompt: raw['customSystemPrompt'] is String
          ? raw['customSystemPrompt'] as String
          : '',
      memoryText: raw['memoryText'] is String
          ? raw['memoryText'] as String
          : '',
      maxItems: mi is num ? mi.toInt().clamp(10, 200) : 80,
    );
    return out.isEmpty ? null : out;
  }

  @override
  bool operator ==(Object other) =>
      other is TopicAiPortableConfig &&
      customSystemPrompt == other.customSystemPrompt &&
      memoryText == other.memoryText &&
      maxItems == other.maxItems;

  @override
  int get hashCode => Object.hash(customSystemPrompt, memoryText, maxItems);
}

class TopicImportResult {
  final List<CustomTopicDefinition> topics;
  final List<ComicAliasGroup> aliases;
  final int validMemberCount;
  final int droppedMemberCount;
  final String? errorMessage;

  /// Optional global settings/styles from a newer envelope;
  /// null for legacy packages (never auto-applied by parsing).
  final TopicScopeConfig? scope;

  /// Optional portable AI prompt/memory; null for legacy packages.
  final TopicAiPortableConfig? aiConfig;

  const TopicImportResult({
    this.topics = const [],
    this.aliases = const [],
    this.validMemberCount = 0,
    this.droppedMemberCount = 0,
    this.errorMessage,
    this.scope,
    this.aiConfig,
  });

  bool get hasScope => scope != null;
  bool get hasAiConfig => aiConfig != null && !aiConfig!.isEmpty;
}

String exportTopicsEnvelopeJson({
  required List<CustomTopicDefinition> topics,
  List<ComicAliasGroup> aliases = const [],
  int? exportedAtMs,
  TopicScopeConfig? scope,
  TopicAiPortableConfig? aiConfig,
}) {
  return jsonEncode({
    'version': 1,
    'exportedAtMs': exportedAtMs ?? DateTime.now().millisecondsSinceEpoch,
    'topics': [for (final t in topics) t.toJson()],
    'aliases': comicAliasGroupsToJson(aliases),
    // Purely additive optional keys: older builds ignore them and
    // older packages (without them) still import unchanged.
    if (scope != null) 'scope': scope.toJson(),
    if (aiConfig != null && !aiConfig.isEmpty) 'ai': aiConfig.toJson(),
  });
}

/// Parse a versioned envelope. Malformed input never throws; curated
/// member keys are validated against [knownComicKeys] when provided
/// (hallucinated ids dropped and counted).
TopicImportResult importTopicsEnvelopeJson(
  String rawJson, {
  Set<String>? knownComicKeys,
}) {
  dynamic decoded;
  try {
    decoded = jsonDecode(rawJson);
  } catch (_) {
    return const TopicImportResult(errorMessage: 'invalid JSON');
  }
  if (decoded is! Map) {
    return const TopicImportResult(errorMessage: 'envelope must be an object');
  }
  final version = (decoded['version'] as num?)?.toInt();
  if (version != 1) {
    return TopicImportResult(
      errorMessage: 'unsupported version: ${decoded['version']}',
    );
  }
  final aliases = parseComicAliasGroups(decoded['aliases']);
  final aliasLookup = buildComicAliasLookup(aliases);
  final topicsRaw = decoded['topics'];
  if (topicsRaw is! List) {
    return const TopicImportResult(errorMessage: 'topics must be a list');
  }
  var validCount = 0;
  var droppedCount = 0;
  final topics = <CustomTopicDefinition>[];
  for (final raw in topicsRaw) {
    final def = CustomTopicDefinition.fromJson(raw);
    if (def == null) continue;
    if (knownComicKeys != null &&
        def.mode == CustomTopicMode.curated &&
        def.memberKeys.isNotEmpty) {
      final checked = validateTopicMemberKeys(
        def.memberKeys,
        knownComicKeys,
        aliasLookup: aliasLookup,
      );
      validCount += checked.validKeys.length;
      droppedCount += checked.droppedKeys.length;
      topics.add(def.copyWith(memberKeys: checked.validKeys));
    } else {
      validCount += def.memberKeys.length;
      topics.add(def);
    }
  }
  return TopicImportResult(
    topics: topics,
    aliases: aliases,
    validMemberCount: validCount,
    droppedMemberCount: droppedCount,
    // Scope parsing is total: unknown enums fall back to defaults,
    // section styles are sanitized and album overrides pruned
    // inside TopicScopeConfig.fromJson.
    scope: decoded['scope'] is Map
        ? TopicScopeConfig.fromJson(decoded['scope'])
        : null,
    aiConfig: TopicAiPortableConfig.fromJson(decoded['ai']),
  );
}
