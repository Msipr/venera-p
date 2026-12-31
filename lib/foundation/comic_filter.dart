import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/tag_matcher.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/utils/opencc.dart';
import 'package:venera/utils/tags_translation.dart';
import 'package:venera/utils/translations.dart';

/// Pure function to evaluate tag observation for a list of comics from a page.
/// - Returns `true` if at least one comic has non-empty tags (observed as having tags).
/// - Returns `false` if there are at least [minThreshold] (5) comics and ALL have no tags/empty tags (observed as no tags).
/// - Returns `null` if there are fewer than [minThreshold] comics and none have tags (insufficient sample size).
bool? evaluatePageTagObservation(List<Comic> pageComics, {int minThreshold = 5}) {
  if (pageComics.isEmpty) return null;

  bool hasAnyTag = false;
  for (final comic in pageComics) {
    final tags = comic.tags;
    if (tags != null && tags.isNotEmpty) {
      hasAnyTag = true;
      break;
    }
  }

  if (hasAnyTag) {
    return true;
  }

  if (pageComics.length >= minThreshold) {
    return false;
  }

  return null;
}

/// Pure function counting enabled tag rules applicable to a given [sourceKey] and [context].
/// If [mode] is specified, filters by rule mode (exclude or include).
int countApplicableTagRules(
  List<ComicFilterRule> rules, {
  required String sourceKey,
  required FilterContext context,
  FilterMode? mode,
}) {
  int count = 0;
  for (final rule in rules) {
    if (!rule.enabled) continue;
    if (rule.type != FilterRuleType.tag) continue;
    if (mode != null && rule.mode != mode) continue;

    final sKey = rule.sourceKey;
    if (sKey != null && sKey.isNotEmpty && sKey != sourceKey) continue;

    final ctxs = rule.contexts;
    if (ctxs != null && !ctxs.contains(context.name)) continue;

    count++;
  }
  return count;
}

/// Pure function returning list of context names observed as tagless (hasTags == false) for a given [sourceKey].
List<String> getObservedNoTagContexts(
  Map<String, Map<String, bool>> observations,
  String sourceKey, {
  List<String>? targetContexts,
}) {
  final ctxMap = observations[sourceKey];
  if (ctxMap == null) return [];

  final result = <String>[];
  final contextsToCheck = targetContexts ?? FilterContext.values.map((e) => e.name).toList();

  for (final ctxName in contextsToCheck) {
    if (ctxMap[ctxName] == false) {
      result.add(ctxName);
    }
  }
  return result;
}

/// Sources whose comic lists include tag namespaces in "namespace:tag" format.
/// Sources not in this set produce plain tag names without namespaces in lists.
const Set<String> listTagsHaveNamespace = {'ehentai'};

/// Determines the default namespace for a tag rule based on the source key and raw namespace.
/// Returns null (plain tag name) unless sourceKey is in [listTagsHaveNamespace] and rawNamespace is non-empty.
String? resolveDefaultNamespace(String? sourceKey, String? rawNamespace) {
  if (rawNamespace == null || rawNamespace.trim().isEmpty) {
    return null;
  }
  if (sourceKey != null && listTagsHaveNamespace.contains(sourceKey)) {
    return rawNamespace.trim();
  }
  return null;
}

/// Pure function mapping FilterContext enum to its translation key string.
String filterContextToTranslationKey(FilterContext context) {
  switch (context) {
    case FilterContext.search:
      return 'Search';
    case FilterContext.explore:
      return 'Explore';
    case FilterContext.category:
      return 'Category';
    case FilterContext.ranking:
      return 'Ranking';
    case FilterContext.favorites:
      return 'Favorites';
    case FilterContext.other:
      return 'Other';
  }
}

/// Pure function translating a FilterContext enum to localized string using [filterContextToTranslationKey].
String filterContextToLabel(FilterContext context) {
  return filterContextToTranslationKey(context).tl;
}

/// Generates a human-readable summary string for a rule's scope (contexts and sourceKey).
String formatRuleScopeSummary(ComicFilterRule rule) {
  String contextStr;
  if (rule.contexts == null) {
    contextStr = 'All Contexts'.tl;
  } else if (rule.contexts!.isEmpty) {
    contextStr = 'No Context'.tl;
  } else {
    final ctxNames = rule.contexts!.map((c) {
      final ctx = FilterContext.values.where((e) => e.name == c).firstOrNull;
      if (ctx != null) {
        return filterContextToLabel(ctx);
      }
      return c;
    }).toList();
    contextStr = ctxNames.join('、');
  }

  String sourceStr;
  if (rule.sourceKey == null || rule.sourceKey!.isEmpty) {
    sourceStr = 'All Sources'.tl;
  } else {
    final source = ComicSource.find(rule.sourceKey!);
    sourceStr = source?.name ?? rule.sourceKey!;
  }

  return '$contextStr · $sourceStr';
}

