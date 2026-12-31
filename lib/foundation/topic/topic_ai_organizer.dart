/// Pure-Dart AI topic/favorite organizer (Stage 7B-AI): compact prompt
/// construction and anti-hallucination response parsing. Zero UI or
/// network dependencies; works are referenced by 1-based indices only,
/// so no ids, paths, or long descriptions ever leave the device.
library;

import 'dart:convert';

import 'package:venera/foundation/topic/comic_alias_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';

/// Independent AI-organizer configuration (Stage 7B-AI-2). Never
/// holds credentials; providerId only references secure storage.
class TopicAiConfig {
  final String? providerId;
  final double? temperature;
  final int? maxTokens;
  final int maxItems;
  final String customSystemPrompt;
  final String memoryText;

  const TopicAiConfig({
    this.providerId,
    this.temperature,
    this.maxTokens,
    this.maxItems = 80,
    this.customSystemPrompt = '',
    this.memoryText = '',
  });

  TopicAiConfig copyWith({
    String? providerId,
    bool clearProviderId = false,
    double? temperature,
    bool clearTemperature = false,
    int? maxTokens,
    bool clearMaxTokens = false,
    int? maxItems,
    String? customSystemPrompt,
    String? memoryText,
  }) => TopicAiConfig(
    providerId: clearProviderId ? null : (providerId ?? this.providerId),
    temperature: clearTemperature
        ? null
        : (temperature ?? this.temperature)?.clamp(0.0, 2.0).toDouble(),
    maxTokens: clearMaxTokens
        ? null
        : (maxTokens ?? this.maxTokens)?.clamp(256, 32768).toInt(),
    maxItems: (maxItems ?? this.maxItems).clamp(10, 200).toInt(),
    customSystemPrompt: customSystemPrompt ?? this.customSystemPrompt,
    memoryText: memoryText ?? this.memoryText,
  );

  Map<String, dynamic> buildExtraParameters() => {
    if (temperature != null) 'temperature': temperature,
    if (maxTokens != null) 'max_tokens': maxTokens,
  };

  Map<String, dynamic> toJson() => {
    if (providerId != null) 'providerId': providerId,
    if (temperature != null) 'temperature': temperature,
    if (maxTokens != null) 'maxTokens': maxTokens,
    'maxItems': maxItems,
    'customSystemPrompt': customSystemPrompt,
    'memoryText': memoryText,
  };

  factory TopicAiConfig.fromJson(dynamic raw) {
    if (raw is! Map) return const TopicAiConfig();
    double? temp;
    final t = raw['temperature'];
    if (t is num) temp = t.toDouble().clamp(0.0, 2.0).toDouble();
    int? tokens;
    final mt = raw['maxTokens'];
    if (mt is num) tokens = mt.toInt().clamp(256, 32768).toInt();
    final mi = raw['maxItems'];
    final pid = raw['providerId'];
    return TopicAiConfig(
      providerId: pid is String && pid.trim().isNotEmpty ? pid.trim() : null,
      temperature: temp,
      maxTokens: tokens,
      maxItems: mi is num ? mi.toInt().clamp(10, 200).toInt() : 80,
      customSystemPrompt: raw['customSystemPrompt'] is String
          ? raw['customSystemPrompt'] as String
          : '',
      memoryText: raw['memoryText'] is String
          ? raw['memoryText'] as String
          : '',
    );
  }
}

