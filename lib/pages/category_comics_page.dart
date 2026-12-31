import "package:flutter/material.dart";
import "package:venera/components/components.dart";
import "package:venera/foundation/app.dart";
import "package:venera/foundation/comic_source/comic_source.dart";
import "package:venera/foundation/tab_list_cache.dart";
import "package:venera/foundation/tab_router.dart";
import "package:venera/foundation/tab_system.dart";
import "package:venera/utils/translations.dart";
import "package:venera/pages/settings/content_filter_page.dart";

class CategoryComicsPage extends StatefulWidget {
  const CategoryComicsPage({
    required this.category,
    this.param,
    required this.categoryKey,
    this.options,
    this.sourceKey,
    super.key,
  });

  final String category;

  final String? param;

  final String categoryKey;

  final List<String>? options;

  final String? sourceKey;

  @override
  State<CategoryComicsPage> createState() => _CategoryComicsPageState();
}

class _CategoryComicsPageState extends State<CategoryComicsPage> {
  CategoryComicsData? data;
  List<CategoryComicsOptions>? options;
  CategoryOptionsLoader? optionsLoader;
  late List<String> optionsValue;
  late String sourceKey;
  String? error;

  String? _currentQueryIdentity;
  TabItem? _cachedHostTab;
  GlobalKey<ComicListState> _comicListKey = GlobalKey<ComicListState>();
  final _titleVisibility = TitleBarVisibility();

  void _syncTabIntent() {
    final hostTab = _cachedHostTab ?? TabItemScope.of(context);
    if (hostTab != null) {
      final sourceName = ComicSource.find(sourceKey)?.name ?? sourceKey;
      final title = TabRouter.formatCategoryTitle(widget.category, sourceKey);
      hostTab.title = title;
      hostTab.subtitle = sourceName;
      hostTab.intent = TabIntent(
        type: 'category',
        title: title,
        subtitle: sourceName,
        sourceKey: sourceKey,
        params: {
          'categoryKey': widget.categoryKey,
          'category': widget.category,
          'sourceKey': sourceKey,
          'options': List<String>.from(optionsValue),
          'param': widget.param,
        },
      );
    }
  }

  List<OptionSchema> _buildOptionSchemas() {
    if (options == null) return const [];
    final list = <OptionSchema>[];
    for (var i = 0; i < options!.length; i++) {
      final opt = options![i];
      list.add(OptionSchema(
        index: i,
        label: opt.label,
        type: 'select',
        defaultValue: opt.options.keys.firstOrNull ?? '',
        options: Map<String, String>.from(opt.options),
        selectedValue: optionsValue.elementAtOrNull(i),
      ));
    }
    return list;
  }

  QueryDescriptor _buildQueryDescriptor() {
    return QueryDescriptor(
      pageType: 'category',
      sourceKey: sourceKey,
      categoryKey: widget.categoryKey,
      category: widget.category,
      categoryParam: widget.param,
      rawOptions: List<String>.from(optionsValue),
      optionSchemas: _buildOptionSchemas(),
    );
  }

  void _syncQueryIdentity() {
    if (options == null) return;
    final descriptor = _buildQueryDescriptor();
    final queryIdentity = descriptor.computeQueryIdentity();
    _currentQueryIdentity = queryIdentity;

    final hostTab = _cachedHostTab ?? TabItemScope.of(context);
    if (hostTab != null) {
      final previousIdentity = hostTab.listQueryIdentity;
      if (previousIdentity != null && previousIdentity != queryIdentity) {
        hostTab.progressSnapshot = null;
      }
      if (hostTab.listQueryIdentity != queryIdentity) {
        hostTab.listQueryIdentity = queryIdentity;
        TabSessionManager.instance.notifyTabCacheUpdated(hostTab);
      }
    }
  }

  void _refreshList() {
    if (error != null) {
      setState(() {
        error = null;
      });
      if (optionsLoader != null) {
        loadOptions();
      } else {
        findData();
        if (error == null && options != null) {
          _syncQueryIdentity();
        }
        if (mounted) setState(() {});
      }
      return;
    }
    _cachedHostTab?.progressSnapshot = null;
    _comicListKey.currentState?.refresh();
  }