/// Migrates legacy `blockedWords` in appdata.settings to keyword exclude rules in `comicFilterRules`.
/// Sets `comicFilterBlockedWordsMigrated = true`. Idempotent and prevents duplicate rules.
bool migrateBlockedWords() {
  final blockedWordsRaw = appdata.settings['blockedWords'];
  final List<String> wordsToMigrate = [];
  if (blockedWordsRaw is List) {
    for (final item in blockedWordsRaw) {
      if (item is String && item.trim().isNotEmpty) {
        final w = item.trim();
        if (!wordsToMigrate.contains(w)) {
          wordsToMigrate.add(w);
        }
      }
    }
  }

  final rulesRaw = appdata.settings['comicFilterRules'];
  final List<Map<String, dynamic>> rulesJson = [];
  final List<ComicFilterRule> existingRules = [];
  if (rulesRaw is List) {
    for (final e in rulesRaw) {
      try {
        if (e is Map<String, dynamic>) {
          rulesJson.add(Map<String, dynamic>.from(e));
          existingRules.add(ComicFilterRule.fromJson(e));
        } else if (e is Map) {
          final m = Map<String, dynamic>.from(e);
          rulesJson.add(m);
          existingRules.add(ComicFilterRule.fromJson(m));
        }
      } catch (_) {}
    }
  }

  bool modified = false;
  for (final word in wordsToMigrate) {
    final existingIdx = existingRules.indexWhere((r) =>
        r.type == FilterRuleType.keyword &&
        r.mode == FilterMode.exclude &&
        r.pattern.trim() == word &&
        r.sourceKey == null &&
        r.contexts == null);

    if (existingIdx != -1) {
      if (!existingRules[existingIdx].enabled) {
        rulesJson[existingIdx]['enabled'] = true;
        modified = true;
      }
    } else {
      final newRule = ComicFilterRule(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        type: FilterRuleType.keyword,
        mode: FilterMode.exclude,
        pattern: word,
        sourceKey: null,
        contexts: null,
        enabled: true,
      );
      rulesJson.add(newRule.toJson());
      existingRules.add(newRule);
      modified = true;
    }
  }

  appdata.settings['comicFilterRules'] = rulesJson;
  appdata.settings['comicFilterBlockedWordsMigrated'] = true;
  appdata.saveData();
  ComicFilter.instance.invalidate();
  return modified;
}

enum FilterRuleType {
  keyword,
  tag,
}

enum FilterMode {
  exclude,
  include,
}

enum FilterScope {
  network,
  local,
}

enum FilterContext {
  search,
  explore,
  category,
  ranking,
  favorites,
  other,
}

class ComicFilterRule {
  final String id;
  final FilterRuleType type;
  final FilterMode mode;
  final TagMatchMode matchMode;
  final String pattern;
  final String? namespace;
  final String? sourceKey;
  final List<String>? contexts;
  final bool enabled;
  final int createdAt;

  ComicFilterRule({
    required this.id,
    required this.type,
    required this.mode,
    this.matchMode = TagMatchMode.exact,
    required this.pattern,
    this.namespace,
    this.sourceKey,
    this.contexts,
    this.enabled = true,
    int? createdAt,
  }) : createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{
      'id': id,
      'type': type.name,
      'mode': mode.name,
      'pattern': pattern,
      'namespace': namespace,
      'sourceKey': sourceKey,
      'contexts': contexts,
      'enabled': enabled,
      'createdAt': createdAt,
    };
    if (matchMode != TagMatchMode.exact) {
      map['matchMode'] = matchMode.name;
    }
    return map;
  }

  factory ComicFilterRule.fromJson(Map<String, dynamic> json) {
    final typeStr = json['type'] as String?;
    final modeStr = json['mode'] as String?;
    final pattern = json['pattern'] as String?;

    if (typeStr == null || modeStr == null || pattern == null || pattern.trim().isEmpty) {
      throw FormatException('Invalid ComicFilterRule json');
    }

    final type = FilterRuleType.values.firstWhere(
      (e) => e.name == typeStr,
      orElse: () => throw FormatException('Unknown FilterRuleType: $typeStr'),
    );
    final mode = FilterMode.values.firstWhere(
      (e) => e.name == modeStr,
      orElse: () => throw FormatException('Unknown FilterMode: $modeStr'),
    );

    final matchModeStr = json['matchMode'] as String?;
    final matchMode = TagMatchMode.values.firstWhere(
      (e) => e.name == matchModeStr,
      orElse: () => TagMatchMode.exact,
    );

    List<String>? contexts;
    if (json['contexts'] is List) {
      contexts = (json['contexts'] as List)
          .where((e) => e != null)
          .map((e) => e.toString())
          .toList();
    }

    return ComicFilterRule(
      id: json['id'] as String? ?? DateTime.now().millisecondsSinceEpoch.toString(),
      type: type,
      mode: mode,
      matchMode: matchMode,
      pattern: pattern,
      namespace: json['namespace'] as String?,
      sourceKey: json['sourceKey'] as String?,
      contexts: contexts,
      enabled: json['enabled'] as bool? ?? true,
      createdAt: json['createdAt'] as int?,
    );
  }
}