/// Whitelisted UI/component patch an LLM may suggest
/// (Stage 8-TopicImportLLM-1). Only presentation fields exist on
/// this type, so data-domain keys in a model reply (exclusions,
/// source overrides, pins, snapshot toggles) cannot even be
/// represented, let alone applied.
class TopicAiScopePatch {
  final TopicDiscoverMode? discoverMode;
  final TopicSmartViewMode? smartViewMode;
  final TopicHubCardStyle? hubCardStyle;
  final TopicHubCardSize? hubCardSize;
  final TopicHubGroupingMode? hubGroupingMode;
  final Map<String, TopicHubGroupingMode>? hubGroupingModeByNav;
  final Map<String, TopicHubCardStyle>? sectionStyleById;
  final TopicAlbumHeaderStyle? albumHeaderStyle;
  final TopicAlbumStatsStyle? albumStatsStyle;
  final bool? albumShowHeaderBanner;
  final bool? albumShowStatsPanel;
  final TopicStatsPanelPlacement? albumStatsPanelPlacement;
  final bool? albumDenoiseShallowProgress;
  final bool? showTranslatedTags;

  const TopicAiScopePatch({
    this.discoverMode,
    this.smartViewMode,
    this.hubCardStyle,
    this.hubCardSize,
    this.hubGroupingMode,
    this.hubGroupingModeByNav,
    this.sectionStyleById,
    this.albumHeaderStyle,
    this.albumStatsStyle,
    this.albumShowHeaderBanner,
    this.albumShowStatsPanel,
    this.albumStatsPanelPlacement,
    this.albumDenoiseShallowProgress,
    this.showTranslatedTags,
  });

  bool get isEmpty =>
      discoverMode == null &&
      smartViewMode == null &&
      hubCardStyle == null &&
      hubCardSize == null &&
      hubGroupingMode == null &&
      (hubGroupingModeByNav == null || hubGroupingModeByNav!.isEmpty) &&
      (sectionStyleById == null || sectionStyleById!.isEmpty) &&
      albumHeaderStyle == null &&
      albumStatsStyle == null &&
      albumShowHeaderBanner == null &&
      albumShowStatsPanel == null &&
      albumStatsPanelPlacement == null &&
      albumDenoiseShallowProgress == null &&
      showTranslatedTags == null;

  static TopicAiScopePatch? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    T? parse<T extends Enum>(List<T> values, dynamic v) {
      for (final e in values) {
        if (e.name == v) return e;
      }
      return null;
    }

    bool? parseBool(dynamic v) => v is bool ? v : null;
    Map<String, TopicHubGroupingMode>? groupingMap(dynamic v) {
      if (v is! Map) return null;
      final out = <String, TopicHubGroupingMode>{
        for (final e in v.entries)
          if ('${e.key}'.trim().isNotEmpty &&
              parse(TopicHubGroupingMode.values, e.value) != null)
            '${e.key}'.trim(): parse(TopicHubGroupingMode.values, e.value)!,
      };
      return out.isEmpty ? null : out;
    }

    Map<String, TopicHubCardStyle>? sectionMap(dynamic v) {
      if (v is! Map) return null;
      final out = <String, TopicHubCardStyle>{
        for (final e in v.entries)
          if ('${e.key}'.trim().isNotEmpty &&
              parse(TopicHubCardStyle.values, e.value) != null)
            '${e.key}'.trim(): sanitizeHubCardStyle(
              parse(TopicHubCardStyle.values, e.value)!,
            ),
      };
      return out.isEmpty ? null : out;
    }

