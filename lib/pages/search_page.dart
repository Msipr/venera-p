import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sliver_tools/sliver_tools.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/event_manager.dart';
import 'package:venera/foundation/global_state.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tag_suggestions.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/pages/settings/content_filter_page.dart';
import 'package:venera/utils/app_links.dart';
import 'package:venera/utils/ext.dart';
import 'package:venera/utils/tags_translation.dart';
import 'package:venera/utils/translations.dart';

import 'comic_source_page.dart';

class _SearchEventEntry {
  final EventRecord event;
  final String query;
  final String sourceKey;
  final List<String> options;
  final bool isAggregated;

  _SearchEventEntry({
    required this.event,
    required this.query,
    required this.sourceKey,
    required this.options,
    required this.isAggregated,
  });

  bool matches(_SearchEventEntry other) {
    if (query != other.query) return false;
    if (sourceKey != other.sourceKey) return false;
    if (isAggregated != other.isAggregated) return false;
    if (options.length != other.options.length) return false;
    for (int i = 0; i < options.length; i++) {
      if (options[i] != other.options[i]) return false;
    }
    return true;
  }
}

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  late final SearchBarController controller;

  late List<String> searchSources;

  String searchTarget = "";

  SearchPageData get currentSearchPageData =>
      ComicSource.find(searchTarget)!.searchPageData!;

  bool aggregatedSearch = false;

  var focusNode = FocusNode();

  var options = <String>[];

  bool _favoritesExpanded = true;
  bool _historyExpanded = true;
  bool _eventsExpanded = true;

  List<_SearchEventEntry> _searchEventEntries = [];
  Timer? _debounceTimer;
  bool _isRefreshingEvents = false;

  void update() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    findSearchSources();
    var defaultSearchTarget = appdata.settings['defaultSearchTarget'];
    if (defaultSearchTarget == "_aggregated_") {
      aggregatedSearch = true;
    } else if (defaultSearchTarget != null &&
        searchSources.contains(defaultSearchTarget)) {
      searchTarget = defaultSearchTarget;
    }
    controller = SearchBarController(onSearch: search);
    appdata.settings.addListener(updateSearchSourcesIfNeeded);

    EventManager().addListener(_onEventManagerUpdated);
    _loadSearchEvents();
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    EventManager().removeListener(_onEventManagerUpdated);
    focusNode.dispose();
    appdata.settings.removeListener(updateSearchSourcesIfNeeded);
    super.dispose();
  }

  void _onEventManagerUpdated() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 300), () {
      if (mounted) {
        _loadSearchEvents();
      }
    });
  }

  Future<void> _loadSearchEvents() async {
    if (_isRefreshingEvents) return;
    _isRefreshingEvents = true;

    final deduplicated = <_SearchEventEntry>[];
    int offset = 0;
    const batchSize = 100;
    const maxFetched = 300;
    int totalFetched = 0;

    try {
      while (deduplicated.length < 15 && totalFetched < maxFetched) {
        final events = await EventManager().getEvents(
          limit: batchSize,
          offset: offset,
          type: 'SEARCH',
        );
        if (events.isEmpty) break;

        totalFetched += events.length;
        offset += events.length;

        for (final event in events) {
          final meta = event.metadata ?? const <String, dynamic>{};
          final query = (meta['query'] ?? meta['text'] ?? '').toString().trim();
          if (query.isEmpty) continue;

          final aggregated = meta['aggregated'] == true;
          final source = (meta['source'] ?? meta['sourceKey'] ?? '').toString();
          final rawOptions = meta['options'];
          final optionsList = <String>[];
          if (rawOptions is List) {
            for (final opt in rawOptions) {
              optionsList.add(opt.toString());
            }
          }

          final entry = _SearchEventEntry(
            event: event,
            query: query,
            sourceKey: source,
            options: optionsList,
            isAggregated: aggregated,
          );

          final exists = deduplicated.any((e) => e.matches(entry));
          if (!exists) {
            deduplicated.add(entry);
            if (deduplicated.length >= 15) break;
          }
        }

        if (events.length < batchSize) break;
      }

      if (mounted) {
        setState(() {
          _searchEventEntries = deduplicated;
        });
      }
    } finally {
      _isRefreshingEvents = false;
    }
  }

  bool _isSourceAvailable(String sourceKey, bool isAggregated) {
    if (isAggregated) return true;
    final source = ComicSource.find(sourceKey);
    if (source == null) return false;
    if (source.searchPageData == null) return false;
    return searchSources.contains(sourceKey);
  }

  void _performSearchWithState({
    required String query,
    required String sourceKey,
    required List<String> options,
    required bool isAggregated,
  }) {
    if (!isAggregated && !_isSourceAvailable(sourceKey, isAggregated)) {
      context.showMessage(message: "该源不可用".tl);
      return;
    }

    controller.text = query;
    aggregatedSearch = isAggregated;
    if (!isAggregated) {
      searchTarget = sourceKey;
      this.options = List.from(options);
    }
    update();

    if (appdata.settings['eventsEnabled'] != false && query.isNotEmpty) {
      EventManager().recordEvent(
        'SEARCH',
        metadata: {
          'query': query,
          'aggregated': isAggregated,
          'options': List<String>.from(options),
          'source': sourceKey,
        },
      );
    }

    if (isAggregated) {
      TabRouter.openAggregatedSearch(
        keyword: query,
        fallbackContext: context,
      );
    } else {
      TabRouter.openSearch(
        text: query,
        sourceKey: sourceKey,
        options: List<String>.from(options),
        fallbackContext: context,
      );
    }
  }

  void search([String? text]) {
    final query = (text ?? controller.text).trim();
    if (appdata.settings['eventsEnabled'] != false && query.isNotEmpty) {
      EventManager().recordEvent(
        'SEARCH',
        metadata: {
          'query': query,
          'aggregated': aggregatedSearch,
          'options': List<String>.from(options),
          'source': searchTarget,
        },
      );
    }

    if (aggregatedSearch) {
      TabRouter.openAggregatedSearch(keyword: query, fallbackContext: context);
    } else {
      TabRouter.openSearch(
        text: query,
        sourceKey: searchTarget,
        options: List<String>.from(options),
        fallbackContext: context,
      );
    }
    update();
  }

  void _addFavoriteFromParameters({
    required String query,
    required String sourceKey,
    required List<String> options,
    required bool isAggregated,
  }) {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) {
      context.showMessage(message: "搜索内容不能为空".tl);
      return;
    }

    final result = appdata.addSearchFavorite(
      query: cleanQuery,
      sourceKey: sourceKey,
      options: options,
      isAggregated: isAggregated,
    );

    switch (result) {
      case SearchFavoriteAddResult.added:
        context.showMessage(message: "已添加收藏".tl);
        break;
      case SearchFavoriteAddResult.updated:
        context.showMessage(message: "已存在相同收藏，已移至顶部".tl);
        break;
      case SearchFavoriteAddResult.limitReached:
        context.showMessage(message: "收藏已达上限,请先删除".tl);
        break;
    }
    setState(() {});
  }

  void _showRenameFavoriteDialog(SearchFavoriteItem item) {
    final textController = TextEditingController(text: item.alias ?? item.query);
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text("Rename".tl),
          content: TextField(
            controller: textController,
            autofocus: true,
            decoration: InputDecoration(
              hintText: "Enter alias".tl,
              labelText: "Alias".tl,
            ),
          ),
          actions: [
            TextButton(
              child: Text("Cancel".tl),
              onPressed: () => Navigator.of(dialogContext).pop(),
            ),
            FilledButton(
              child: Text("Save".tl),
              onPressed: () {
                appdata.updateSearchFavoriteAlias(item.id, textController.text);
                Navigator.of(dialogContext).pop();
                setState(() {});
              },
            ),
          ],
        );
      },
    );
  }

  String _getSubtitleText({
    required String query,
    required String sourceKey,
    required List<String> options,
    required bool isAggregated,
    required bool hasAlias,
  }) {
    final parts = <String>[];
    if (hasAlias) {
      parts.add(query);
    }

    if (isAggregated) {
      parts.add("Aggregated Search".tl);
    } else {
      final source = ComicSource.find(sourceKey);
      final sourceName =
          source?.name ?? (sourceKey.isEmpty ? "Unknown".tl : sourceKey);
      parts.add(sourceName);

      if (source != null && source.searchPageData != null) {
        final searchOpts = source.searchPageData!.searchOptions ?? [];
        final optDisplayList = <String>[];
        for (int i = 0; i < options.length && i < searchOpts.length; i++) {
          final optDef = searchOpts[i];
          final val = options[i];
          if (optDef.type == 'select' || optDef.type == 'dropdown') {
            final label = optDef.options[val];
            if (label != null && label.isNotEmpty) {
              optDisplayList.add(label.ts(sourceKey));
            }
          } else if (optDef.type == 'multi-select') {
            try {
              final list = jsonDecode(val) as List;
              final selectedLabels = list
                  .map(
                    (e) =>
                        optDef.options[e.toString()]?.ts(sourceKey) ??
                        e.toString(),
                  )
                  .where((e) => e.isNotEmpty)
                  .join('/');
              if (selectedLabels.isNotEmpty) {
                optDisplayList.add(selectedLabels);
              }
            } catch (_) {}
          }
        }
        if (optDisplayList.isNotEmpty) {
          parts.add(optDisplayList.join(', '));
        }
      } else if (options.isNotEmpty) {
        parts.add(options.join(', '));
      }
    }

    return parts.join(' • ');
  }

  String _formatTime(int timeMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(timeMs).toLocal();
    final now = DateTime.now();
    final hour = dt.hour.toString().padLeft(2, '0');
    final minute = dt.minute.toString().padLeft(2, '0');
    if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
      return '$hour:$minute';
    } else {
      final month = dt.month.toString().padLeft(2, '0');
      final day = dt.day.toString().padLeft(2, '0');
      return '$month-$day $hour:$minute';
    }
  }

  var suggestions = <Pair<String, TranslationType>>[];

  bool canHandleUrl(String text) {
    if (!text.isURL) return false;
    for (var source in ComicSource.all()) {
      if (source.linkHandler != null) {
        var uri = Uri.parse(text);
        if (source.linkHandler!.domains.contains(uri.host)) {
          return true;
        }
      }
    }
    return false;
  }

  void findSuggestions() {
    var suggestions = this.suggestions;

    suggestions.clear();

    if (canHandleUrl(controller.text)) {
      suggestions.add(Pair("**URL**", TranslationType.other));
    } else {
      var text = controller.text;

      for (var comicSource in ComicSource.all()) {
        if (comicSource.idMatcher?.hasMatch(text) ?? false) {
          suggestions.add(
            Pair("**${comicSource.key}**", TranslationType.other),
          );
        }
      }
    }

    if (!ComicSource.find(searchTarget)!.enableTagsSuggestions) {
      update();
      return;
    }

    final matchedList = findTagSuggestions(
      query: controller.text,
      sourceKey: searchTarget,
      limit: 100,
    );

    for (final item in matchedList) {
      if (suggestions.length > 100) break;
      final type = TranslationType.values
              .where((e) => e.name == item.namespace)
              .firstOrNull ??
          TranslationType.other;
      suggestions.add(Pair(item.rawInputMatchedTag, type));
    }

    update();
  }

  void findSearchSources() {
    var all = ComicSource.all()
        .where((e) => e.searchPageData != null)
        .map((e) => e.key)
        .toList();
    var settings = (appdata.settings['searchSources'] as List?) ?? [];
    var sources = <String>[];
    for (var source in settings) {
      if (all.contains(source)) {
        sources.add(source);
      }
    }
    searchSources = sources;
    if (!searchSources.contains(searchTarget)) {
      searchTarget = searchSources.firstOrNull ?? "";
    }
  }

  void updateSearchSourcesIfNeeded() {
    var old = searchSources;
    findSearchSources();
    if (old.isEqualTo(searchSources)) {
      return;
    }
    setState(() {});
  }

  void manageSearchSources() {
    showPopUpWidget(App.rootContext, setSearchSourcesWidget());
  }

  Widget buildEmpty() {
    var msg = "No Search Sources".tl;
    msg += '\n';
    VoidCallback onTap;
    if (ComicSource.isEmpty) {
      msg += "Please add some sources".tl;
      onTap = () {
        context.to(() => ComicSourcePage());
      };
    } else {
      msg += "Please check your settings".tl;
      onTap = manageSearchSources;
    }
    return NetworkError(
      message: msg,
      retry: onTap,
      withAppbar: true,
      buttonText: "Manage".tl,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (searchSources.isEmpty) {
      return buildEmpty();
    }
    return Scaffold(
      body: SmoothCustomScrollView(slivers: buildSlivers().toList()),
    );
  }

  Iterable<Widget> buildSlivers() sync* {
    yield SliverSearchBar(
      controller: controller,
      onChanged: (s) {
        findSuggestions();
      },
      focusNode: focusNode,
      action: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.filter_alt_outlined),
            tooltip: "Page Filter Settings".tl,
            onPressed: () {
              openContentFilterPage(
                context,
                initialContext: FilterContext.search,
                initialSourceKey: aggregatedSearch ? null : searchTarget,
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.star_outline),
            tooltip: "Favorite".tl,
            onPressed: () {
              _addFavoriteFromParameters(
                query: controller.text,
                sourceKey: searchTarget,
                options: options,
                isAggregated: aggregatedSearch,
              );
            },
          ),
        ],
      ),
    );
    if (suggestions.isNotEmpty) {
      yield buildSuggestions(context);
    } else {
      yield buildSearchTarget();
      yield SliverAnimatedPaintExtent(
        duration: const Duration(milliseconds: 200),
        child: buildSearchOptions(),
      );
      yield buildFavoritesSection();
      yield buildHistorySection();
      yield buildEventsSection();
    }
  }

  Widget buildSearchTarget() {
    var sources = searchSources.map((e) => ComicSource.find(e)!).toList();
    return SliverToBoxAdapter(
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.search),
              title: Text("Search in".tl),
              trailing: IconButton(
                icon: const Icon(Icons.settings),
                onPressed: manageSearchSources,
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: sources.map((e) {
                return OptionChip(
                  text: e.name,
                  isSelected: searchTarget == e.key || aggregatedSearch,
                  onTap: () {
                    if (aggregatedSearch) return;
                    setState(() {
                      searchTarget = e.key;
                      useDefaultOptions();
                    });
                  },
                );
              }).toList(),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text("Aggregated Search".tl),
              leading: Checkbox(
                value: aggregatedSearch,
                onChanged: (value) {
                  setState(() {
                    aggregatedSearch = value ?? false;
                  });
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void useDefaultOptions() {
    final searchOptions = currentSearchPageData.searchOptions ?? [];
    options = searchOptions.map((e) => e.defaultValue).toList();
  }

  Widget buildSearchOptions() {
    if (aggregatedSearch) {
      return const SliverToBoxAdapter(child: SizedBox());
    }

    var children = <Widget>[];

    final searchOptions = currentSearchPageData.searchOptions ?? [];
    if (searchOptions.length != options.length) {
      useDefaultOptions();
    }
    if (searchOptions.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox());
    }
    for (int i = 0; i < searchOptions.length; i++) {
      final option = searchOptions[i];
      children.add(
        SearchOptionWidget(
          option: option,
          value: options[i],
          onChanged: (value) {
            options[i] = value;
            update();
          },
          sourceKey: searchTarget,
        ),
      );
    }

    return SliverToBoxAdapter(
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    );
  }

  Widget buildFavoritesSection() {
    final favorites = appdata.searchFavorites;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ListTile(
            leading: const Icon(Icons.star),
            contentPadding: EdgeInsets.zero,
            title: Text("Search Favorites".tl),
            trailing: IconButton(
              icon: Icon(
                _favoritesExpanded ? Icons.expand_less : Icons.expand_more,
              ),
              onPressed: () {
                setState(() {
                  _favoritesExpanded = !_favoritesExpanded;
                });
              },
            ),
            onTap: () {
              setState(() {
                _favoritesExpanded = !_favoritesExpanded;
              });
            },
          ),
        ),
        if (_favoritesExpanded)
          if (favorites.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  "No search favorites".tl,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.outline,
                    fontSize: 13,
                  ),
                ),
              ),
            )
          else
            SliverList(
              delegate: SliverChildBuilderDelegate((context, index) {
                final item = favorites[index];
                return buildFavoriteItem(item);
              }, childCount: favorites.length),
            ),
      ],
    ).sliverPaddingHorizontal(16);
  }

  Widget buildFavoriteItem(SearchFavoriteItem item) {
    final hasAlias = item.alias != null && item.alias!.trim().isNotEmpty;
    final title = hasAlias ? item.alias! : item.query;
    final subtitle = _getSubtitleText(
      query: item.query,
      sourceKey: item.sourceKey,
      options: item.options,
      isAggregated: item.isAggregated,
      hasAlias: hasAlias,
    );

    void showMenu(Offset offset) {
      showMenuX(context, offset, [
        MenuEntry(
          icon: Icons.copy,
          text: 'Copy'.tl,
          onClick: () {
            Clipboard.setData(ClipboardData(text: item.query));
          },
        ),
        MenuEntry(
          icon: Icons.edit,
          text: 'Rename'.tl,
          onClick: () {
            _showRenameFavoriteDialog(item);
          },
        ),
        MenuEntry(
          icon: Icons.delete,
          text: 'Delete'.tl,
          onClick: () {
            appdata.removeSearchFavorite(item.id);
            setState(() {});
          },
        ),
      ]);
    }

    return Builder(
      builder: (context) {
        return InkWell(
          onTap: () {
            _performSearchWithState(
              query: item.query,
              sourceKey: item.sourceKey,
              options: item.options,
              isAggregated: item.isAggregated,
            );
          },
          onLongPress: () {
            final renderBox = context.findRenderObject() as RenderBox?;
            if (renderBox == null) return;
            final offset = renderBox.localToGlobal(Offset.zero);
            showMenu(
              Offset(
                offset.dx + renderBox.size.width / 2 - 121,
                offset.dy + renderBox.size.height - 8,
              ),
            );
          },
          onSecondaryTapUp: (details) {
            showMenu(details.globalPosition);
          },
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: context.colorScheme.primary,
                  width: 2,
                ),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: ts.s14.copyWith(fontWeight: FontWeight.w500),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (subtitle.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: context.colorScheme.outline,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
          ),
        ).paddingBottom(8).paddingHorizontal(4);
      },
    );
  }

  Widget buildHistorySection() {
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ListTile(
            leading: const Icon(Icons.history),
            contentPadding: EdgeInsets.zero,
            title: Text("Search History".tl),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flyout(
                  flyoutBuilder: (context) {
                    return FlyoutContent(
                      title: "Clear Search History".tl,
                      actions: [
                        FilledButton(
                          child: Text("Clear".tl),
                          onPressed: () {
                            appdata.clearSearchHistory();
                            context.pop();
                            setState(() {});
                          },
                        ),
                      ],
                    );
                  },
                  child: Builder(
                    builder: (context) {
                      return Tooltip(
                        message: "Clear".tl,
                        child: IconButton(
                          icon: const Icon(Icons.clear_all),
                          onPressed: () {
                            context
                                .findAncestorStateOfType<FlyoutState>()
                                !.show();
                          },
                        ),
                      );
                    },
                  ),
                ),
                IconButton(
                  icon: Icon(
                    _historyExpanded ? Icons.expand_less : Icons.expand_more,
                  ),
                  onPressed: () {
                    setState(() {
                      _historyExpanded = !_historyExpanded;
                    });
                  },
                ),
              ],
            ),
            onTap: () {
              setState(() {
                _historyExpanded = !_historyExpanded;
              });
            },
          ),
        ),
        if (_historyExpanded)
          if (appdata.searchHistory.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  "No search history".tl,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.outline,
                    fontSize: 13,
                  ),
                ),
              ),
            )
          else
            SliverList(
              delegate: SliverChildBuilderDelegate((context, index) {
                return buildHistoryItem(index);
              }, childCount: appdata.searchHistory.length),
            ),
      ],
    ).sliverPaddingHorizontal(16);
  }

  Widget buildHistoryItem(int index) {
    final keyword = appdata.searchHistory[index];

    void showMenu(Offset offset) {
      showMenuX(context, offset, [
        MenuEntry(
          icon: Icons.copy,
          text: 'Copy'.tl,
          onClick: () {
            Clipboard.setData(ClipboardData(text: keyword));
          },
        ),
        MenuEntry(
          icon: Icons.star_outline,
          text: 'Favorite'.tl,
          onClick: () {
            _addFavoriteFromParameters(
              query: keyword,
              sourceKey: searchTarget,
              options: options,
              isAggregated: aggregatedSearch,
            );
          },
        ),
        MenuEntry(
          icon: Icons.delete,
          text: 'Delete'.tl,
          onClick: () {
            appdata.removeSearchHistory(keyword);
            appdata.saveData();
            setState(() {});
          },
        ),
      ]);
    }

    return Builder(
      builder: (context) {
        return InkWell(
          onTap: () {
            search(keyword);
          },
          onLongPress: () {
            final renderBox = context.findRenderObject() as RenderBox?;
            if (renderBox == null) return;
            final offset = renderBox.localToGlobal(Offset.zero);
            showMenu(
              Offset(
                offset.dx + renderBox.size.width / 2 - 121,
                offset.dy + renderBox.size.height - 8,
              ),
            );
          },
          onSecondaryTapUp: (details) {
            showMenu(details.globalPosition);
          },
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: context.colorScheme.outlineVariant,
                  width: 2,
                ),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(
              keyword,
              style: ts.s14,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ).paddingBottom(8).paddingHorizontal(4);
      },
    );
  }

  Widget buildEventsSection() {
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ListTile(
            leading: const Icon(Icons.bolt),
            contentPadding: EdgeInsets.zero,
            title: Text("Recent Search Events".tl),
            trailing: IconButton(
              icon: Icon(
                _eventsExpanded ? Icons.expand_less : Icons.expand_more,
              ),
              onPressed: () {
                setState(() {
                  _eventsExpanded = !_eventsExpanded;
                });
              },
            ),
            onTap: () {
              setState(() {
                _eventsExpanded = !_eventsExpanded;
              });
            },
          ),
        ),
        if (_eventsExpanded)
          if (_searchEventEntries.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  "No search events".tl,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.outline,
                    fontSize: 13,
                  ),
                ),
              ),
            )
          else
            SliverList(
              delegate: SliverChildBuilderDelegate((context, index) {
                final entry = _searchEventEntries[index];
                return buildEventItem(entry);
              }, childCount: _searchEventEntries.length),
            ),
      ],
    ).sliverPaddingHorizontal(16);
  }

  Widget buildEventItem(_SearchEventEntry entry) {
    final subtitle =
        '${_getSubtitleText(query: entry.query, sourceKey: entry.sourceKey, options: entry.options, isAggregated: entry.isAggregated, hasAlias: false)} • ${_formatTime(entry.event.time)}';

    void showMenu(Offset offset) {
      showMenuX(context, offset, [
        MenuEntry(
          icon: Icons.copy,
          text: 'Copy'.tl,
          onClick: () {
            Clipboard.setData(ClipboardData(text: entry.query));
          },
        ),
        MenuEntry(
          icon: Icons.star_outline,
          text: 'Favorite'.tl,
          onClick: () {
            _addFavoriteFromParameters(
              query: entry.query,
              sourceKey: entry.sourceKey,
              options: entry.options,
              isAggregated: entry.isAggregated,
            );
          },
        ),
      ]);
    }

    return Builder(
      builder: (context) {
        return InkWell(
          onTap: () {
            _performSearchWithState(
              query: entry.query,
              sourceKey: entry.sourceKey,
              options: entry.options,
              isAggregated: entry.isAggregated,
            );
          },
          onLongPress: () {
            final renderBox = context.findRenderObject() as RenderBox?;
            if (renderBox == null) return;
            final offset = renderBox.localToGlobal(Offset.zero);
            showMenu(
              Offset(
                offset.dx + renderBox.size.width / 2 - 121,
                offset.dy + renderBox.size.height - 8,
              ),
            );
          },
          onSecondaryTapUp: (details) {
            showMenu(details.globalPosition);
          },
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: context.colorScheme.secondary,
                  width: 2,
                ),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        entry.query,
                        style: ts.s14.copyWith(fontWeight: FontWeight.w500),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (subtitle.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            subtitle,
                            style: TextStyle(
                              fontSize: 12,
                              color: context.colorScheme.outline,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.star_outline, size: 18),
                  tooltip: "Favorite".tl,
                  onPressed: () {
                    _addFavoriteFromParameters(
                      query: entry.query,
                      sourceKey: entry.sourceKey,
                      options: entry.options,
                      isAggregated: entry.isAggregated,
                    );
                  },
                ),
              ],
            ),
          ),
        ).paddingBottom(8).paddingHorizontal(4);
      },
    );
  }

  Widget buildSuggestions(BuildContext context) {
    bool check(String text, String key, String value) {
      if (text.removeAllBlank == "") {
        return false;
      }
      if (key.length >= text.length && key.substring(0, text.length) == text ||
          (key.contains(" ") &&
              key.split(" ").last.length >= text.length &&
              key.split(" ").last.substring(0, text.length) == text)) {
        return true;
      } else if (value.length >= text.length && value.contains(text)) {
        return true;
      }
      return false;
    }

    void onSelected(String text, TranslationType? type) {
      var words = controller.text.split(" ");
      if (words.length >= 2 &&
          check(
            "${words[words.length - 2]} ${words[words.length - 1]}",
            text,
            text.translateTagsToCN,
          )) {
        controller.text = controller.text.replaceLast(
          "${words[words.length - 2]} ${words[words.length - 1]}",
          "",
        );
      } else {
        controller.text = controller.text.replaceLast(
          words[words.length - 1],
          "",
        );
      }
      final source = ComicSource.find(searchTarget);
      String insert;
      if (source?.onTagSuggestionSelected != null) {
        insert = source!.onTagSuggestionSelected!(type?.name ?? '', text);
      } else {
        var t = text;
        if (t.contains(' ')) t = "'$t'";
        insert = type != null ? "${type.name}:$t" : t;
      }
      controller.text += "$insert ";
      suggestions.clear();
      update();
      focusNode.requestFocus();
    }

    bool showMethod = MediaQuery.of(context).size.width < 600;
    bool showTranslation = App.locale.languageCode == "zh";
    Widget buildItem(Pair<String, TranslationType> value) {
      if (value.left == "**URL**") {
        return ListTile(
          leading: const Icon(Icons.link),
          title: Text("Open link".tl),
          subtitle: Text(
            controller.text,
            maxLines: 1,
            overflow: TextOverflow.fade,
          ),
          trailing: const Icon(Icons.arrow_right),
          onTap: () {
            setState(() {
              suggestions.clear();
            });
            handleAppLink(Uri.parse(controller.text));
          },
        );
      }

      if (RegExp(r"^\*\*.*\*\*$").hasMatch(value.left)) {
        var key = value.left.substring(2, value.left.length - 2);
        var comicSource = ComicSource.find(key);
        if (comicSource == null) {
          return const SizedBox();
        }
        return ListTile(
          leading: const Icon(Icons.link),
          title: Text("${"Open comic".tl}: ${comicSource.name}"),
          subtitle: Text(
            controller.text,
            maxLines: 1,
            overflow: TextOverflow.fade,
          ),
          trailing: const Icon(Icons.arrow_right),
          onTap: () {
            TabRouter.openComic(
              sourceKey: key,
              id: controller.text,
              fallbackContext: context,
            );
          },
        );
      }

      var subTitle = TagsTranslation.translationTagWithNamespace(
        value.left,
        value.right.name,
      );
      return ListTile(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Expanded(child: Text(value.left)),
            if (!showMethod) const SizedBox(width: 12),
            if (!showMethod && showTranslation)
              Text(
                subTitle,
                style: TextStyle(
                  fontSize: 14,
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
          ],
        ),
        subtitle: (showMethod && showTranslation) ? Text(subTitle) : null,
        trailing: Text(value.right.name, style: const TextStyle(fontSize: 13)),
        onTap: () => onSelected(value.left, value.right),
      );
    }

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ListTile(
            leading: const Icon(Icons.hub_outlined),
            title: Text("Suggestions".tl),
            trailing: Tooltip(
              message: "Clear".tl,
              child: IconButton(
                icon: const Icon(Icons.clear_all),
                onPressed: () {
                  suggestions.clear();
                  update();
                },
              ),
            ),
          ),
        ),
        SliverList(
          delegate: SliverChildBuilderDelegate((context, index) {
            return buildItem(suggestions[index]);
          }, childCount: suggestions.length),
        ),
      ],
    );
  }
}