class _CompiledRule {
  final ComicFilterRule rule;
  final String normalizedPattern;
  final String normalizedNamespace;
  final CompiledTagPattern? compiledTagPattern;

  _CompiledRule({
    required this.rule,
    required this.normalizedPattern,
    required this.normalizedNamespace,
    this.compiledTagPattern,
  });
}

class ContextSettings {
  final bool enabled;
  final bool inheritGlobal;

  const ContextSettings({
    this.enabled = true,
    this.inheritGlobal = true,
  });
}

class ComicFilter with ChangeNotifier {
  static ComicFilter? _instance;

  ComicFilter._();

  factory ComicFilter() => _instance ??= ComicFilter._();

  static ComicFilter get instance => ComicFilter();

  int _version = 0;
  int get version => _version;

  bool _isCompiled = false;
  Timer? _saveDebounceTimer;

  Map<String, Map<String, bool>> get listTagObservations {
    final raw = appdata.settings['listTagObservations'];
    if (raw is Map) {
      final Map<String, Map<String, bool>> result = {};
      raw.forEach((sKey, ctxMap) {
        if (sKey is String && ctxMap is Map) {
          final Map<String, bool> inner = {};
          ctxMap.forEach((cKey, val) {
            if (cKey is String && val is bool) {
              inner[cKey] = val;
            }
          });
          result[sKey] = inner;
        }
      });
      return result;
    }
    return {};
  }

  bool? getTagObservation(String sourceKey, FilterContext context) {
    return listTagObservations[sourceKey]?[context.name];
  }

  void updateTagObservation(String sourceKey, FilterContext context, bool hasTags) {
    final observations = listTagObservations;
    final innerMap = observations.putIfAbsent(sourceKey, () => {});
    final oldVal = innerMap[context.name];

    if (oldVal == hasTags) return;

    innerMap[context.name] = hasTags;

    final Map<String, dynamic> serializable = {};
    observations.forEach((sKey, ctxMap) {
      serializable[sKey] = Map<String, bool>.from(ctxMap);
    });

    appdata.settings['listTagObservations'] = serializable;

    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = Timer(const Duration(seconds: 1), () {
      appdata.saveData();
    });

    notifyListeners();
  }

  void clearTagObservations() {
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = null;
    appdata.settings['listTagObservations'] = <String, dynamic>{};
    appdata.saveData();
    notifyListeners();
  }
  late TagMatcher _tagMatcher;

  final List<_CompiledRule> _compiledKeywordExcludeRules = [];
  final List<_CompiledRule> _compiledTagExcludeRules = [];
  final List<_CompiledRule> _compiledTagIncludeRules = [];

  TagTranslationFunction? translationProvider;
  TagAliasKeysFunction? aliasKeysProvider;

  TagTranslationFunction get defaultTranslationProvider => (namespace, name) {
        if (namespace.isNotEmpty) {
          return TagsTranslation.translationTagWithNamespace(name, namespace);
        }
        return TagsTranslation.translateTag(name);
      };

  void invalidate() {
    _compile();
    _version++;
    notifyListeners();
  }

