import 'package:venera/utils/opencc.dart';

enum TagMatchMode {
  exact,
  prefix,
  contains,
}

typedef TagTranslationFunction = String? Function(String namespace, String name);
typedef TagAliasKeysFunction = Iterable<String>? Function(
  String? sourceKey,
  String namespace,
  String name,
);

class CompiledTagPattern {
  final String rawPattern;
  final String? sourceKey;
  final TagMatchMode matchMode;
  final String namespace;
  final String name;
  final bool hasNamespace;
  final String normalizedNamespace;
  final String normalizedName;
  final String? translatedName;
  final String? normalizedTranslatedName;
  final Set<String> aliasKeys;

  CompiledTagPattern._({
    required this.rawPattern,
    required this.sourceKey,
    this.matchMode = TagMatchMode.exact,
    required this.namespace,
    required this.name,
    required this.hasNamespace,
    required this.normalizedNamespace,
    required this.normalizedName,
    required this.translatedName,
    required this.normalizedTranslatedName,
    required this.aliasKeys,
  });
}

class TagMatcher {
  final TagTranslationFunction? translationFunction;
  final TagAliasKeysFunction? aliasKeysFunction;

  final Map<String, String> _normalizationCache = <String, String>{};
  static const int _maxCacheSize = 5000;

  TagMatcher({
    this.translationFunction,
    this.aliasKeysFunction,
  });

  void clearCaches() {
    _normalizationCache.clear();
  }

  String normalize(String text) {
    if (text.isEmpty) return text;
    final cached = _normalizationCache[text];
    if (cached != null) return cached;

    if (_normalizationCache.length >= _maxCacheSize) {
      _normalizationCache.clear();
    }

    var result = text.trim().toLowerCase();
    result = OpenCC.traditionalToSimplified(result);

    _normalizationCache[text] = result;
    return result;
  }

  CompiledTagPattern compilePattern(
    String pattern, {
    String? sourceKey,
    TagMatchMode matchMode = TagMatchMode.exact,
  }) {
    var raw = pattern.trim();
    if (raw.startsWith('-')) {
      raw = raw.substring(1).trim();
    }

    final colonIdx = raw.indexOf(':');
    final hasNamespace = colonIdx != -1;
    final namespace = hasNamespace ? raw.substring(0, colonIdx) : '';
    final name = hasNamespace ? raw.substring(colonIdx + 1) : raw;

    final normalizedNamespace = normalize(namespace);
    final normalizedName = normalize(name);

    String? translatedName;
    String? normalizedTranslatedName;
    if (translationFunction != null) {
      translatedName = translationFunction!(namespace, name);
      if (translatedName != null && translatedName.isNotEmpty) {
        normalizedTranslatedName = normalize(translatedName);
      }
    }

    final aliasKeys = <String>{};
    if (matchMode == TagMatchMode.exact && aliasKeysFunction != null) {
      final keys = aliasKeysFunction!(sourceKey, namespace, name);
      if (keys != null) {
        for (final k in keys) {
          if (k.isNotEmpty) {
            aliasKeys.add(normalize(k));
          }
        }
      }
    }

    return CompiledTagPattern._(
      rawPattern: pattern,
      sourceKey: sourceKey,
      matchMode: matchMode,
      namespace: namespace,
      name: name,
      hasNamespace: hasNamespace,
      normalizedNamespace: normalizedNamespace,
      normalizedName: normalizedName,
      translatedName: translatedName,
      normalizedTranslatedName: normalizedTranslatedName,
      aliasKeys: aliasKeys,
    );
  }