  void _registerSnapshotCapture() {
    _cachedHostTab?.registerSnapshotCapture(this, () {
      final listState = _comicListKey.currentState;
      if (listState == null) return null;
      return TabProgressSnapshot(
        pageIndex: listState.page,
        page: listState.page,
        scrollOffset: listState.currentScrollOffset,
      );
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _cachedHostTab = TabItemScope.of(context);
    _registerSnapshotCapture();
    if (_currentQueryIdentity == null && options != null) {
      _syncQueryIdentity();
    }
  }

  @override
  void dispose() {
    _cachedHostTab?.unregisterSnapshotCapture(this);
    super.dispose();
  }

  void findData() {
    ComicSource? targetSource;
    if (widget.sourceKey != null && widget.sourceKey!.isNotEmpty) {
      targetSource = ComicSource.find(widget.sourceKey!);
    }
    if (targetSource == null) {
      for (final source in ComicSource.all()) {
        if (source.categoryData?.key == widget.categoryKey) {
          targetSource = source;
          break;
        }
      }
    }
    if (targetSource != null) {
      if (targetSource.categoryComicsData == null) {
        sourceKey = targetSource.key;
        options = null;
        optionsLoader = null;
        data = null;
        error =
            "The comic source ${targetSource.name} does not support category comics";
        return;
      }
      data = targetSource.categoryComicsData!;
      if (data!.options != null) {
        options = data!.options!.where((element) {
          if (element.notShowWhen.contains(widget.category)) {
            return false;
          } else if (element.showWhen != null) {
            return element.showWhen!.contains(widget.category);
          }
          return true;
        }).toList();
      } else {
        options = null;
      }
      optionsLoader = data!.optionsLoader;
      if (optionsLoader != null) {
        loadOptions();
      }
      resetOptionsValue();
      sourceKey = targetSource.key;
      error = null;
      return;
    }
    sourceKey = widget.sourceKey ?? widget.categoryKey;
    options = null;
    optionsLoader = null;
    data = null;
    error = "${widget.categoryKey} Not found";
  }

  void resetOptionsValue() {
    if (options == null) return;
    var defaultOptionsValue =
        options!.map((e) => e.options.keys.first).toList();
    if (optionsValue.length != options!.length) {
      var newOptionsValue = List<String>.filled(options!.length, "");
      for (var i = 0; i < options!.length; i++) {
        newOptionsValue[i] =
            optionsValue.elementAtOrNull(i) ?? defaultOptionsValue[i];
      }
      optionsValue = newOptionsValue;
    }
  }

  void loadOptions() async {
    final res = await optionsLoader!(widget.category, widget.param);
    if (!mounted) return;
    if (res.error) {
      setState(() {
        error = res.errorMessage;
      });
    } else {
      setState(() {
        options = res.data;
        resetOptionsValue();
        error = null;
        _comicListKey = GlobalKey<ComicListState>();
      });
      _syncQueryIdentity();
    }
  }

  @override
  void initState() {
    if (widget.options != null) {
      optionsValue = List<String>.from(widget.options!);
    } else {
      optionsValue = [];
    }
    findData();
    super.initState();
  }

  void _onOptionChanged(int group, String value) {
    if (value == optionsValue[group]) return;
    setState(() {
      optionsValue[group] = value;
      _comicListKey = GlobalKey<ComicListState>();
    });
    _syncTabIntent();
    _syncQueryIdentity();
  }

  @override
  Widget build(BuildContext context) {
    var topPadding = context.padding.top + 56.0;

    Widget body;

    if (error != null) {
      body = NetworkError(
        message: error!,
        retry: () {
          setState(() {
            error = null;
          });
          if (optionsLoader != null) {
            loadOptions();
          } else {
            findData();
            if (error == null && options != null) {
              _syncQueryIdentity();
            }
            if (mounted) setState(() {});
          }
        },
      );
    } else if (options == null) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      final isSameQuery = _cachedHostTab?.listQueryIdentity == null ||
          _cachedHostTab?.listQueryIdentity == _currentQueryIdentity;
      final snap = isSameQuery ? _cachedHostTab?.progressSnapshot : null;
      // Original top filter panel hidden: duplicate of the title-tap /
      // second-swipe filter panel. Only the appbar spacer remains.
      body = ComicList(surface: 'category', titleVisibility: _titleVisibility,
        onTitleShowGestureAgain: (dir) => _showFilterSheet(direction: dir),
        key: _comicListKey,
        filterContext: FilterContext.category,
        errorLeading: SizedBox(height: topPadding),
        leadingSliver: SizedBox(height: topPadding).toSliver(),
        initialPage: snap?.pageIndex ?? snap?.page,
        initialScrollOffset: snap?.scrollOffset,
        loadPage: (i) =>
            data!.load(widget.category, widget.param, optionsValue, i),
      );
    }

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: Appbar(titleVisibility: _titleVisibility,
        subtitle: _filterSummary(),
        filterChips: _filterChips(),
        onTitleTap: options == null ? null : _showFilterSheet,
        title: Text(widget.category),
        actions: [
          Tooltip(
            message: 'Refresh'.tl,
            child: IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: _refreshList,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.filter_alt_outlined),
            tooltip: 'Page Filter Settings'.tl,
            onPressed: () {
              openContentFilterPage(
                context,
                initialContext: FilterContext.category,
                initialSourceKey: sourceKey,
              );
            },
          ),
        ],
      ),
      body: body,
    );
  }

  String _filterSummary() {
    if (options == null) return '';
    final parts = <String>[];
    for (var i = 0; i < options!.length; i++) {
      final o = options![i];
      final v = optionsValue.elementAtOrNull(i);
      if (v == null || v == o.options.keys.first) continue;
      parts.add('${o.label.ts(sourceKey)}: ${(o.options[v] ?? v).tl}');
    }
    return parts.join(' · ');
  }

  List<String> _filterChips() {
    if (options == null) return const [];
    return [
      for (var i = 0; i < options!.length; i++)
        if (optionsValue.elementAtOrNull(i) != null &&
            optionsValue[i] != options![i].options.keys.first)
          (options![i].options[optionsValue[i]] ?? optionsValue[i]).tl,
    ];
  }

  void _showFilterSheet({Offset direction = const Offset(0, 1)}) {
    showDirectionalFilterPanel(
      context,
      swipeDirection: direction,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(title: Text('Filter'.tl),
                subtitle: Text(_filterSummary())),
            // Same buildOptions/state: edits go through
            // _onOptionChanged, filter state untouched otherwise.
            buildOptions(onChanged: () => setSheet(() {})),
          ]),
        ),
      ),
    );
  }

  Widget buildOptionItem(
    String text,
    String value,
    int group,
    BuildContext context, {
    void Function()? onChanged,
  }) {
    return OptionChip(
      text: text.ts(sourceKey),
      isSelected: value == optionsValue[group],
      onTap: () {
        _onOptionChanged(group, value);
        onChanged?.call(); // refresh selected chip inside panel route
      },
    );
  }

  Widget buildOptions({void Function()? onChanged}) {
    List<Widget> children = [];
    var group = 0;
    for (var optionList in options!) {
      if (optionList.label.isNotEmpty) {
        children.add(Padding(
          padding: const EdgeInsets.only(
            bottom: 8.0,
            left: 4.0,
          ),
          child: Text(
            optionList.label.ts(sourceKey),
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
            ),
          ),
        ));
      }
      if (optionList.options.length <= 8) {
        children.add(
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var option in optionList.options.entries)
                buildOptionItem(
                  option.value.tl,
                  option.key,
                  group,
                  context,
                  onChanged: onChanged,
                ),
            ],
          ),
        );
      } else {
        var g = group;
        children.add(Select(
          current: optionList.options[optionsValue[g]],
          values: optionList.options.values.toList(),
          onTap: (i) {
            var key = optionList.options.keys.elementAt(i);
            _onOptionChanged(g, key);
            onChanged?.call();
          },
        ));
      }
      if (options!.last != optionList) {
        children.add(const SizedBox(height: 8));
      }
      group++;
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [...children, const Divider()],
    ).paddingLeft(8).paddingRight(8);
  }
}
