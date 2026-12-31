part of 'settings_page.dart';

class ExploreSettings extends StatefulWidget {
  const ExploreSettings({super.key});

  @override
  State<ExploreSettings> createState() => _ExploreSettingsState();
}

class _ExploreSettingsState extends State<ExploreSettings> {
  @override
  Widget build(BuildContext context) {
    return SmoothCustomScrollView(
      slivers: [
        SliverAppbar(title: Text("Browse & Discover".tl)),
        SettingsGroupHeading(title: 'Lists & Tiles'.tl).toSliver(),
        SelectSetting(
          title: "Display mode of comic tile".tl,
          settingKey: "comicDisplayMode",
          optionTranslation: {"detailed": "Detailed".tl, "brief": "Brief".tl},
        ).toSliver(),
        _SliderSetting(
          title: "Size of comic tile".tl,
          settingsIndex: "comicTileScale",
          interval: 0.05,
          min: 0.5,
          max: 1.5,
        ).toSliver(),
        _SwitchSetting(
          title: "Event feed uses independent display settings".tl,
          settingKey: "eventsCustomDisplaySettings",
          onChanged: () => setState(() {}),
        ).toSliver(),
        if (appdata.settings['eventsCustomDisplaySettings'] == true)
          SelectSetting(
            title: "Display mode of comic tile in event feed".tl,
            settingKey: "eventsDisplayMode",
            optionTranslation: {"detailed": "Detailed".tl, "brief": "Brief".tl},
          ).toSliver(),
        if (appdata.settings['eventsCustomDisplaySettings'] == true)
          _SliderSetting(
            title: "Size of comic tile in event feed".tl,
            settingsIndex: "eventsTileScale",
            interval: 0.05,
            min: 0.5,
            max: 1.5,
          ).toSliver(),
        _PopupWindowSetting(
          title: "Explore Pages".tl,
          builder: setExplorePagesWidget,
        ).toSliver(),
        _PopupWindowSetting(
          title: "Category Pages".tl,
          builder: setCategoryPagesWidget,
        ).toSliver(),
        _PopupWindowSetting(
          title: "Network Favorite Pages".tl,
          builder: setFavoritesPagesWidget,
        ).toSliver(),
        _PopupWindowSetting(
          title: "Search Sources".tl,
          builder: setSearchSourcesWidget,
        ).toSliver(),
        _SwitchSetting(
          title: "Show favorite status on comic tile".tl,
          settingKey: "showFavoriteStatusOnTile",
        ).toSliver(),
        _SwitchSetting(
          title: "Show history on comic tile".tl,
          settingKey: "showHistoryStatusOnTile",
        ).toSliver(),
        _SwitchSetting(
          title: "Reverse default chapter order".tl,
          settingKey: "reverseChapterOrder",
        ).toSliver(),
        _PopupWindowSetting(
          title: "Content Filter".tl,
          builder: () => const ContentFilterPage(),
        ).toSliver(),
        _PopupWindowSetting(
          title: "Keyword blocking".tl,
          builder: () => const _ManageBlockingWordView(),
        ).toSliver(),
        _PopupWindowSetting(
          title: "Comment keyword blocking".tl,
          builder: () => const _ManageBlockingCommentWordView(),
        ).toSliver(),
        SelectSetting(
          title: "Default Search Target".tl,
          settingKey: "defaultSearchTarget",
          optionTranslation: {
            '_aggregated_': "Aggregated".tl,
            ...(() {
              var map = <String, String>{};
              for (var c in ComicSource.all()) {
                map[c.key] = c.name;
              }
              return map;
            }()),
          },
        ).toSliver(),
        SelectSetting(
          title: "Auto Language Filters".tl,
          settingKey: "autoAddLanguageFilter",
          optionTranslation: {
            'none': "None".tl,
            'chinese': "Chinese".tl,
            'english': "English".tl,
            'japanese': "Japanese".tl,
          },
        ).toSliver(),
        SettingsGroupHeading(title: 'Comic Lists'.tl).toSliver(),
        SelectSetting(
          title: "Display mode of comic list".tl,
          settingKey: "comicListDisplayMode",
          optionTranslation: {
            "paging": "Paging".tl,
            "Continuous": "Continuous".tl,
          },
        ).toSliver(),
        _ListDirectionSetting(title: "List scroll direction".tl).toSliver(),
        for (final s in listScrollSurfaces)
          _ListDirectionSetting(
            title: '${"List scroll direction".tl} · ${s.tl}',
            surface: s,
          ).toSliver(),
      ],
    );
  }
}