  bool matchesCompiled(
    List<String>? tags,
    CompiledTagPattern compiledPattern, {
    String? sourceKey,
  }) {
    if (tags == null || tags.isEmpty) return false;

    final matchMode = compiledPattern.matchMode;
    final patternNormName = compiledPattern.normalizedName;
    if (patternNormName.isEmpty) return false;

    for (final rawTag in tags) {
      final clean = rawTag.trim();
      if (clean.isEmpty) continue;

      final colonIdx = clean.indexOf(':');
      final hasNamespace = colonIdx != -1;
      final tagNamespace = hasNamespace ? clean.substring(0, colonIdx) : '';
      final tagName = hasNamespace ? clean.substring(colonIdx + 1) : clean;

      final normTagNamespace = normalize(tagNamespace);
      final normTagName = normalize(tagName);

      String? normTagTranslatedName;
      if (translationFunction != null) {
        final translated = translationFunction!(tagNamespace, tagName);
        if (translated != null && translated.isNotEmpty) {
          normTagTranslatedName = normalize(translated);
        }
      }

      if (matchMode == TagMatchMode.exact) {
        final tagAliasKeys = <String>{};
        if (aliasKeysFunction != null) {
          final effectiveSourceKey = sourceKey ?? compiledPattern.sourceKey;
          final keys = aliasKeysFunction!(effectiveSourceKey, tagNamespace, tagName);
          if (keys != null) {
            for (final k in keys) {
              if (k.isNotEmpty) {
                tagAliasKeys.add(normalize(k));
              }
            }
          }
        }

        if (tagAliasKeys.isNotEmpty && compiledPattern.aliasKeys.isNotEmpty) {
          if (tagAliasKeys.intersection(compiledPattern.aliasKeys).isNotEmpty) {
            return true;
          }
        }

        if (compiledPattern.hasNamespace) {
          if (!hasNamespace) continue;
          if (normTagNamespace != compiledPattern.normalizedNamespace) continue;

          if (normTagName == compiledPattern.normalizedName) return true;
          if (normTagTranslatedName != null &&
              normTagTranslatedName == compiledPattern.normalizedName) {
            return true;
          }
          if (compiledPattern.normalizedTranslatedName != null &&
              normTagName == compiledPattern.normalizedTranslatedName) {
            return true;
          }
        } else {
          if (normTagName == compiledPattern.normalizedName) return true;
          if (!hasNamespace && normalize(clean) == compiledPattern.normalizedName) {
            return true;
          }
          if (normTagTranslatedName != null &&
              normTagTranslatedName == compiledPattern.normalizedName) {
            return true;
          }
          if (compiledPattern.normalizedTranslatedName != null &&
              normTagName == compiledPattern.normalizedTranslatedName) {
            return true;
          }
        }
      } else {
        // prefix or contains mode
        if (compiledPattern.hasNamespace) {
          if (!hasNamespace) continue;
          if (normTagNamespace != compiledPattern.normalizedNamespace) continue;
        }

        if (matchMode == TagMatchMode.prefix) {
          if (normTagName.startsWith(patternNormName)) return true;
          if (normTagTranslatedName != null &&
              normTagTranslatedName.startsWith(patternNormName)) {
            return true;
          }
        } else if (matchMode == TagMatchMode.contains) {
          if (normTagName.contains(patternNormName)) return true;
          if (normTagTranslatedName != null &&
              normTagTranslatedName.contains(patternNormName)) {
            return true;
          }
        }
      }
    }

    return false;
  }

  bool matches(
    List<String>? tags,
    String pattern, {
    String? sourceKey,
    TagMatchMode matchMode = TagMatchMode.exact,
  }) {
    if (tags == null || tags.isEmpty) return false;
    final compiled = compilePattern(
      pattern,
      sourceKey: sourceKey,
      matchMode: matchMode,
    );
    return matchesCompiled(tags, compiled, sourceKey: sourceKey);
  }

  bool matchesAll(
    List<String>? tags,
    List<String> patterns, {
    String? sourceKey,
  }) {
    if (patterns.isEmpty) return true;
    if (tags == null || tags.isEmpty) return false;

    for (final pattern in patterns) {
      if (!matches(tags, pattern, sourceKey: sourceKey)) {
        return false;
      }
    }
    return true;
  }

  bool matchesAny(
    List<String>? tags,
    List<String> patterns, {
    String? sourceKey,
  }) {
    if (patterns.isEmpty) return false;
    if (tags == null || tags.isEmpty) return false;

    for (final pattern in patterns) {
      if (matches(tags, pattern, sourceKey: sourceKey)) {
        return true;
      }
    }
    return false;
  }
}