  void _compile() {
    _tagMatcher = TagMatcher(
      translationFunction: translationProvider ?? defaultTranslationProvider,
      aliasKeysFunction: aliasKeysProvider,
    );
    _tagMatcher.clearCaches();

    _compiledKeywordExcludeRules.clear();
    _compiledTagExcludeRules.clear();
    _compiledTagIncludeRules.clear();

    final migrated = appdata.settings['comicFilterBlockedWordsMigrated'] as bool? ?? false;
    if (!migrated) {
      final blockedWordsRaw = appdata.settings['blockedWords'];
      if (blockedWordsRaw is List) {
        for (final item in blockedWordsRaw) {
          if (item is String && item.trim().isNotEmpty) {
            final word = item.trim();
            final normWord = _normalizeKeyword(word);
            _compiledKeywordExcludeRules.add(
              _CompiledRule(
                rule: ComicFilterRule(
                  id: 'legacy_blocked_$word',
                  type: FilterRuleType.keyword,
                  mode: FilterMode.exclude,
                  pattern: word,
                  sourceKey: null,
                  contexts: null,
                  enabled: true,
                ),
                normalizedPattern: normWord,
                normalizedNamespace: '',
              ),
            );
          }
        }
      }
    }

    final rulesRaw = appdata.settings['comicFilterRules'];
    final rules = <ComicFilterRule>[];
    if (rulesRaw is List) {
      for (final e in rulesRaw) {
        try {
          if (e is Map<String, dynamic>) {
            rules.add(ComicFilterRule.fromJson(e));
          } else if (e is Map) {
            rules.add(ComicFilterRule.fromJson(Map<String, dynamic>.from(e)));
          }
        } catch (_) {
          // Skip invalid JSON elements
        }
      }
    }

    for (final rule in rules) {
      if (!rule.enabled) continue;

      final normPattern = _normalizeKeyword(rule.pattern);
      final normNs = _normalizeKeyword(rule.namespace ?? '');

      if (rule.type == FilterRuleType.keyword) {
        if (rule.mode == FilterMode.exclude) {
          _compiledKeywordExcludeRules.add(
            _CompiledRule(
              rule: rule,
              normalizedPattern: normPattern,
              normalizedNamespace: normNs,
            ),
          );
        }
      } else {
        final fullPattern = (rule.namespace != null && rule.namespace!.isNotEmpty)
            ? '${rule.namespace}:${rule.pattern}'
            : rule.pattern;
        final compiledTag = _tagMatcher.compilePattern(
          fullPattern,
          sourceKey: rule.sourceKey,
          matchMode: rule.matchMode,
        );

        final compiledRule = _CompiledRule(
          rule: rule,
          normalizedPattern: normPattern,
          normalizedNamespace: normNs,
          compiledTagPattern: compiledTag,
        );

        if (rule.mode == FilterMode.exclude) {
          _compiledTagExcludeRules.add(compiledRule);
        } else if (rule.mode == FilterMode.include) {
          _compiledTagIncludeRules.add(compiledRule);
        }
      }
    }

    _isCompiled = true;
  }

  String _normalizeKeyword(String text) {
    if (text.isEmpty) return text;
    var norm = text.trim().toLowerCase();
    return OpenCC.traditionalToSimplified(norm);
  }

  ContextSettings getContextSettings(FilterContext context) {
    final rawSettingsMap = appdata.settings['comicFilterContextSettings'];
    if (rawSettingsMap is Map) {
      final ctxRaw = rawSettingsMap[context.name];
      if (ctxRaw is Map) {
        final enabledVal = ctxRaw['enabled'];
        final inheritVal = ctxRaw['inheritGlobal'];
        return ContextSettings(
          enabled: enabledVal is bool ? enabledVal : true,
          inheritGlobal: inheritVal is bool ? inheritVal : true,
        );
      }
    }
    return const ContextSettings();
  }

  bool _isRuleActiveForContext(_CompiledRule compiledRule, FilterContext? context, bool inheritGlobal) {
    final ruleContexts = compiledRule.rule.contexts;
    if (context == null) {
      // When context is null, only global rules (contexts == null) are active.
      return ruleContexts == null;
    }
    if (ruleContexts == null) {
      // Global rule active in given context only if inheritGlobal is true.
      return inheritGlobal;
    }
    // Context-specific rule: must contain current context name.
    return ruleContexts.contains(context.name);
  }

  bool _matchesKeyword(Comic comic, _CompiledRule compiledRule) {
    final pattern = compiledRule.normalizedPattern;
    if (pattern.isEmpty) return false;

    final normTitle = _normalizeKeyword(comic.title);
    if (normTitle.contains(pattern)) return true;

    if (comic.subtitle != null) {
      final normSubtitle = _normalizeKeyword(comic.subtitle!);
      if (normSubtitle.contains(pattern)) return true;
    }

    final normDesc = _normalizeKeyword(comic.description);
    if (normDesc.contains(pattern)) return true;

    final tags = comic.tags;
    if (tags != null && tags.isNotEmpty) {
      for (final rawTag in tags) {
        final normTag = _normalizeKeyword(rawTag);
        if (normTag == pattern) return true;

        final colonIdx = normTag.indexOf(':');
        if (colonIdx != -1) {
          final tagWithoutNs = normTag.substring(colonIdx + 1);
          if (tagWithoutNs == pattern) return true;
        }
      }
    }

    return false;
  }