class SearchOptionWidget extends StatelessWidget {
  const SearchOptionWidget({
    super.key,
    required this.option,
    required this.value,
    required this.onChanged,
    required this.sourceKey,
  });

  final SearchOptions option;

  final String value;

  final void Function(String) onChanged;

  final String sourceKey;

  static List<String> _decodeMultiSelectValues(String value) {
    if (value.isEmpty) return <String>[];
    try {
      final decoded = jsonDecode(value);
      if (decoded is List) {
        return decoded.map((e) => e.toString()).toList();
      }
    } catch (_) {}
    return <String>[];
  }

  @override
  Widget build(BuildContext context) {
    final multiSelectValues =
        option.type == 'multi-select' ? _decodeMultiSelectValues(value) : const <String>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(option.label.ts(sourceKey)),
        ),
        if (option.type == 'select')
          Wrap(
            runSpacing: 8,
            spacing: 8,
            children: option.options.entries.map((e) {
              return OptionChip(
                text: e.value.ts(sourceKey),
                isSelected: value == e.key,
                onTap: () {
                  onChanged(e.key);
                },
              );
            }).toList(),
          ),
        if (option.type == 'multi-select')
          Wrap(
            runSpacing: 8,
            spacing: 8,
            children: option.options.entries.map((e) {
              return OptionChip(
                text: e.value.ts(sourceKey),
                isSelected: multiSelectValues.contains(e.key),
                onTap: () {
                  var list = List<String>.from(multiSelectValues);
                  if (list.contains(e.key)) {
                    list.remove(e.key);
                  } else {
                    list.add(e.key);
                  }
                  onChanged(jsonEncode(list));
                },
              );
            }).toList(),
          ),
        if (option.type == 'dropdown')
          Select(
            current: option.options[value],
            values: option.options.values.toList(),
            onTap: (index) {
              onChanged(option.options.keys.elementAt(index));
            },
            minWidth: 96,
          ),
      ],
    );
  }
}
