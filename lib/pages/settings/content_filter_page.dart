import 'dart:async';
import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/tag_matcher.dart';
import 'package:venera/foundation/tag_suggestions.dart';
import 'package:venera/utils/tags_translation.dart';
import 'package:venera/utils/translations.dart';

class _RuleDisplayItem {
  final ComicFilterRule rule;
  final bool isInherited;
  final String? inheritanceLabel;
  final VoidCallback? onInheritedTap;

  _RuleDisplayItem({
    required this.rule,
    this.isInherited = false,
    this.inheritanceLabel,
    this.onInheritedTap,
  });
}

class ContentFilterPage extends StatefulWidget {
  final FilterContext? initialContext;
  final String? initialSourceKey;

  const ContentFilterPage({
    super.key,
    this.initialContext,
    this.initialSourceKey,
  });

  @override
  State<ContentFilterPage> createState() => _ContentFilterPageState();
}

class _ContentFilterPageState extends State<ContentFilterPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // Tabs: 0: All, 1: Global, 2: By Source, 3: Search, 4: Explore, 5: Category, 6: Ranking, 7: Favorites
  static const List<FilterContext?> _tabContexts = [
    null, // All
    null, // Global
    null, // By Source
    FilterContext.search,
    FilterContext.explore,
    FilterContext.category,
    FilterContext.ranking,
    FilterContext.favorites,
  ];

  String? _selectedSourceKeyForSourceTab;
  final Map<FilterContext, String?> _selectedSourceKeyForContextTabs = {};

  String? _highlightedRuleId;
  Timer? _highlightTimer;
  final GlobalKey _highlightKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    int initialIndex = 0;
    if (widget.initialContext != null) {
      final idx = _tabContexts.indexOf(widget.initialContext);
      if (idx != -1) {
        initialIndex = idx;
      }
    }

    _tabController = TabController(
      length: 8,
      vsync: this,
      initialIndex: initialIndex,
    );

    final sources = ComicSource.all();
    if (sources.isNotEmpty) {
      _selectedSourceKeyForSourceTab = widget.initialSourceKey ?? sources.first.key;
    }

    if (widget.initialContext != null && widget.initialSourceKey != null) {
      _selectedSourceKeyForContextTabs[widget.initialContext!] = widget.initialSourceKey;
    }

    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _tabController.dispose();
    super.dispose();
  }

  List<ComicFilterRule> _getRules() {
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
    return rules;
  }

  bool _isRuleVisibleInTab(ComicFilterRule rule, int tabIdx) {
    if (tabIdx == 0) return true; // All
    if (tabIdx == 1) {
      return rule.contexts == null && (rule.sourceKey == null || rule.sourceKey!.isEmpty);
    }
    if (tabIdx == 2) {
      final curSource = _selectedSourceKeyForSourceTab;
      return rule.contexts == null && rule.sourceKey == curSource;
    }
    final ctx = _tabContexts[tabIdx];
    if (ctx == null) return true;
    final filterSourceKey = _selectedSourceKeyForContextTabs[ctx];
    final ctxSettings = ComicFilter.instance.getContextSettings(ctx);

    final isDirect = rule.contexts != null &&
        rule.contexts!.contains(ctx.name) &&
        (filterSourceKey == null || filterSourceKey.isEmpty || rule.sourceKey == null || rule.sourceKey!.isEmpty || rule.sourceKey == filterSourceKey);
    if (isDirect) return true;

    if (ctxSettings.inheritGlobal) {
      final isInheritedGlobal = rule.contexts == null && (rule.sourceKey == null || rule.sourceKey!.isEmpty);
      final isInheritedSource = rule.contexts == null &&
          rule.sourceKey != null &&
          rule.sourceKey!.isNotEmpty &&
          (filterSourceKey == null || filterSourceKey.isEmpty || rule.sourceKey == filterSourceKey);
      if (isInheritedGlobal || isInheritedSource) return true;
    }

    return false;
  }

  void _highlightRule(String ruleId) {
    _highlightTimer?.cancel();
    setState(() {
      _highlightedRuleId = ruleId;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_highlightKey.currentContext != null) {
        Scrollable.ensureVisible(
          _highlightKey.currentContext!,
          duration: const Duration(milliseconds: 300),
          alignment: 0.5,
        );
      }
    });

    _highlightTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() {
          _highlightedRuleId = null;
        });
      }
    });
  }

  void _saveRules(ComicFilterRule savedRule, List<ComicFilterRule> rules) {
    appdata.settings['comicFilterRules'] = rules.map((r) => r.toJson()).toList();
    appdata.saveData();
    ComicFilter.instance.invalidate();
    if (!mounted) return;

    final currentTab = _tabController.index;
    final isVisible = _isRuleVisibleInTab(savedRule, currentTab);

    if (!isVisible) {
      final scopeSummary = formatRuleScopeSummary(savedRule);
      final scaffoldMessenger = ScaffoldMessenger.maybeOf(context);
      final snackBar = SnackBar(
        content: Text('Saved: @a'.tlParams({'a': scopeSummary})),
        action: SnackBarAction(
          label: 'View'.tl,
          onPressed: () {
            _tabController.animateTo(0);
            _highlightRule(savedRule.id);
          },
        ),
      );
      if (scaffoldMessenger != null) {
        scaffoldMessenger.showSnackBar(snackBar);
      } else {
        context.showMessage(message: 'Saved: @a'.tlParams({'a': scopeSummary}));
      }
    }

    setState(() {});
  }

  void _deleteRule(ComicFilterRule rule) {
    final rules = _getRules();
    rules.removeWhere((r) => r.id == rule.id);
    appdata.settings['comicFilterRules'] = rules.map((r) => r.toJson()).toList();
    appdata.saveData();
    ComicFilter.instance.invalidate();
    if (mounted) setState(() {});
  }

  void _toggleRuleEnabled(ComicFilterRule rule, bool enabled) {
    final rules = _getRules();
    final idx = rules.indexWhere((r) => r.id == rule.id);
    if (idx != -1) {
      final updated = ComicFilterRule(
        id: rule.id,
        type: rule.type,
        mode: rule.mode,
        matchMode: rule.matchMode,
        pattern: rule.pattern,
        namespace: rule.namespace,
        sourceKey: rule.sourceKey,
        contexts: rule.contexts,
        enabled: enabled,
        createdAt: rule.createdAt,
      );
      rules[idx] = updated;
      appdata.settings['comicFilterRules'] = rules.map((r) => r.toJson()).toList();
      appdata.saveData();
      ComicFilter.instance.invalidate();
      if (mounted) setState(() {});
    }
  }

  void _openAddEditDialog({ComicFilterRule? existingRule, FilterContext? defaultContext, String? defaultSourceKey}) {
    showDialog(
      context: context,
      builder: (context) => _AddEditRuleDialog(
        existingRule: existingRule,
        defaultContext: defaultContext,
        defaultSourceKey: defaultSourceKey,
        onSave: (rule) {
          final rules = _getRules();
          if (existingRule != null) {
            final idx = rules.indexWhere((r) => r.id == existingRule.id);
            if (idx != -1) {
              rules[idx] = rule;
            } else {
              rules.add(rule);
            }
          } else {
            // Check existing exact rule for idempotency
            final dupIdx = rules.indexWhere((r) =>
                r.type == rule.type &&
                r.mode == rule.mode &&
                r.matchMode == rule.matchMode &&
                r.pattern.trim().toLowerCase() == rule.pattern.trim().toLowerCase() &&
                (r.namespace ?? '') == (rule.namespace ?? '') &&
                (r.sourceKey ?? '') == (rule.sourceKey ?? '') &&
                _listEquals(r.contexts, rule.contexts));
            if (dupIdx != -1) {
              rules[dupIdx] = rule;
            } else {
              rules.add(rule);
            }
          }
          _saveRules(rule, rules);
        },
      ),
    );
  }

  bool _listEquals(List<String>? a, List<String>? b) {
    if (a == null && b == null) return true;
    if (a == null || b == null) return false;
    if (a.length != b.length) return false;
    final sa = List<String>.from(a)..sort();
    final sb = List<String>.from(b)..sort();
    for (int i = 0; i < sa.length; i++) {
      if (sa[i] != sb[i]) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final enabled = appdata.settings['comicFilterEnabled'] as bool? ?? true;
    final strictInclude = appdata.settings['comicFilterStrictInclude'] as bool? ?? false;
    final applyToLocal = appdata.settings['comicFilterApplyToLocal'] as bool? ?? false;
    final nativeExclusionEnabled = appdata.settings['comicFilterNativeExclusion'] as bool? ?? true;
    final migrated = appdata.settings['comicFilterBlockedWordsMigrated'] as bool? ?? false;
    final blockedWordsRaw = appdata.settings['blockedWords'];
    final hasBlockedWords = blockedWordsRaw is List && blockedWordsRaw.isNotEmpty;

    final rules = _getRules();
    final hasIncludeRules = rules.any((r) => r.enabled && r.mode == FilterMode.include);

    return Scaffold(
      appBar: Appbar(
        title: Text('Content Filter'.tl),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: 'Add Rule'.tl,
            onPressed: () {
              FilterContext? currentCtx;
              String? currentSource;
              final tabIdx = _tabController.index;
              if (tabIdx == 2) {
                currentSource = _selectedSourceKeyForSourceTab;
              } else if (tabIdx >= 3) {
                currentCtx = _tabContexts[tabIdx];
                currentSource = _selectedSourceKeyForContextTabs[currentCtx];
              }
              _openAddEditDialog(
                defaultContext: currentCtx,
                defaultSourceKey: currentSource,
              );
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // Top switches & Migration Header
          Flexible(
            fit: FlexFit.loose,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ExpansionTile(
                    title: Text('Filter Settings'.tl),
                    initiallyExpanded: widget.initialContext == null,
                    children: [
                      SwitchListTile(
                        title: Text('Enable Content Filter'.tl),
                        value: enabled,
                        onChanged: (val) {
                          appdata.settings['comicFilterEnabled'] = val;
                          appdata.saveData();
                          ComicFilter.instance.invalidate();
                          setState(() {});
                        },
                      ),
                      SwitchListTile(
                        title: Text('E-Hentai Native Search Exclusion'.tl),
                        subtitle: Text('Use site exclusion syntax for E-Hentai searches to filter blocked tags (Search page only; changing rules requires a new search to apply)'.tl),
                        value: nativeExclusionEnabled,
                        onChanged: (val) {
                          appdata.settings['comicFilterNativeExclusion'] = val;
                          appdata.saveData();
                          ComicFilter.instance.invalidate();
                          setState(() {});
                        },
                      ),
                      SwitchListTile(
                        title: Text('Strict Include Mode'.tl),
                        subtitle: Text('Hide list items when comic has no tags under Include rules'.tl),
                        value: strictInclude,
                        onChanged: (val) {
                          appdata.settings['comicFilterStrictInclude'] = val;
                          appdata.saveData();
                          ComicFilter.instance.invalidate();
                          setState(() {});
                        },
                      ),
                      SwitchListTile(
                        title: Text('Apply Filter to Local Pages'.tl),
                        value: applyToLocal,
                        onChanged: (val) {
                          appdata.settings['comicFilterApplyToLocal'] = val;
                          appdata.saveData();
                          ComicFilter.instance.invalidate();
                          setState(() {});
                        },
                      ),
                      if (hasIncludeRules)
                        Container(
                          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: context.colorScheme.primaryContainer.withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.info_outline, color: context.colorScheme.primary, size: 20),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Note: Some comic source lists do not include tags. Enabling "Strict Include Mode" will hide items from these sources.'.tl,
                                  style: TextStyle(fontSize: 12, color: context.colorScheme.onSurface),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (!migrated && hasBlockedWords)
                        Container(
                          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: context.colorScheme.tertiaryContainer.withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Legacy Blocked Keywords'.tl,
                                      style: const TextStyle(fontWeight: FontWeight.bold),
                                    ),
                                    Text(
                                      'Migrate legacy blocked keywords into new keyword rules.'.tl,
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ],
                                ),
                              ),
                              FilledButton(
                                onPressed: () {
                                  migrateBlockedWords();
                                  setState(() {});
                                  context.showMessage(message: 'Migrated successfully'.tl);
                                },
                                child: Text('Migrate'.tl),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  _buildTagObservationsSection(),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          // Tab bar
          TabBar(
            controller: _tabController,
            isScrollable: true,
            tabs: [
              Tab(text: 'All'.tl),
              Tab(text: 'Global'.tl),
              Tab(text: 'By Source'.tl),
              Tab(text: 'Search'.tl),
              Tab(text: 'Explore'.tl),
              Tab(text: 'Category'.tl),
              Tab(text: 'Ranking'.tl),
              Tab(text: 'Favorites'.tl),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildAllTab(rules),
                _buildGlobalTab(rules),
                _buildBySourceTab(rules),
                _buildContextTab(FilterContext.search, rules),
                _buildContextTab(FilterContext.explore, rules),
                _buildContextTab(FilterContext.category, rules),
                _buildContextTab(FilterContext.ranking, rules),
                _buildContextTab(FilterContext.favorites, rules),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTagObservationsSection() {
    final obs = ComicFilter.instance.listTagObservations;

    return ExpansionTile(
      title: Text('Observed List Tag Status'.tl),
      children: [
        if (obs.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Center(
              child: Text('No tag observation records'.tl),
            ),
          )
        else ...[
          for (final sKey in obs.keys) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
              child: Text(
                ComicSource.find(sKey)?.name ?? sKey,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            for (final ctx in FilterContext.values) ...[
              ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                title: Text(filterContextToLabel(ctx)),
                trailing: () {
                  final status = obs[sKey]?[ctx.name];
                  if (status == true) {
                    return Text('Has Tags'.tl, style: const TextStyle(color: Colors.green));
                  } else if (status == false) {
                    return Text('No Tags'.tl, style: const TextStyle(color: Colors.red));
                  } else {
                    return Text('Unobserved'.tl, style: const TextStyle(color: Colors.grey));
                  }
                }(),
              ),
            ],
          ],
          const SizedBox(height: 8),
          Center(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12.0),
              child: Button.filled(
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (dialogCtx) => ContentDialog(
                      title: 'Clear Observation Records'.tl,
                      content: Text('Are you sure you want to clear all list tag observation records?'.tl),
                      actions: [
                        Button.outlined(
                          onPressed: () => Navigator.of(dialogCtx).pop(),
                          child: Text('Cancel'.tl),
                        ),
                        Button.filled(
                          onPressed: () {
                            Navigator.of(dialogCtx).pop();
                            ComicFilter.instance.clearTagObservations();
                            setState(() {});
                            context.showMessage(message: 'Cleared observation records successfully'.tl);
                          },
                          child: Text('Confirm'.tl),
                        ),
                      ],
                    ),
                  );
                },
                child: Text('Clear Observation Records'.tl),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildOtherRulesBanner(int count) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          _tabController.animateTo(0);
        },
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
          decoration: BoxDecoration(
            color: context.colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.info_outline, size: 16, color: context.colorScheme.primary),
              const SizedBox(width: 8),
              Text(
                'Another @a rules apply to other scopes · View All'.tlParams({'a': count}),
                style: TextStyle(
                  fontSize: 12,
                  color: context.colorScheme.primary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAllTab(List<ComicFilterRule> allRules) {
    if (allRules.isEmpty) {
      return Center(child: Text('No filter rules'.tl));
    }
    final items = allRules.map((r) => _RuleDisplayItem(rule: r)).toList();
    return _buildRuleListView(items);
  }

  Widget _buildGlobalTab(List<ComicFilterRule> allRules) {
    final globalRules = allRules.where((r) => r.contexts == null && (r.sourceKey == null || r.sourceKey!.isEmpty)).toList();
    final otherCount = allRules.length - globalRules.length;

    if (globalRules.isEmpty) {
      return Column(
        children: [
          Expanded(child: Center(child: Text('No global filter rules'.tl))),
          if (otherCount > 0) _buildOtherRulesBanner(otherCount),
        ],
      );
    }
    final items = globalRules.map((r) => _RuleDisplayItem(rule: r)).toList();
    return Column(
      children: [
        Expanded(child: _buildRuleListView(items)),
        if (otherCount > 0) _buildOtherRulesBanner(otherCount),
      ],
    );
  }

  Widget _buildBySourceTab(List<ComicFilterRule> allRules) {
    final sources = ComicSource.all();
    if (sources.isEmpty) {
      return Center(child: Text('No comic sources installed'.tl));
    }

    final currentSourceKey = _selectedSourceKeyForSourceTab ?? sources.first.key;
    final sourceRules = allRules.where((r) => r.contexts == null && r.sourceKey == currentSourceKey).toList();
    final otherCount = allRules.length - sourceRules.length;

    final items = sourceRules.map((r) => _RuleDisplayItem(rule: r)).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(8.0),
          child: Row(
            children: [
              Text('Select Source:'.tl),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButton<String>(
                  value: currentSourceKey,
                  isExpanded: true,
                  items: sources.map((s) {
                    return DropdownMenuItem<String>(
                      value: s.key,
                      child: Text(s.name),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() {
                        _selectedSourceKeyForSourceTab = val;
                      });
                    }
                  },
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: sourceRules.isEmpty
              ? Center(child: Text('No rules for this source'.tl))
              : _buildRuleListView(items),
        ),
        if (otherCount > 0) _buildOtherRulesBanner(otherCount),
      ],
    );
  }

  Widget _buildContextTab(FilterContext ctx, List<ComicFilterRule> allRules) {
    final ctxSettings = ComicFilter.instance.getContextSettings(ctx);
    final sources = ComicSource.all();
    final filterSourceKey = _selectedSourceKeyForContextTabs[ctx];

    final displayItems = <_RuleDisplayItem>[];

    // 1. Direct context rules
    final directRules = allRules.where((r) {
      if (r.contexts == null || !r.contexts!.contains(ctx.name)) return false;
      if (filterSourceKey != null && filterSourceKey.isNotEmpty) {
        return r.sourceKey == null || r.sourceKey!.isEmpty || r.sourceKey == filterSourceKey;
      }
      return true;
    }).toList();

    for (final r in directRules) {
      displayItems.add(_RuleDisplayItem(rule: r, isInherited: false));
    }

    // 2. Inherited rules if inheritGlobal is true
    if (ctxSettings.inheritGlobal) {
      final inheritedRules = allRules.where((r) {
        if (r.contexts != null) return false;
        if (filterSourceKey != null && filterSourceKey.isNotEmpty) {
          return r.sourceKey == null || r.sourceKey!.isEmpty || r.sourceKey == filterSourceKey;
        }
        return true;
      }).toList();

      for (final r in inheritedRules) {
        final isGlobal = r.sourceKey == null || r.sourceKey!.isEmpty;
        if (isGlobal) {
          displayItems.add(
            _RuleDisplayItem(
              rule: r,
              isInherited: true,
              inheritanceLabel: 'Inherited from Global'.tl,
              onInheritedTap: () => _tabController.animateTo(1),
            ),
          );
        } else {
          final sName = ComicSource.find(r.sourceKey!)?.name ?? r.sourceKey!;
          displayItems.add(
            _RuleDisplayItem(
              rule: r,
              isInherited: true,
              inheritanceLabel: 'Inherited from @a'.tlParams({'a': sName}),
              onInheritedTap: () {
                setState(() {
                  _selectedSourceKeyForSourceTab = r.sourceKey;
                });
                _tabController.animateTo(2);
              },
            ),
          );
        }
      }
    }

    final otherCount = allRules.length - displayItems.length;

    return Column(
      children: [
        // Context settings controls
        Card(
          margin: const EdgeInsets.all(8),
          child: Column(
            children: [
              SwitchListTile(
                title: Text('Enable filtering in this page'.tl),
                value: ctxSettings.enabled,
                onChanged: (val) {
                  _updateContextSetting(ctx, enabled: val, inheritGlobal: ctxSettings.inheritGlobal);
                },
              ),
              SwitchListTile(
                title: Text('Inherit Global Rules'.tl),
                value: ctxSettings.inheritGlobal,
                onChanged: (val) {
                  _updateContextSetting(ctx, enabled: ctxSettings.enabled, inheritGlobal: val);
                },
              ),
            ],
          ),
        ),
        // Source filter dropdown for context tab
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              Text('Filter by Source:'.tl),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButton<String?>(
                  value: filterSourceKey,
                  isExpanded: true,
                  items: [
                    DropdownMenuItem<String?>(
                      value: null,
                      child: Text('All Sources'.tl),
                    ),
                    ...sources.map((s) => DropdownMenuItem<String?>(
                          value: s.key,
                          child: Text(s.name),
                        )),
                  ],
                  onChanged: (val) {
                    setState(() {
                      _selectedSourceKeyForContextTabs[ctx] = val;
                    });
                  },
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: displayItems.isEmpty
              ? Center(child: Text('No context specific rules'.tl))
              : _buildRuleListView(displayItems),
        ),
        if (otherCount > 0) _buildOtherRulesBanner(otherCount),
      ],
    );
  }

  void _updateContextSetting(FilterContext ctx, {required bool enabled, required bool inheritGlobal}) {
    var rawSettingsMap = appdata.settings['comicFilterContextSettings'];
    if (rawSettingsMap is! Map) {
      rawSettingsMap = <String, dynamic>{};
    } else {
      rawSettingsMap = Map<String, dynamic>.from(rawSettingsMap);
    }

    rawSettingsMap[ctx.name] = {
      'enabled': enabled,
      'inheritGlobal': inheritGlobal,
    };

    appdata.settings['comicFilterContextSettings'] = rawSettingsMap;
    appdata.saveData();
    ComicFilter.instance.invalidate();
    setState(() {});
  }

  bool _isRulePartiallyInactive(ComicFilterRule rule) {
    if (rule.type != FilterRuleType.tag) return false;
    final obs = ComicFilter.instance.listTagObservations;
    if (rule.sourceKey != null && rule.sourceKey!.isNotEmpty) {
      final taglessCtxs = getObservedNoTagContexts(obs, rule.sourceKey!, targetContexts: rule.contexts);
      return taglessCtxs.isNotEmpty;
    } else {
      for (final sKey in obs.keys) {
        final taglessCtxs = getObservedNoTagContexts(obs, sKey, targetContexts: rule.contexts);
        if (taglessCtxs.isNotEmpty) return true;
      }
    }
    return false;
  }

  Widget _buildRuleListView(List<_RuleDisplayItem> items) {
    return ListView.builder(
      itemCount: items.length,
      itemBuilder: (context, idx) {
        final item = items[idx];
        final rule = item.rule;
        final isHighlighted = rule.id == _highlightedRuleId;

        final typeText = rule.type == FilterRuleType.keyword ? 'Keyword'.tl : 'Tag'.tl;
        final modeText = rule.mode == FilterMode.exclude ? 'Exclude'.tl : 'Include'.tl;
        final contentText = (rule.namespace != null && rule.namespace!.isNotEmpty)
            ? '${rule.namespace}:${rule.pattern}'
            : rule.pattern;
        final scopeText = formatRuleScopeSummary(rule);
        final isPartiallyInactive = _isRulePartiallyInactive(rule);

        final String? matchModeText = (rule.type == FilterRuleType.tag &&
                rule.matchMode != TagMatchMode.exact)
            ? (rule.matchMode == TagMatchMode.prefix
                ? 'Starts With'.tl
                : 'Contains'.tl)
            : null;

        final tileContent = ListTile(
          key: isHighlighted ? _highlightKey : ValueKey(rule.id),
          title: Row(
            children: [
              Chip(
                label: Text(typeText, style: const TextStyle(fontSize: 11)),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
              ),
              if (matchModeText != null) ...[
                const SizedBox(width: 4),
                Chip(
                  label: Text(matchModeText, style: const TextStyle(fontSize: 11)),
                  backgroundColor: context.colorScheme.secondaryContainer,
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                ),
              ],
              const SizedBox(width: 4),
              Chip(
                label: Text(modeText, style: const TextStyle(fontSize: 11)),
                backgroundColor: rule.mode == FilterMode.exclude
                    ? context.colorScheme.errorContainer
                    : context.colorScheme.primaryContainer,
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
              ),
              if (item.isInherited && item.inheritanceLabel != null) ...[
                const SizedBox(width: 4),
                GestureDetector(
                  onTap: item.onInheritedTap,
                  child: Chip(
                    label: Text(item.inheritanceLabel!, style: const TextStyle(fontSize: 10)),
                    backgroundColor: context.colorScheme.surfaceContainerHigh,
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
              if (isPartiallyInactive) ...[
                const SizedBox(width: 4),
                GestureDetector(
                  onTap: () {
                    showInfoDialog(
                      context: context,
                      title: 'Partially inactive'.tl,
                      content: 'Tag rules do not take effect on comic lists that do not contain tags. Keyword rules remain active.'.tl,
                    );
                  },
                  child: Chip(
                    label: Text('Partially inactive'.tl, style: const TextStyle(fontSize: 10)),
                    backgroundColor: context.colorScheme.tertiaryContainer,
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  contentText,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: item.isInherited ? context.colorScheme.onSurface.withValues(alpha: 0.6) : null,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          subtitle: Text(
            scopeText,
            style: TextStyle(
              fontSize: 12,
              color: item.isInherited ? context.colorScheme.onSurface.withValues(alpha: 0.5) : null,
            ),
          ),
          trailing: item.isInherited
              ? IconButton(
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  tooltip: 'Edit'.tl,
                  onPressed: item.onInheritedTap,
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      value: rule.enabled,
                      onChanged: (val) => _toggleRuleEnabled(rule, val),
                    ),
                    PopupMenuButton<String>(
                      onSelected: (val) {
                        if (val == 'edit') {
                          _openAddEditDialog(existingRule: rule);
                        } else if (val == 'delete') {
                          _deleteRule(rule);
                        }
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(value: 'edit', child: Text('Edit'.tl)),
                        PopupMenuItem(value: 'delete', child: Text('Delete'.tl)),
                      ],
                    ),
                  ],
                ),
          onTap: item.isInherited ? item.onInheritedTap : () => _openAddEditDialog(existingRule: rule),
        );

        return AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          color: isHighlighted ? context.colorScheme.primaryContainer : Colors.transparent,
          child: tileContent,
        );
      },
    );
  }
}

class _AddEditRuleDialog extends StatefulWidget {
  final ComicFilterRule? existingRule;
  final FilterContext? defaultContext;
  final String? defaultSourceKey;
  final Function(ComicFilterRule) onSave;

  const _AddEditRuleDialog({
    this.existingRule,
    this.defaultContext,
    this.defaultSourceKey,
    required this.onSave,
  });

  @override
  State<_AddEditRuleDialog> createState() => _AddEditRuleDialogState();
}

class _AddEditRuleDialogState extends State<_AddEditRuleDialog> {
  late FilterRuleType _type;
  late FilterMode _mode;
  late TagMatchMode _matchMode;
  late TextEditingController _patternController;
  late TextEditingController _namespaceController;
  final FocusNode _patternFocusNode = FocusNode();
  String? _selectedSourceKey;
  bool _isAllContexts = true;
  final Set<FilterContext> _selectedContexts = {};
  late bool _enabled;

  Timer? _previewDebounceTimer;
  List<String> _candidateMatches = [];
  int _totalCandidateMatchesCount = 0;
  bool _hasCalculatedCandidates = false;
  final TagMatcher _previewTagMatcher = TagMatcher();

  List<String> _getObservedTaglessContextsForDialog() {
    if (_type != FilterRuleType.tag || _selectedSourceKey == null || _selectedSourceKey!.isEmpty) {
      return [];
    }
    final obs = ComicFilter.instance.listTagObservations;
    final targetContexts = _isAllContexts ? null : _selectedContexts.map((e) => e.name).toList();
    return getObservedNoTagContexts(obs, _selectedSourceKey!, targetContexts: targetContexts);
  }

  @override
  void initState() {
    super.initState();
    final r = widget.existingRule;
    if (r != null) {
      _type = r.type;
      _mode = r.mode;
      _matchMode = r.matchMode;
      _patternController = TextEditingController(text: r.pattern);
      _namespaceController = TextEditingController(text: r.namespace ?? '');
      _selectedSourceKey = r.sourceKey;
      _enabled = r.enabled;
      if (r.contexts == null) {
        _isAllContexts = true;
      } else {
        _isAllContexts = false;
        for (final cName in r.contexts!) {
          final matched = FilterContext.values.where((e) => e.name == cName).firstOrNull;
          if (matched != null) _selectedContexts.add(matched);
        }
      }
    } else {
      _type = FilterRuleType.tag;
      _mode = FilterMode.exclude;
      _matchMode = TagMatchMode.exact;
      _patternController = TextEditingController();
      _namespaceController = TextEditingController();
      _selectedSourceKey = widget.defaultSourceKey;
      _enabled = true;
      if (widget.defaultContext != null) {
        _isAllContexts = false;
        _selectedContexts.add(widget.defaultContext!);
      } else {
        _isAllContexts = true;
      }
    }

    _patternController.addListener(_onInputChanged);
    _namespaceController.addListener(_onInputChanged);
    _scheduleCandidateCalculation();
  }

  void _onInputChanged() {
    _scheduleCandidateCalculation();
    if (mounted) setState(() {});
  }

  void _scheduleCandidateCalculation() {
    _previewDebounceTimer?.cancel();
    _previewDebounceTimer = Timer(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      _calculateCandidates();
    });
  }

  void _calculateCandidates() {
    if (_type != FilterRuleType.tag) {
      if (mounted) {
        setState(() {
          _candidateMatches = [];
          _totalCandidateMatchesCount = 0;
          _hasCalculatedCandidates = false;
        });
      }
      return;
    }

    final rawPattern = _patternController.text.trim();
    if (rawPattern.isEmpty) {
      if (mounted) {
        setState(() {
          _candidateMatches = [];
          _totalCandidateMatchesCount = 0;
          _hasCalculatedCandidates = false;
        });
      }
      return;
    }

    final sKey = _selectedSourceKey;
    final source = sKey != null ? ComicSource.find(sKey) : null;

    Iterable<String> rawCandidates = const [];
    if (sKey != null && sKey.isNotEmpty) {
      if (source?.enableTagsTranslate == true) {
        final list = <String>[];
        TagsTranslation.data.forEach((ns, tagMap) {
          tagMap.forEach((enKey, cnVal) {
            list.add(ns.isNotEmpty ? '$ns:$enKey' : enKey);
          });
        });
        rawCandidates = list;
      } else {
        try {
          final favTags = <String>{};
          final favComics = LocalFavoritesManager().getAllComics();
          for (final c in favComics) {
            if (c.sourceKey == sKey && c.tags.isNotEmpty) {
              favTags.addAll(c.tags);
            }
          }
          rawCandidates = favTags;
        } catch (_) {}
      }
    } else {
      final list = <String>[];
      TagsTranslation.data.forEach((ns, tagMap) {
        tagMap.forEach((enKey, cnVal) {
          list.add(ns.isNotEmpty ? '$ns:$enKey' : enKey);
        });
      });
      rawCandidates = list;
    }

    if (rawCandidates.isEmpty) {
      if (mounted) {
        setState(() {
          _candidateMatches = [];
          _totalCandidateMatchesCount = 0;
          _hasCalculatedCandidates = false;
        });
      }
      return;
    }

    final String effectivePattern;
    final nsTrim = _namespaceController.text.trim();
    if (nsTrim.isNotEmpty && !rawPattern.contains(':')) {
      effectivePattern = '$nsTrim:$rawPattern';
    } else {
      effectivePattern = rawPattern;
    }

    final checkMode = _matchMode == TagMatchMode.exact
        ? TagMatchMode.prefix
        : _matchMode;

    final compiled = _previewTagMatcher.compilePattern(
      effectivePattern,
      sourceKey: sKey,
      matchMode: checkMode,
    );

    final normRulePattern = compiled.normalizedName;
    final matches = <String>[];
    int totalCount = 0;

    int scanned = 0;
    const maxScan = 8000;
    for (final tag in rawCandidates) {
      scanned++;
      if (scanned > maxScan) break;

      if (_matchMode == TagMatchMode.exact) {
        final colonIdx = tag.indexOf(':');
        final tagNs = colonIdx != -1 ? tag.substring(0, colonIdx) : '';
        final tagName = colonIdx != -1 ? tag.substring(colonIdx + 1) : tag;

        if (compiled.hasNamespace) {
          if (colonIdx == -1) continue;
          if (_previewTagMatcher.normalize(tagNs) != compiled.normalizedNamespace) continue;
        }

        final normTag = _previewTagMatcher.normalize(tagName);
        if (normTag == normRulePattern) continue;

        String? normCn;
        if (tagNs.isNotEmpty) {
          final tr = TagsTranslation.data[tagNs]?[tagName];
          if (tr != null && tr.isNotEmpty) normCn = _previewTagMatcher.normalize(tr);
        } else {
          for (final m in TagsTranslation.data.values) {
            if (m.containsKey(tagName)) {
              normCn = _previewTagMatcher.normalize(m[tagName]!);
              break;
            }
          }
        }

        if (normTag.startsWith(normRulePattern) || (normCn != null && normCn.startsWith(normRulePattern))) {
          totalCount++;
          if (matches.length < 8) {
            matches.add(tag);
          }
        }
      } else {
        if (_previewTagMatcher.matchesCompiled([tag], compiled, sourceKey: sKey)) {
          totalCount++;
          if (matches.length < 8) {
            matches.add(tag);
          }
        }
      }
    }

    if (mounted) {
      setState(() {
        _candidateMatches = matches;
        _totalCandidateMatchesCount = totalCount;
        _hasCalculatedCandidates = true;
      });
    }
  }

  @override
  void dispose() {
    _previewDebounceTimer?.cancel();
    _patternController.removeListener(_onInputChanged);
    _namespaceController.removeListener(_onInputChanged);
    _patternController.dispose();
    _namespaceController.dispose();
    _patternFocusNode.dispose();
    super.dispose();
  }

  void _onSourceChanged(String? newSourceKey) {
    setState(() {
      _selectedSourceKey = newSourceKey;
      final defaultNs = resolveDefaultNamespace(newSourceKey, _namespaceController.text);
      if (defaultNs != null) {
        _namespaceController.text = defaultNs;
      }
    });
  }

  Widget? _buildHintBanner() {
    if (_type != FilterRuleType.tag) return null;

    final pattern = _patternController.text.trim();
    final namespace = _namespaceController.text.trim();
    final sKey = _selectedSourceKey;

    // Case 0: S == null or empty ("All Sources")
    if (sKey == null || sKey.isEmpty) {
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: context.colorScheme.tertiaryContainer.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(Icons.info_outline, color: context.colorScheme.tertiary, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'No source selected: Rule will match tags with the same name across all sources (ignoring namespaces). To match female:xxx for E-Hentai specifically, please select the ehentai source.'.tl,
                style: TextStyle(fontSize: 12, color: context.colorScheme.onSurface),
              ),
            ),
          ],
        ),
      );
    }

    // Case 2: S is NOT in listTagsHaveNamespace
    if (!listTagsHaveNamespace.contains(sKey)) {
      if (pattern.contains(':')) {
        final cleanPattern = pattern.substring(pattern.indexOf(':') + 1);
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: context.colorScheme.tertiaryContainer.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(Icons.info_outline, color: context.colorScheme.tertiary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                "Tags in this source's list do not have namespaces. Syntax with namespace (e.g. @a) will not match list items. It is recommended to write as @b".tlParams({
                    'a': pattern,
                    'b': cleanPattern,
                  }),
                  style: TextStyle(fontSize: 12, color: context.colorScheme.onSurface),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () {
                  setState(() {
                    _patternController.text = cleanPattern;
                    _namespaceController.text = '';
                  });
                },
                child: Text('Change to @a'.tlParams({'a': cleanPattern})),
              ),
            ],
          ),
        );
      } else if (namespace.isNotEmpty) {
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: context.colorScheme.tertiaryContainer.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(Icons.info_outline, color: context.colorScheme.tertiary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                "Tags in this source's list do not have namespaces. Filling in namespace will cause rule not to hit.".tl,
                  style: TextStyle(fontSize: 12, color: context.colorScheme.onSurface),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () {
                  setState(() {
                    _namespaceController.text = '';
                  });
                },
                child: Text('Clear Namespace'.tl),
              ),
            ],
          ),
        );
      }
    }

    return null;
  }

  Widget? _buildEHentaiTagHintBanner() {
    if (_type != FilterRuleType.tag || _selectedSourceKey != 'ehentai') {
      return null;
    }

    if (_matchMode != TagMatchMode.exact) {
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: context.colorScheme.tertiaryContainer.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(Icons.info_outline, color: context.colorScheme.tertiary, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'This rule only takes effect in local filtering and will not use site exclusion; E-Hentai lists only display a subset of tags for each comic and may miss matches.'.tl,
                style: TextStyle(fontSize: 12, color: context.colorScheme.onSurface),
              ),
            ),
          ],
        ),
      );
    }

    final nativeExclusionEnabled = appdata.settings['comicFilterNativeExclusion'] as bool? ?? true;
    final hintText = nativeExclusionEnabled
        ? 'E-Hentai lists only display a subset of tags for each comic. Local filtering will miss undisplayed tags. Search page will also use site exclusion syntax; Explore and Category pages can only rely on local filtering.'.tl
        : 'E-Hentai lists only display a subset of tags for each comic. Local filtering will miss undisplayed tags.'.tl;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: context.colorScheme.tertiaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, color: context.colorScheme.tertiary, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              hintText,
              style: TextStyle(fontSize: 12, color: context.colorScheme.onSurface),
            ),
          ),
        ],
      ),
    );
  }

  Widget? _buildShortPatternWarning() {
    if (_type != FilterRuleType.tag || _matchMode == TagMatchMode.exact) {
      return null;
    }
    final pattern = _patternController.text.trim();
    if (pattern.isEmpty) return null;

    final normalized = _previewTagMatcher.normalize(pattern);
    if (normalized.isEmpty) return null;

    final isCjkOrKana = RegExp(r'[\u4e00-\u9fff\u3040-\u30ff]').hasMatch(normalized);
    final minLength = isCjkOrKana ? 2 : 3;
    if (normalized.length < minLength) {
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: context.colorScheme.errorContainer.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: context.colorScheme.error, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Pattern is too short, may match a large number of tags'.tl,
                style: TextStyle(fontSize: 12, color: context.colorScheme.onSurface),
              ),
            ),
          ],
        ),
      );
    }
    return null;
  }

  Widget? _buildExactToPrefixHint() {
    if (_type != FilterRuleType.tag || _matchMode != TagMatchMode.exact) {
      return null;
    }
    final rawPattern = _patternController.text.trim();
    if (rawPattern.contains(':')) return null;

    final normalized = _previewTagMatcher.normalize(rawPattern);
    if (normalized.length < 2) return null;

    if (!_hasCalculatedCandidates || _totalCandidateMatchesCount == 0) {
      return null;
    }

    final ex1 = _candidateMatches.isNotEmpty ? _candidateMatches[0] : '';
    final ex2 = _candidateMatches.length > 1 ? _candidateMatches[1] : '';
    final count = _totalCandidateMatchesCount;

    final String hintMsg;
    if (ex2.isNotEmpty) {
      hintMsg = "Current is exact match, only matches tag '@a'; switch to 'Starts With' or 'Contains' to match @b, @c, etc. (@d tags in total)".tlParams({
        'a': rawPattern,
        'b': ex1,
        'c': ex2,
        'd': count.toString(),
      });
    } else {
      hintMsg = "Current is exact match, only matches tag '@a'; switch to 'Starts With' or 'Contains' to match @b, etc. (@d tags in total)".tlParams({
        'a': rawPattern,
        'b': ex1,
        'd': count.toString(),
      });
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: context.colorScheme.primaryContainer.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.lightbulb_outline, color: context.colorScheme.primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  hintMsg,
                  style: TextStyle(fontSize: 12, color: context.colorScheme.onSurface),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () {
                setState(() {
                  _matchMode = TagMatchMode.prefix;
                });
                _scheduleCandidateCalculation();
              },
              child: Text('Change to Starts With'.tl),
            ),
          ),
        ],
      ),
    );
  }

  Widget? _buildPreviewSection() {
    if (_type != FilterRuleType.tag || _matchMode == TagMatchMode.exact) {
      return null;
    }

    if (!_hasCalculatedCandidates || _candidateMatches.isEmpty) {
      return null;
    }

    final sKey = _selectedSourceKey;
    final isNoSource = sKey == null || sKey.isEmpty;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: context.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Matched tags preview (@a/@b):'.tlParams({
                  'a': _candidateMatches.length.toString(),
                  'b': _totalCandidateMatchesCount.toString(),
                }),
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
              ),
              if (isNoSource) ...[
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '(For reference only, actual tags may differ by source)'.tl,
                    style: TextStyle(fontSize: 11, color: context.colorScheme.outline),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: _candidateMatches.map((t) {
              return Chip(
                label: Text(t, style: const TextStyle(fontSize: 11)),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sources = ComicSource.all();
    final hintBanner = _buildHintBanner();
    final ehentaiHintBanner = _buildEHentaiTagHintBanner();
    final shortPatternWarning = _buildShortPatternWarning();
    final exactToPrefixHint = _buildExactToPrefixHint();
    final previewSection = _buildPreviewSection();

    final screenMaxHeight = MediaQuery.of(context).size.height * 0.6;
    return ContentDialog(
      title: widget.existingRule == null ? 'Add Filter Rule'.tl : 'Edit Filter Rule'.tl,
      content: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: screenMaxHeight),
        child: SingleChildScrollView(
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_getObservedTaglessContextsForDialog().isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: context.colorScheme.tertiaryContainer.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline, color: context.colorScheme.tertiary, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Observed that @a lists for this source do not contain tags. Tag rules will not take effect here. Keyword rules (matching title) remain active.'.tlParams({
                          'a': _getObservedTaglessContextsForDialog().map((cName) {
                            final ctx = FilterContext.values.where((e) => e.name == cName).firstOrNull;
                            if (ctx != null) return filterContextToLabel(ctx);
                            return cName;
                          }).join('、'),
                        }),
                        style: TextStyle(fontSize: 12, color: context.colorScheme.onSurface),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (ehentaiHintBanner != null) ehentaiHintBanner,
            if (hintBanner != null) hintBanner,
            // Rule Type
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Text('Rule Type:'.tl),
                ChoiceChip(
                  label: Text('Tag'.tl),
                  selected: _type == FilterRuleType.tag,
                  onSelected: (selected) {
                    if (selected) setState(() => _type = FilterRuleType.tag);
                  },
                ),
                ChoiceChip(
                  label: Text('Keyword'.tl),
                  selected: _type == FilterRuleType.keyword,
                  onSelected: (selected) {
                    if (selected) {
                      setState(() {
                        _type = FilterRuleType.keyword;
                        _mode = FilterMode.exclude; // Include not allowed for keywords
                      });
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            // Match Mode (only for Tag rules)
            if (_type == FilterRuleType.tag) ...[
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Text('Match Mode:'.tl),
                  ChoiceChip(
                    label: Text('Exact'.tl),
                    selected: _matchMode == TagMatchMode.exact,
                    onSelected: (selected) {
                      if (selected) {
                        setState(() => _matchMode = TagMatchMode.exact);
                        _scheduleCandidateCalculation();
                      }
                    },
                  ),
                  ChoiceChip(
                    label: Text('Starts With'.tl),
                    selected: _matchMode == TagMatchMode.prefix,
                    onSelected: (selected) {
                      if (selected) {
                        setState(() => _matchMode = TagMatchMode.prefix);
                        _scheduleCandidateCalculation();
                      }
                    },
                  ),
                  ChoiceChip(
                    label: Text('Contains'.tl),
                    selected: _matchMode == TagMatchMode.contains,
                    onSelected: (selected) {
                      if (selected) {
                        setState(() => _matchMode = TagMatchMode.contains);
                        _scheduleCandidateCalculation();
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            // Rule Mode
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                Text('Mode:'.tl),
                ChoiceChip(
                  label: Text('Exclude'.tl),
                  selected: _mode == FilterMode.exclude,
                  onSelected: (selected) {
                    if (selected) setState(() => _mode = FilterMode.exclude);
                  },
                ),
                ChoiceChip(
                  label: Text('Include (Only Show)'.tl),
                  selected: _mode == FilterMode.include,
                  onSelected: _type == FilterRuleType.keyword
                      ? null
                      : (selected) {
                          if (selected) {
                            setState(() => _mode = FilterMode.include);
                            context.showMessage(
                              message: 'Note: Some comic sources do not contain tags in lists.'.tl,
                            );
                          }
                        },
                ),
              ],
            ),
            const SizedBox(height: 12),
            // Pattern input with autocomplete if tag type
            if (_type == FilterRuleType.tag)
              RawAutocomplete<TagSuggestion>(
                textEditingController: _patternController,
                focusNode: _patternFocusNode,
                optionsBuilder: (TextEditingValue textEditingValue) {
                  final query = textEditingValue.text.trim();
                  if (query.isEmpty) {
                    return const Iterable<TagSuggestion>.empty();
                  }
                  return findTagSuggestions(
                    query: query,
                    sourceKey: _selectedSourceKey,
                    includeSynonyms: true,
                    limit: 20,
                  );
                },
                displayStringForOption: (TagSuggestion option) =>
                    option.rawInputMatchedTag,
                fieldViewBuilder:
                    (context, controller, focusNode, onEditingComplete) {
                  return TextField(
                    controller: controller,
                    focusNode: focusNode,
                    decoration: InputDecoration(
                      labelText: 'Tag Pattern'.tl,
                      hintText: 'e.g. romance'.tl,
                      border: const OutlineInputBorder(),
                    ),
                  );
                },
                optionsViewBuilder: (context, onSelected, options) {
                  return Align(
                    alignment: Alignment.topLeft,
                    child: Material(
                      elevation: 4,
                      borderRadius: BorderRadius.circular(8),
                      child: ConstrainedBox(
                        constraints:
                            const BoxConstraints(maxHeight: 220, maxWidth: 360),
                        child: ListView.builder(
                          padding: EdgeInsets.zero,
                          shrinkWrap: true,
                          itemCount: options.length,
                          itemBuilder: (context, index) {
                            final option = options.elementAt(index);
                            final hasCN = option.chineseName != null &&
                                option.chineseName!.isNotEmpty &&
                                option.chineseName != option.englishName;
                            final mainText = hasCN
                                ? '${option.chineseName} · ${option.englishName}'
                                : option.englishName;

                            return ListTile(
                              dense: true,
                              title: Text(
                                mainText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (option.occurrenceCount > 1)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 4),
                                      child: Text(
                                        '(${option.occurrenceCount})',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: context.colorScheme.outline,
                                        ),
                                      ),
                                    ),
                                  if (option.namespace != null &&
                                      option.namespace!.isNotEmpty)
                                    Chip(
                                      label: Text(
                                        option.namespace!,
                                        style: const TextStyle(fontSize: 10),
                                      ),
                                      padding: EdgeInsets.zero,
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                ],
                              ),
                              onTap: () {
                                final isEHentai = _selectedSourceKey != null &&
                                    listTagsHaveNamespace
                                        .contains(_selectedSourceKey);
                                if (isEHentai) {
                                  _patternController.text =
                                      option.rawInputMatchedTag;
                                  _namespaceController.text =
                                      option.namespace ?? '';
                                } else {
                                  _patternController.text =
                                      option.rawInputMatchedTag;
                                  _namespaceController.text = '';
                                }
                                onSelected(option);
                              },
                            );
                          },
                        ),
                      ),
                    ),
                  );
                },
              )
            else
              TextField(
                controller: _patternController,
                decoration: InputDecoration(
                  labelText: _type == FilterRuleType.keyword
                      ? 'Keyword Pattern'.tl
                      : 'Tag Pattern'.tl,
                  border: const OutlineInputBorder(),
                ),
              ),
            const SizedBox(height: 12),
            // Namespace input (Optional)
            if (_type == FilterRuleType.tag) ...[
              TextField(
                controller: _namespaceController,
                decoration: InputDecoration(
                  labelText: 'Namespace (Optional)'.tl,
                  hintText: 'e.g. female, parody'.tl,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (shortPatternWarning != null) shortPatternWarning,
            if (exactToPrefixHint != null) exactToPrefixHint,
            if (previewSection != null) previewSection,
            // Source Key Select
            Row(
              children: [
                Text('Source:'.tl),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButton<String?>(
                    value: _selectedSourceKey,
                    isExpanded: true,
                    items: [
                      DropdownMenuItem<String?>(
                        value: null,
                        child: Text('All Sources'.tl),
                      ),
                      ...sources.map((s) => DropdownMenuItem<String?>(
                            value: s.key,
                            child: Text(s.name),
                          )),
                    ],
                    onChanged: _onSourceChanged,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // Contexts Selection
            Text('Applies to Contexts:'.tl, style: const TextStyle(fontWeight: FontWeight.bold)),
            CheckboxListTile(
              title: Text('All Contexts'.tl),
              value: _isAllContexts,
              dense: true,
              onChanged: (val) {
                if (val == true) {
                  setState(() {
                    _isAllContexts = true;
                    _selectedContexts.clear();
                  });
                }
              },
            ),
            if (!_isAllContexts)
              Wrap(
                spacing: 6,
                children: FilterContext.values.map((ctx) {
                  final isSelected = _selectedContexts.contains(ctx);
                  return FilterChip(
                    label: Text(filterContextToLabel(ctx)),
                    selected: isSelected,
                    onSelected: (selected) {
                      setState(() {
                        if (selected) {
                          _selectedContexts.add(ctx);
                        } else {
                          _selectedContexts.remove(ctx);
                        }
                      });
                    },
                  );
                }).toList(),
              ),
            const SizedBox(height: 12),
            SwitchListTile(
              title: Text('Enable Rule'.tl),
              value: _enabled,
              dense: true,
              onChanged: (val) => setState(() => _enabled = val),
            ),
          ],
        ),
      ),
      ),
      actions: [
        Button.outlined(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel'.tl),
        ),
        Button.filled(
          onPressed: () {
            var pattern = _patternController.text.trim();
            if (pattern.isEmpty) {
              context.showMessage(message: 'Pattern cannot be empty'.tl);
              return;
            }

            var nsTrim = _namespaceController.text.trim();

            final isEHentai = _selectedSourceKey != null &&
                listTagsHaveNamespace.contains(_selectedSourceKey);
            if (isEHentai && pattern.contains(':') && nsTrim.isEmpty) {
              final colonIdx = pattern.indexOf(':');
              nsTrim = pattern.substring(0, colonIdx).trim();
              pattern = pattern.substring(colonIdx + 1).trim();
              _namespaceController.text = nsTrim;
              _patternController.text = pattern;
            }

            final finalNs = nsTrim.isEmpty ? null : nsTrim;
            final contextsList = _isAllContexts
                ? null
                : _selectedContexts.map((c) => c.name).toList();

            final newRule = ComicFilterRule(
              id: widget.existingRule?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
              type: _type,
              mode: _mode,
              matchMode: _type == FilterRuleType.tag ? _matchMode : TagMatchMode.exact,
              pattern: pattern,
              namespace: finalNs,
              sourceKey: _selectedSourceKey,
              contexts: contextsList,
              enabled: _enabled,
              createdAt: widget.existingRule?.createdAt,
            );

            widget.onSave(newRule);
            Navigator.of(context).pop();
          },
          child: Text('Save'.tl),
        ),
      ],
    );
  }
}

/// Helper function to push ContentFilterPage with initial options.
void openContentFilterPage(
  BuildContext context, {
  FilterContext? initialContext,
  String? initialSourceKey,
}) {
  final page = ContentFilterPage(
    initialContext: initialContext,
    initialSourceKey: initialSourceKey,
  );

  final isWide = MediaQuery.of(context).size.width > 600 || App.isDesktop;
  if (initialContext != null && isWide) {
    showDialog(
      context: context,
      builder: (dialogContext) {
        final screenHeight = MediaQuery.of(dialogContext).size.height;
        return Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          clipBehavior: Clip.none,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 720,
              maxHeight: screenHeight * 0.85 < 680 ? screenHeight * 0.85 : 680,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: page,
            ),
          ),
        );
      },
    );
  } else {
    final navContext = App.rootNavigatorKey.currentContext ?? context;
    navContext.to(() => page);
  }
}