  bool shouldHide(
    Comic comic, {
    FilterScope scope = FilterScope.network,
    FilterContext? context,
  }) {
    final enabled = appdata.settings['comicFilterEnabled'] as bool? ?? true;
    if (!enabled) return false;

    if (scope == FilterScope.local) {
      final applyToLocal = appdata.settings['comicFilterApplyToLocal'] as bool? ?? false;
      if (!applyToLocal) return false;
    }

    bool inheritGlobal = true;
    if (context != null) {
      final ctxSettings = getContextSettings(context);
      if (!ctxSettings.enabled) return false;
      inheritGlobal = ctxSettings.inheritGlobal;
    }

    if (!_isCompiled) {
      _compile();
    }

    for (final rule in _compiledKeywordExcludeRules) {
      if (!_isRuleActiveForContext(rule, context, inheritGlobal)) continue;

      if (rule.rule.sourceKey != null &&
          rule.rule.sourceKey!.isNotEmpty &&
          rule.rule.sourceKey != comic.sourceKey) {
        continue;
      }
      if (_matchesKeyword(comic, rule)) {
        return true;
      }
    }

    for (final rule in _compiledTagExcludeRules) {
      if (!_isRuleActiveForContext(rule, context, inheritGlobal)) continue;

      if (rule.rule.sourceKey != null &&
          rule.rule.sourceKey!.isNotEmpty &&
          rule.rule.sourceKey != comic.sourceKey) {
        continue;
      }
      if (rule.compiledTagPattern != null &&
          _tagMatcher.matchesCompiled(
            comic.tags,
            rule.compiledTagPattern!,
            sourceKey: comic.sourceKey,
          )) {
        return true;
      }
    }

    final applicableIncludes = _compiledTagIncludeRules.where((rule) {
      if (!_isRuleActiveForContext(rule, context, inheritGlobal)) return false;
      final sKey = rule.rule.sourceKey;
      return sKey == null || sKey.isEmpty || sKey == comic.sourceKey;
    }).toList();

    if (applicableIncludes.isNotEmpty) {
      final tags = comic.tags;
      if (tags == null || tags.isEmpty) {
        final strict = appdata.settings['comicFilterStrictInclude'] as bool? ?? false;
        if (strict) return true;
      } else {
        bool hitAnyInclude = false;
        for (final rule in applicableIncludes) {
          if (rule.compiledTagPattern != null &&
              _tagMatcher.matchesCompiled(
                tags,
                rule.compiledTagPattern!,
                sourceKey: comic.sourceKey,
              )) {
            hitAnyInclude = true;
            break;
          }
        }
        if (!hitAnyInclude) {
          return true;
        }
      }
    }

    return false;
  }

  List<ComicFilterRule> getApplicableTagExcludeRules(String sourceKey, FilterContext context) {
    final enabled = appdata.settings['comicFilterEnabled'] as bool? ?? true;
    if (!enabled) return const [];

    final nativeExclusionEnabled = appdata.settings['comicFilterNativeExclusion'] as bool? ?? true;
    if (!nativeExclusionEnabled) return const [];

    final ctxSettings = getContextSettings(context);
    if (!ctxSettings.enabled) return const [];

    final rulesRaw = appdata.settings['comicFilterRules'];
    final rules = <ComicFilterRule>[];
    if (rulesRaw is List) {
      for (final e in rulesRaw) {
        try {
          if (e is Map<String, dynamic>) {
            rules.add(ComicFilterRule.fromJson(e));
          } else if (e is Map) {
            rules.add(ComicFilterRule.fromJson(Map<String, dynamic>.from(e)));
          }
        } catch (_) {}
      }
    }

    final result = <ComicFilterRule>[];
    for (final rule in rules) {
      if (!rule.enabled) continue;
      if (rule.type != FilterRuleType.tag) continue;
      if (rule.mode != FilterMode.exclude) continue;

      if (rule.sourceKey != null &&
          rule.sourceKey!.isNotEmpty &&
          rule.sourceKey != sourceKey) {
        continue;
      }

      final ruleContexts = rule.contexts;
      if (ruleContexts == null) {
        if (!ctxSettings.inheritGlobal) continue;
      } else {
        if (!ruleContexts.contains(context.name)) continue;
      }

      result.add(rule);
    }

    return result;
  }
}