class _ListDirectionSetting extends StatefulWidget {
  const _ListDirectionSetting({required this.title, this.surface});
  final String title;
  final String? surface;
  @override
  State<_ListDirectionSetting> createState() => _ListDirectionSettingState();
}

class _ListDirectionSettingState extends State<_ListDirectionSetting> {
  @override
  Widget build(BuildContext context) {
    final isGlobal = widget.surface == null;
    final value = isGlobal
        ? ListScrollDirectionPrefs.global.name
        : ListScrollDirectionPrefs.surfaceChoice(widget.surface);
    final modes = {
      'vertical': 'Vertical'.tl,
      'horizontal': 'Horizontal'.tl,
      'verticalSwipePage': 'Vertical + swipe page'.tl,
    };
    final options = isGlobal ? modes : {'follow': 'Follow global'.tl, ...modes};
    return ListTile(
      title: Text(widget.title),
      trailing: DropdownButton<String>(
        key: ValueKey('list-direction-${widget.surface ?? 'global'}'),
        value: value,
        items: [
          for (final e in options.entries)
            DropdownMenuItem(value: e.key, child: Text(e.value)),
        ],
        onChanged: (v) async {
          if (v == null) return;
          if (isGlobal) {
            await ListScrollDirectionPrefs.setGlobal(
              ListScrollDirection.values.firstWhere((d) => d.name == v),
            );
          } else {
            await ListScrollDirectionPrefs.setSurface(widget.surface!, v);
          }
          if (mounted) setState(() {});
        },
      ),
    );
  }
}

class _ManageBlockingWordView extends StatefulWidget {
  const _ManageBlockingWordView();

  @override
  State<_ManageBlockingWordView> createState() =>
      _ManageBlockingWordViewState();
}

class _ManageBlockingWordViewState extends State<_ManageBlockingWordView> {
  @override
  Widget build(BuildContext context) {
    assert(appdata.settings["blockedWords"] is List);
    return PopUpWidgetScaffold(
      title: "Keyword blocking".tl,
      tailing: [
        TextButton.icon(
          icon: const Icon(Icons.add),
          label: Text("Add".tl),
          onPressed: add,
        ),
      ],
      body: ListView.builder(
        itemCount: appdata.settings["blockedWords"].length,
        itemBuilder: (context, index) {
          return ListTile(
            title: Text(appdata.settings["blockedWords"][index]),
            trailing: IconButton(
              icon: const Icon(Icons.close),
              onPressed: () {
                appdata.settings["blockedWords"].removeAt(index);
                appdata.saveData();
                ComicFilter.instance.invalidate();
                setState(() {});
              },
            ),
          );
        },
      ),
    );
  }