    final style = parse(TopicHubCardStyle.values, raw['hubCardStyle']);
    final out = TopicAiScopePatch(
      discoverMode: parse(TopicDiscoverMode.values, raw['discoverMode']),
      smartViewMode: parse(TopicSmartViewMode.values, raw['smartViewMode']),
      hubCardStyle: style == null ? null : sanitizeHubCardStyle(style),
      hubCardSize: parse(TopicHubCardSize.values, raw['hubCardSize']),
      hubGroupingMode: parse(
        TopicHubGroupingMode.values,
        raw['hubGroupingMode'],
      ),
      hubGroupingModeByNav: groupingMap(raw['hubGroupingModeByNav']),
      sectionStyleById: sectionMap(raw['sectionStyleById']),
      albumHeaderStyle: parse(
        TopicAlbumHeaderStyle.values,
        raw['albumHeaderStyle'],
      ),
      albumStatsStyle: parse(
        TopicAlbumStatsStyle.values,
        raw['albumStatsStyle'],
      ),
      albumShowHeaderBanner: parseBool(raw['albumShowHeaderBanner']),
      albumShowStatsPanel: parseBool(raw['albumShowStatsPanel']),
      albumStatsPanelPlacement: parse(
        TopicStatsPanelPlacement.values,
        raw['albumStatsPanelPlacement'],
      ),
      albumDenoiseShallowProgress: parseBool(
        raw['albumDenoiseShallowProgress'],
      ),
      showTranslatedTags: parseBool(raw['showTranslatedTags']),
    );
    return out.isEmpty ? null : out;
  }

  Map<String, dynamic> toJson() => {
    if (discoverMode != null) 'discoverMode': discoverMode!.name,
    if (smartViewMode != null) 'smartViewMode': smartViewMode!.name,
    if (hubCardStyle != null)
      'hubCardStyle': sanitizeHubCardStyle(hubCardStyle!).name,
    if (hubCardSize != null) 'hubCardSize': hubCardSize!.name,
    if (hubGroupingMode != null) 'hubGroupingMode': hubGroupingMode!.name,
    if (hubGroupingModeByNav != null && hubGroupingModeByNav!.isNotEmpty)
      'hubGroupingModeByNav': {
        for (final e in hubGroupingModeByNav!.entries) e.key: e.value.name,
      },
    if (sectionStyleById != null && sectionStyleById!.isNotEmpty)
      'sectionStyleById': {
        for (final e in sectionStyleById!.entries)
          e.key: sanitizeHubCardStyle(e.value).name,
      },
    if (albumHeaderStyle != null) 'albumHeaderStyle': albumHeaderStyle!.name,
    if (albumStatsStyle != null) 'albumStatsStyle': albumStatsStyle!.name,
    if (albumShowHeaderBanner != null)
      'albumShowHeaderBanner': albumShowHeaderBanner,
    if (albumShowStatsPanel != null) 'albumShowStatsPanel': albumShowStatsPanel,
    if (albumStatsPanelPlacement != null)
      'albumStatsPanelPlacement': albumStatsPanelPlacement!.name,
    if (albumDenoiseShallowProgress != null)
      'albumDenoiseShallowProgress': albumDenoiseShallowProgress,
    if (showTranslatedTags != null) 'showTranslatedTags': showTranslatedTags,
  };

  /// Merge onto [base]; every non-whitelisted field is preserved
  /// verbatim by construction (copyWith only names patch fields).
  TopicScopeConfig applyTo(TopicScopeConfig base) => base.copyWith(
    discoverMode: discoverMode,
    smartViewMode: smartViewMode,
    hubCardStyle: hubCardStyle,
    hubCardSize: hubCardSize,
    hubGroupingMode: hubGroupingMode,
    hubGroupingModeByNav: hubGroupingModeByNav == null
        ? null
        : {...base.hubGroupingModeByNav, ...hubGroupingModeByNav!},
    sectionStyleById: sectionStyleById == null
        ? null
        : {...base.sectionStyleById, ...sectionStyleById!},
    albumHeaderStyle: albumHeaderStyle,
    albumStatsStyle: albumStatsStyle,
    albumShowHeaderBanner: albumShowHeaderBanner,
    albumShowStatsPanel: albumShowStatsPanel,
    albumStatsPanelPlacement: albumStatsPanelPlacement,
    albumDenoiseShallowProgress: albumDenoiseShallowProgress,
    showTranslatedTags: showTranslatedTags,
  );

  List<String> describeChanges() => [
    if (discoverMode != null) 'discoverMode: ${discoverMode!.name}',
    if (smartViewMode != null) 'smartViewMode: ${smartViewMode!.name}',
    if (hubCardStyle != null)
      'hubCardStyle: ${sanitizeHubCardStyle(hubCardStyle!).name}',
    if (hubCardSize != null) 'hubCardSize: ${hubCardSize!.name}',
    if (hubGroupingMode != null) 'hubGroupingMode: ${hubGroupingMode!.name}',
    if (hubGroupingModeByNav != null)
      for (final e in hubGroupingModeByNav!.entries)
        'hubGroupingModeByNav.${e.key}: ${e.value.name}',
    if (sectionStyleById != null)
      for (final e in sectionStyleById!.entries)
        'sectionStyleById.${e.key}: ${sanitizeHubCardStyle(e.value).name}',
    if (albumHeaderStyle != null) 'albumHeaderStyle: ${albumHeaderStyle!.name}',
    if (albumStatsStyle != null) 'albumStatsStyle: ${albumStatsStyle!.name}',
    if (albumShowHeaderBanner != null)
      'albumShowHeaderBanner: $albumShowHeaderBanner',
    if (albumShowStatsPanel != null)
      'albumShowStatsPanel: $albumShowStatsPanel',
    if (albumStatsPanelPlacement != null)
      'albumStatsPanelPlacement: ${albumStatsPanelPlacement!.name}',
    if (albumDenoiseShallowProgress != null)
      'albumDenoiseShallowProgress: $albumDenoiseShallowProgress',
    if (showTranslatedTags != null) 'showTranslatedTags: $showTranslatedTags',
  ];
}

