import 'package:venera/foundation/comic_filter.dart';
import 'package:venera/foundation/tag_matcher.dart';
import 'package:venera/utils/tags_translation.dart';

class NativeExclusionResult {
  final String effectiveKeyword;
  final int nativeExclusionCount;
  final List<String> exclusionTerms;

  const NativeExclusionResult({
    required this.effectiveKeyword,
    required this.nativeExclusionCount,
    required this.exclusionTerms,
  });
}

abstract class NativeExclusionAdapter {
  static final Map<String, NativeExclusionAdapter> _adapters = {};

  static void register(String sourceKey, NativeExclusionAdapter adapter) {
    _adapters[sourceKey] = adapter;
  }

  static NativeExclusionAdapter? get(String sourceKey) {
    if (sourceKey == 'ehentai' && !_adapters.containsKey('ehentai')) {
      EHentaiNativeExclusionAdapter();
    }
    return _adapters[sourceKey];
  }

  NativeExclusionResult processKeyword(String keyword, List<ComicFilterRule> rules);
}

class EHentaiNativeExclusionAdapter implements NativeExclusionAdapter {
  static const int kNativeExclusionMax = 8;

  EHentaiNativeExclusionAdapter() {
    NativeExclusionAdapter.register('ehentai', this);
  }

  static void ensureRegistered() {
    NativeExclusionAdapter.register('ehentai', EHentaiNativeExclusionAdapter());
  }

  @override
  NativeExclusionResult processKeyword(String keyword, List<ComicFilterRule> rules) {
    final accumulatedTerms = <String>[];
    int successfulRuleCount = 0;

    for (final rule in rules) {
      if (!rule.enabled ||
          rule.type != FilterRuleType.tag ||
          rule.mode != FilterMode.exclude ||
          rule.matchMode != TagMatchMode.exact) {
        continue;
      }

      final terms = _generateTermsForRule(rule);
      if (terms.isEmpty) continue;

      final newTerms = terms.where((t) => !accumulatedTerms.contains(t)).toList();
      if (accumulatedTerms.length + newTerms.length <= kNativeExclusionMax) {
        accumulatedTerms.addAll(newTerms);
        successfulRuleCount++;
      }
    }

    String effectiveKeyword;
    if (accumulatedTerms.isEmpty) {
      effectiveKeyword = keyword;
    } else if (keyword.trim().isEmpty) {
      effectiveKeyword = accumulatedTerms.join(' ');
    } else {
      effectiveKeyword = '$keyword ${accumulatedTerms.join(' ')}';
    }

    return NativeExclusionResult(
      effectiveKeyword: effectiveKeyword,
      nativeExclusionCount: successfulRuleCount,
      exclusionTerms: accumulatedTerms,
    );
  }

  List<String> _generateTermsForRule(ComicFilterRule rule) {
    String? ns;
    String pattern;

    if (rule.namespace != null && rule.namespace!.trim().isNotEmpty) {
      ns = rule.namespace!.trim().toLowerCase();
      pattern = rule.pattern.trim();
    } else if (rule.pattern.contains(':')) {
      final colonIdx = rule.pattern.indexOf(':');
      if (colonIdx > 0 && colonIdx < rule.pattern.length - 1) {
        ns = rule.pattern.substring(0, colonIdx).trim().toLowerCase();
        pattern = rule.pattern.substring(colonIdx + 1).trim();
      } else {
        pattern = rule.pattern.trim();
      }
    } else {
      pattern = rule.pattern.trim();
    }

    if (pattern.isEmpty) return const [];

    // Tag pattern or namespace containing " or $ cannot generate native exclusion terms
    if (pattern.contains('"') || pattern.contains('\$') || (ns != null && (ns.contains('"') || ns.contains('\$')))) {
      return const [];
    }

    final isChinese = RegExp(r'[\u4e00-\u9fa5]').hasMatch(pattern);
    final allData = TagsTranslation.allData;
    final terms = <String>[];

    if (ns != null) {
      // Namespace specified
      if (isChinese) {
        String? englishKey;
        final nsMap = allData[ns];
        if (nsMap != null) {
          for (final entry in nsMap.entries) {
            if (entry.value.trim().toLowerCase() == pattern.toLowerCase()) {
              englishKey = entry.key;
              break;
            }
          }
        }
        if (englishKey == null) {
          for (final map in allData.values) {
            for (final entry in map.entries) {
              if (entry.value.trim().toLowerCase() == pattern.toLowerCase()) {
                englishKey = entry.key;
                break;
              }
            }
            if (englishKey != null) break;
          }
        }
        if (englishKey != null) {
          terms.add('-$ns:"$englishKey\$"');
        }
      } else {
        String englishKey = pattern;
        final nsMap = allData[ns];
        if (nsMap != null) {
          for (final key in nsMap.keys) {
            if (key.trim().toLowerCase() == pattern.toLowerCase()) {
              englishKey = key;
              break;
            }
          }
        }
        terms.add('-$ns:"$englishKey\$"');
      }
    } else {
      // No namespace specified
      if (isChinese) {
        allData.forEach((nsKey, map) {
          for (final entry in map.entries) {
            if (entry.value.trim().toLowerCase() == pattern.toLowerCase()) {
              final term = '-$nsKey:"${entry.key}\$"';
              if (!terms.contains(term)) {
                terms.add(term);
              }
            }
          }
        });
      } else {
        allData.forEach((nsKey, map) {
          for (final key in map.keys) {
            if (key.trim().toLowerCase() == pattern.toLowerCase()) {
              final term = '-$nsKey:"$key\$"';
              if (!terms.contains(term)) {
                terms.add(term);
              }
            }
          }
        });
      }
    }

    return terms;
  }
}