  void add() {
    showDialog(
      context: App.rootContext,
      builder: (context) {
        var controller = TextEditingController();
        String? error;
        return StatefulBuilder(
          builder: (context, setState) {
            return ContentDialog(
              title: "Add keyword".tl,
              content: TextField(
                controller: controller,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  label: Text("Keyword".tl),
                  errorText: error,
                ),
                onChanged: (s) {
                  if (error != null) {
                    setState(() {
                      error = null;
                    });
                  }
                },
              ).paddingHorizontal(12),
              actions: [
                Button.filled(
                  onPressed: () {
                    final text = controller.text.trim();
                    if (text.isEmpty) return;
                    final migrated =
                        appdata.settings["comicFilterBlockedWordsMigrated"]
                            as bool? ??
                        false;
                    if (migrated) {
                      final rulesRaw = appdata.settings["comicFilterRules"];
                      final List<Map<String, dynamic>> rulesJson = [];
                      if (rulesRaw is List) {
                        for (final e in rulesRaw) {
                          if (e is Map<String, dynamic>)
                            rulesJson.add(Map<String, dynamic>.from(e));
                          else if (e is Map)
                            rulesJson.add(Map<String, dynamic>.from(e));
                        }
                      }
                      final exists = rulesJson.any(
                        (r) =>
                            r["type"] == FilterRuleType.keyword.name &&
                            r["mode"] == FilterMode.exclude.name &&
                            (r["pattern"] as String?)?.trim() == text &&
                            r["sourceKey"] == null &&
                            r["contexts"] == null,
                      );
                      if (exists) {
                        setState(() {
                          error = "Keyword already exists".tl;
                        });
                        return;
                      }
                      final newRule = ComicFilterRule(
                        id: DateTime.now().microsecondsSinceEpoch.toString(),
                        type: FilterRuleType.keyword,
                        mode: FilterMode.exclude,
                        pattern: text,
                        sourceKey: null,
                        contexts: null,
                        enabled: true,
                      );
                      rulesJson.add(newRule.toJson());
                      appdata.settings["comicFilterRules"] = rulesJson;
                    } else {
                      if (appdata.settings["blockedWords"].contains(text)) {
                        setState(() {
                          error = "Keyword already exists".tl;
                        });
                        return;
                      }
                      appdata.settings["blockedWords"].add(text);
                    }
                    appdata.saveData();
                    ComicFilter.instance.invalidate();
                    this.setState(() {});
                    context.pop();
                  },
                  child: Text("Add".tl),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

Widget setExplorePagesWidget() {
  var pages = <String, String>{};
  for (var c in ComicSource.all()) {
    for (var page in c.explorePages) {
      pages[page.title] = page.title.ts(c.key);
    }
  }
  return _MultiPagesFilter(
    title: "Explore Pages".tl,
    settingsIndex: "explore_pages",
    pages: pages,
  );
}

Widget setCategoryPagesWidget() {
  var pages = <String, String>{};
  for (var c in ComicSource.all()) {
    if (c.categoryData != null) {
      pages[c.categoryData!.key] = c.categoryData!.title;
    }
  }
  return _MultiPagesFilter(
    title: "Category Pages".tl,
    settingsIndex: "categories",
    pages: pages,
  );
}

Widget setFavoritesPagesWidget() {
  var pages = <String, String>{};
  for (var c in ComicSource.all()) {
    if (c.favoriteData != null) {
      pages[c.favoriteData!.key] = c.favoriteData!.title;
    }
  }
  return _MultiPagesFilter(
    title: "Network Favorite Pages".tl,
    settingsIndex: "favorites",
    pages: pages,
  );
}

Widget setSearchSourcesWidget() {
  var pages = <String, String>{};
  for (var c in ComicSource.all()) {
    if (c.searchPageData != null) {
      pages[c.key] = c.name;
    }
  }
  return _MultiPagesFilter(
    title: "Search Sources".tl,
    settingsIndex: "searchSources",
    pages: pages,
  );
}

class _ManageBlockingCommentWordView extends StatefulWidget {
  const _ManageBlockingCommentWordView();

  @override
  State<_ManageBlockingCommentWordView> createState() =>
      _ManageBlockingCommentWordViewState();
}

class _ManageBlockingCommentWordViewState
    extends State<_ManageBlockingCommentWordView> {
  @override
  Widget build(BuildContext context) {
    assert(appdata.settings["blockedCommentWords"] is List);
    return PopUpWidgetScaffold(
      title: "Comment keyword blocking".tl,
      tailing: [
        TextButton.icon(
          icon: const Icon(Icons.add),
          label: Text("Add".tl),
          onPressed: add,
        ),
      ],
      body: ListView.builder(
        itemCount: appdata.settings["blockedCommentWords"].length,
        itemBuilder: (context, index) {
          return ListTile(
            title: Text(appdata.settings["blockedCommentWords"][index]),
            trailing: IconButton(
              icon: const Icon(Icons.close),
              onPressed: () {
                appdata.settings["blockedCommentWords"].removeAt(index);
                appdata.saveData();
                setState(() {});
              },
            ),
          );
        },
      ),
    );
  }

  void add() {
    showDialog(
      context: App.rootContext,
      builder: (context) {
        var controller = TextEditingController();
        String? error;
        return StatefulBuilder(
          builder: (context, setState) {
            return ContentDialog(
              title: "Add keyword".tl,
              content: TextField(
                controller: controller,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  label: Text("Keyword".tl),
                  errorText: error,
                ),
                onChanged: (s) {
                  if (error != null) {
                    setState(() {
                      error = null;
                    });
                  }
                },
              ).paddingHorizontal(12),
              actions: [
                Button.filled(
                  onPressed: () {
                    if (appdata.settings["blockedCommentWords"].contains(
                      controller.text,
                    )) {
                      setState(() {
                        error = "Keyword already exists".tl;
                      });
                      return;
                    }
                    appdata.settings["blockedCommentWords"].add(
                      controller.text,
                    );
                    appdata.saveData();
                    this.setState(() {});
                    context.pop();
                  },
                  child: Text("Add".tl),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