class TopicAiDraftGroup {
  final String title;
  final List<TopicWorkItem> works;
  final List<String> memberKeys;
  bool selected;

  /// Curated (indices) by default for legacy replies; rule drafts
  /// carry validated rule dimensions instead of member keys.
  final CustomTopicMode mode;
  final List<String> includeTags;
  final List<String> includeAuthors;
  final List<String> keywords;
  final bool tagMatchAll;
  final List<TopicParentSelector> parentSelectors;
  final List<TopicReadProgress> includeProgress;
  final String? timeWindow;
  final double? minRating;
  final bool? hasComments;

  /// Optional per-topic presentation override suggested by the
  /// model; applied only when the user saves the draft.
  final TopicAlbumViewOverride? viewOverride;

  TopicAiDraftGroup({
    required this.title,
    required this.works,
    required this.memberKeys,
    this.selected = true,
    this.mode = CustomTopicMode.curated,
    this.includeTags = const [],
    this.includeAuthors = const [],
    this.keywords = const [],
    this.tagMatchAll = false,
    this.parentSelectors = const [],
    this.includeProgress = const [],
    this.timeWindow,
    this.minRating,
    this.hasComments,
    this.viewOverride,
  });

  bool get isRule => mode == CustomTopicMode.rule;

  CustomTopicDefinition toCustomTopic({String? id}) => CustomTopicDefinition(
    id: id ?? 'custom:ai:${DateTime.now().millisecondsSinceEpoch}:$title',
    title: title,
    mode: mode,
    includeTags: includeTags,
    includeAuthors: includeAuthors,
    keywords: keywords,
    memberKeys: isRule ? const [] : memberKeys,
    tagMatchAll: tagMatchAll,
    parentSelectors: parentSelectors,
    includeProgress: includeProgress,
    timeWindow: timeWindow,
    minRating: minRating,
    hasComments: hasComments,
  );
}

class TopicAiDraftResult {
  final List<TopicAiDraftGroup> groups;
  final int validMemberCount;
  final int droppedIndexCount;
  final String? errorMessage;

  /// Optional whitelisted UI/style suggestion; never auto-applied.
  final TopicAiScopePatch? scopePatch;

  const TopicAiDraftResult({
    this.groups = const [],
    this.validMemberCount = 0,
    this.droppedIndexCount = 0,
    this.errorMessage,
    this.scopePatch,
  });

  String toExportJson({
    List<ComicAliasGroup> aliases = const [],
    TopicAiScopePatch? scopePatch,
  }) {
    final patch = scopePatch ?? this.scopePatch;
    var n = 0;
    return jsonEncode({
      'version': 1,
      'exportedAtMs': DateTime.now().millisecondsSinceEpoch,
      'topics': [
        for (final g in groups)
          if (g.selected)
            {
              ...g
                  .toCustomTopic(
                    id: 'custom:ai:${DateTime.now().millisecondsSinceEpoch}:${n++}',
                  )
                  .toJson(),
              if (g.viewOverride != null)
                'viewOverride': g.viewOverride!.toJson(),
            },
      ],
      'aliases': comicAliasGroupsToJson(aliases),
      if (patch != null && !patch.isEmpty) 'scopePatch': patch.toJson(),
    });
  }
}

String _primaryKey(TopicWorkItem w) =>
    w.memberKeys.isEmpty ? w.workKey : w.memberKeys.first;

/// Build a compact numbered catalog prompt. At most [maxItems]
/// (clamped 10..200, default 80) works are included.
({String systemPrompt, String userPrompt, Map<int, TopicWorkItem> indexMap})
buildAiOrganizerPrompt({
  required List<TopicWorkItem> works,
  int maxItems = 80,
  String? userGoal,
  String? customSystemPrompt,
  String? memoryText,
  TopicScopeConfig? currentScope,
  int? nowMs,
}) {
  final limit = maxItems.clamp(10, 200);
  final included = works.take(limit).toList();
  final indexMap = <int, TopicWorkItem>{
    for (var i = 0; i < included.length; i++) i + 1: included[i],
  };
  String sourceOf(TopicWorkItem w) {
    final key = w.memberKeys.isEmpty ? w.workKey : w.memberKeys.first;
    final at = key.indexOf('@');
    return at > 0 ? key.substring(0, at) : '';
  }

  final items = [
    for (var i = 0; i < included.length; i++)
      <String, Object?>{
        'idx': i + 1,
        'title': (included[i].title ?? '').trim(),
        if ((included[i].author ?? '').trim().isNotEmpty)
          'author': included[i].author!.trim(),
        'tags': included[i].canonicalTags.take(5).toList(),
        'inFavorite': included[i].inFavorite,
        'readMinutes': included[i].totalReadSeconds ~/ 60,
        // Compact non-default signals only (no fabricated fields).
        if (sourceOf(included[i]).isNotEmpty) 'source': sourceOf(included[i]),
        if (included[i].readProgress != TopicReadProgress.unread)
          'progress': included[i].readProgress.name,
        if (included[i].userRating != null) 'rating': included[i].userRating,
        if (included[i].commentCount > 0) 'comments': included[i].commentCount,
        if (nowMs != null && included[i].lastReadAtMs != null)
          'lastReadDaysAgo': ((nowMs - included[i].lastReadAtMs!) ~/ 86400000)
              .clamp(0, 36500),
      },
  ];
  final goal = userGoal?.trim();
  final extra = customSystemPrompt?.trim();
  final memory = memoryText?.trim();
  final scopeSnapshot = currentScope == null
      ? ''
      : '\nCurrent UI/style snapshot: ${jsonEncode({'discoverMode': currentScope.discoverMode.name, 'smartViewMode': currentScope.smartViewMode.name, 'hubCardStyle': sanitizeHubCardStyle(currentScope.hubCardStyle).name, 'hubCardSize': currentScope.hubCardSize.name, 'hubGroupingMode': currentScope.hubGroupingMode.name, 'albumHeaderStyle': currentScope.albumHeaderStyle.name, 'albumStatsStyle': currentScope.albumStatsStyle.name, 'albumShowHeaderBanner': currentScope.albumShowHeaderBanner, 'albumShowStatsPanel': currentScope.albumShowStatsPanel, 'albumDenoiseShallowProgress': currentScope.albumDenoiseShallowProgress, 'showTranslatedTags': currentScope.showTranslatedTags})}';
  final systemPrompt =
      'You organize a personal comic library into topic groups. '
      'Reply with STRICT JSON only, no commentary, in exactly this shape: '
      '{"topics": [{"title": "...", "indices": [1, 3, 5]}]}. '
      'Use only the provided idx numbers; never invent indices. '
      'Each idx may appear in at most one group. '
      'A topic may instead be a rule topic: {"title": "...", '
      '"mode": "rule", "includeTags": ["..."], "tagMatchAll": true, '
      '"includeAuthors": ["..."], "keywords": ["..."], '
      '"includeProgress": ["reading"], "timeWindow": "recent-7d", '
      '"minRating": 4, "hasComments": true} using only tags/authors '
      'present in the catalog; timeWindow is recent-7d, last-week, '
      'or month-YYYY-MM. A topic may carry an optional '
      '"viewOverride" object (style/size/metaMode/groupBy/sort/'
      'showCoverBadges/showHeaderBanner/showStatsPanel/'
      'statsPanelPlacement/headerStyle/statsStyle/'
      'denoiseShallowProgress). You may also add a top-level '
      '"scopePatch" object to suggest component/style changes, '
      'limited to discoverMode, smartViewMode, hubCardStyle, '
      'hubCardSize, hubGroupingMode, hubGroupingModeByNav, '
      'sectionStyleById, albumHeaderStyle, albumStatsStyle, '
      'albumShowHeaderBanner, albumShowStatsPanel, '
      'albumStatsPanelPlacement, albumDenoiseShallowProgress, '
      'showTranslatedTags; any other key is discarded.'
      '$scopeSnapshot'
      '${extra != null && extra.isNotEmpty ? '\n\nAdditional instructions:\n$extra' : ''}';
  final userPrompt =
      '${goal != null && goal.isNotEmpty ? 'Goal: $goal\n' : ''}'
      '${memory != null && memory.isNotEmpty ? 'User preferences / memory:\n$memory\n' : ''}'
      'Group the following ${items.length} comics into meaningful topics '
      'by genre, theme, art style, or author:\n${jsonEncode(items)}';
  return (
    systemPrompt: systemPrompt,
    userPrompt: userPrompt,
    indexMap: indexMap,
  );
}

/// Parse a model reply into draft groups. Markdown code fences are
/// stripped, the JSON object is located, and every index is validated
/// against [indexMap]: out-of-range, non-integer, and duplicate
/// indices are dropped and counted. Malformed input never throws.
TopicAiDraftResult parseAiOrganizerResponse(
  String rawText,
  Map<int, TopicWorkItem> indexMap,
) {
  var text = rawText.trim();
  final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(text);
  if (fence != null) text = fence.group(1)!.trim();
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start < 0 || end <= start) {
    return const TopicAiDraftResult(errorMessage: 'no JSON object found');
  }
  dynamic decoded;
  try {
    decoded = jsonDecode(text.substring(start, end + 1));
  } catch (_) {
    return const TopicAiDraftResult(errorMessage: 'invalid JSON');
  }
  if (decoded is! Map || decoded['topics'] is! List) {
    return const TopicAiDraftResult(errorMessage: 'missing topics list');
  }
  List<String> strings(dynamic v) => v is List
      ? [
          for (final e in v)
            if ('$e'.trim().isNotEmpty) '$e'.trim(),
        ]
      : const [];
  String? validTimeWindow(dynamic v) {
    final w = '${v ?? ''}'.trim();
    if (w == 'recent-7d' || w == 'last-week') return w;
    if (RegExp(r'^month-\d{4}-(0[1-9]|1[0-2])$').hasMatch(w)) return w;
    return null;
  }

  final groups = <TopicAiDraftGroup>[];
  final usedIndices = <int>{};
  var valid = 0;
  var dropped = 0;
  for (final rawGroup in decoded['topics'] as List) {
    if (rawGroup is! Map) continue;
    final title = '${rawGroup['title'] ?? ''}'.trim();
    if (title.isEmpty) continue;
    final viewOverride = TopicAlbumViewOverride.fromJson(
      rawGroup['viewOverride'],
    );
    final includeTags = strings(rawGroup['includeTags']);
    final includeAuthors = strings(rawGroup['includeAuthors']);
    final keywords = strings(rawGroup['keywords']);
    final parentSelectors = TopicParentSelector.listFromJson(
      rawGroup['parentSelectors'],
    );
    final includeProgress = <TopicReadProgress>[
      if (rawGroup['includeProgress'] is List)
        for (final e in rawGroup['includeProgress'] as List)
          for (final v in TopicReadProgress.values)
            if (v.name == '$e'.trim()) v,
    ];
    final timeWindow = validTimeWindow(rawGroup['timeWindow']);
    final rawRating = rawGroup['minRating'];
    final minRating = rawRating is num && rawRating > 0
        ? rawRating.toDouble().clamp(1.0, 5.0).toDouble()
        : null;
    final hasComments = rawGroup['hasComments'] is bool
        ? rawGroup['hasComments'] as bool
        : null;
    final hasRuleCondition =
        includeTags.isNotEmpty ||
        includeAuthors.isNotEmpty ||
        keywords.isNotEmpty ||
        parentSelectors.isNotEmpty ||
        includeProgress.isNotEmpty ||
        timeWindow != null ||
        minRating != null ||
        hasComments != null;
    final rawIndices = rawGroup['indices'];
    final wantsRule =
        rawGroup['mode'] == 'rule' || (rawIndices is! List && hasRuleCondition);
    if (wantsRule) {
      if (!hasRuleCondition) continue;
      groups.add(
        TopicAiDraftGroup(
          title: title,
          works: const [],
          memberKeys: const [],
          mode: CustomTopicMode.rule,
          includeTags: includeTags,
          includeAuthors: includeAuthors,
          keywords: keywords,
          tagMatchAll: rawGroup['tagMatchAll'] == true,
          parentSelectors: parentSelectors,
          includeProgress: includeProgress,
          timeWindow: timeWindow,
          minRating: minRating,
          hasComments: hasComments,
          viewOverride: viewOverride,
        ),
      );
      continue;
    }
    if (rawIndices is! List) continue;
    final groupWorks = <TopicWorkItem>[];
    final memberKeys = <String>[];
    for (final rawIndex in rawIndices) {
      final idx = rawIndex is int
          ? rawIndex
          : (rawIndex is num && rawIndex == rawIndex.roundToDouble()
                ? rawIndex.toInt()
                : null);
      if (idx == null ||
          !indexMap.containsKey(idx) ||
          usedIndices.contains(idx)) {
        dropped++;
        continue;
      }
      usedIndices.add(idx);
      final work = indexMap[idx]!;
      groupWorks.add(work);
      memberKeys.add(_primaryKey(work));
      valid++;
    }
    if (groupWorks.isEmpty) continue;
    groups.add(
      TopicAiDraftGroup(
        title: title,
        works: groupWorks,
        memberKeys: memberKeys,
        viewOverride: viewOverride,
      ),
    );
  }
  return TopicAiDraftResult(
    groups: groups,
    validMemberCount: valid,
    droppedIndexCount: dropped,
    errorMessage: groups.isEmpty ? 'no valid groups' : null,
    scopePatch: TopicAiScopePatch.fromJson(decoded['scopePatch']),
  );
}

/// Plan-shaped alias (Stage 8-TopicImportLLM-1): same parser,
/// result carries groups plus the optional whitelisted
/// [TopicAiDraftResult.scopePatch].
TopicAiDraftResult parseAiOrganizerPlan(
  String rawText,
  Map<int, TopicWorkItem> indexMap,
) => parseAiOrganizerResponse(rawText, indexMap);
