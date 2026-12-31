part of 'favorites_page.dart';

const _localAllFolderLabel = '^_^[%local_all%]^_^';

/// If the number of comics in a folder exceeds this limit, it will be
/// fetched asynchronously.
const _asyncDataFetchLimit = 500;

class LocalFavoritesPage extends StatefulWidget {
  const LocalFavoritesPage({
    required this.folder,
    this.initialQuery,
    super.key,
  });

  final String folder;
  final FavoritesFilterQuery? initialQuery;

  @override
  State<LocalFavoritesPage> createState() => _LocalFavoritesPageState();
}

class _LocalFavoritesPageState extends State<LocalFavoritesPage> {
  late _FavoritesPageState favPage;

  late List<FavoriteItem> comics;

  String? networkSource;
  String? networkFolder;

  Map<Comic, bool> selectedComics = {};

  var selectedLocalFolders = <String>{};

  late List<String> added = [];

  String keyword = "";
  bool searchHasUpper = false;

  bool searchMode = false;

  bool multiSelectMode = false;

  int? lastSelectedIndex;

  late String currentFolder;
  bool get isAllFolder => currentFolder == _localAllFolderLabel;

  LocalFavoritesManager get manager => LocalFavoritesManager();

  bool isLoading = false;

  late FavoritesFilterQuery filterQuery;

  var searchResults = <FavoriteItem>[];

  late Map<String, String> _tagLookup;
  late TagMatcher _tagMatcher;

  bool get isInstanceScoped => widget.initialQuery != null;

  void _onTagMappingChanged() {
    if (!mounted) return;
    setState(() {
      try {
        _tagLookup = TagMappingManager().buildLookup();
      } catch (_) {
        _tagLookup = {};
      }
      _tagMatcher.clearCaches();
      updateSearchResult();
    });
  }

  void updateSearchResult() {
    setState(() {
      searchResults = applyFavoritesFilter(
        comics: comics,
        query: filterQuery.copyWith(keyword: keyword, folder: currentFolder),
        tagMatcher: _tagMatcher,
        lookup: _tagLookup,
        historyManager: HistoryManager(),
      );
    });
  }

  void updateComics() {
    if (isLoading) return;
    if (isAllFolder) {
      var totalComics = manager.totalComics;
      if (totalComics < _asyncDataFetchLimit) {
        comics = manager.getAllComics();
        updateSearchResult();
      } else {
        isLoading = true;
        manager
            .getAllComicsAsync()
            .minTime(const Duration(milliseconds: 200))
            .then((value) {
          if (mounted) {
            setState(() {
              isLoading = false;
              comics = value;
              updateSearchResult();
            });
          }
        });
      }
    } else {
      var folderComics = manager.folderComics(currentFolder);
      if (folderComics < _asyncDataFetchLimit) {
        comics = manager.getFolderComics(currentFolder);
        updateSearchResult();
      } else {
        isLoading = true;
        manager
            .getFolderComicsAsync(currentFolder)
            .minTime(const Duration(milliseconds: 200))
            .then((value) {
          if (mounted) {
            setState(() {
              isLoading = false;
              comics = value;
              updateSearchResult();
            });
          }
        });
      }
    }
  }

  void clearFilter() {
    setState(() {
      keyword = "";
      searchMode = false;
      filterQuery = FavoritesFilterQuery(
        folder: currentFolder,
        readStatus: readFilterList[0],
      );
      if (!isInstanceScoped) {
        appdata.implicitData["local_favorites_read_filter"] =
            readFilterList[0];
        appdata.writeImplicitData();
      }
      updateSearchResult();
    });
  }

  @override
  void initState() {
    super.initState();
    currentFolder = widget.initialQuery?.folder.isNotEmpty == true
        ? widget.initialQuery!.folder
        : widget.folder;

    try {
      _tagLookup = TagMappingManager().buildLookup();
    } catch (_) {
      _tagLookup = {};
    }
    TagMappingManager().addListener(_onTagMappingChanged);

    _tagMatcher = TagMatcher(
      aliasKeysFunction: (sourceKey, namespace, name) =>
          createTagAliasKeysFunction(_tagLookup, sourceKey, namespace, name),
    );

    final defaultReadFilter =
        appdata.implicitData["local_favorites_read_filter"] ??
            readFilterList[0];

    filterQuery = widget.initialQuery ??
        FavoritesFilterQuery(
          folder: currentFolder,
          readStatus: defaultReadFilter,
        );

    keyword = filterQuery.keyword;
    if (keyword.isNotEmpty) {
      searchHasUpper = keyword.contains(RegExp(r'[A-Z]'));
    }

    favPage = context.findAncestorStateOfType<_FavoritesPageState>()!;
    _updateNetworkSourceInfo();

    comics = [];
    searchResults = [];
    updateComics();
    LocalFavoritesManager().addListener(updateComics);
  }

  void _updateNetworkSourceInfo() {
    if (!isAllFolder) {
      var (a, b) = LocalFavoritesManager().findLinked(currentFolder);
      networkSource = a;
      networkFolder = b;
    } else {
      networkSource = null;
      networkFolder = null;
    }
  }

  @override
  void dispose() {
    TagMappingManager().removeListener(_onTagMappingChanged);
    LocalFavoritesManager().removeListener(updateComics);
    super.dispose();
  }

  void selectAll() {
    setState(() {
      selectedComics = searchResults.asMap().map((k, v) => MapEntry(v, true));
    });
  }

  void invertSelection() {
    setState(() {
      for (var c in searchResults) {
        if (selectedComics.containsKey(c)) {
          selectedComics.remove(c);
        } else {
          selectedComics[c] = true;
        }
      }
    });
  }

  bool downloadComic(FavoriteItem c) {
    var source = c.type.comicSource;
    if (source != null) {
      bool isDownloaded = LocalManager().isDownloaded(c.id, (c).type);
      if (isDownloaded) {
        return false;
      }
      LocalManager().addTask(
        ImagesDownloadTask(source: source, comicId: c.id, comicTitle: c.title),
      );
      return true;
    }
    return false;
  }

  void downloadSelected() {
    int count = 0;
    for (var c in selectedComics.keys) {
      if (downloadComic(c as FavoriteItem)) {
        count++;
      }
    }
    if (count > 0) {
      context.showMessage(
        message: "Added @c comics to download queue.".tlParams({"c": count}),
      );
    }
  }

  var scrollController = ScrollController();

  @override
  Widget build(BuildContext context) {
    var title = favPage.folder ?? "Unselected".tl;
    if (title == _localAllFolderLabel) {
      title = "All".tl;
    }

    final hasActiveFilter = !filterQuery.isEmpty || keyword.trim().isNotEmpty;

    Widget body = wrapWithPreloadLayout(
      context: context,
      builder: (context, cacheExtent) => SmoothCustomScrollView(
        controller: scrollController,
        cacheExtent: cacheExtent,
        slivers: [
          if (!searchMode && !multiSelectMode)
          SliverAppbar(
            style: context.width < changePoint
                ? AppbarStyle.shadow
                : AppbarStyle.blur,
            leading: Tooltip(
              message: "Folders".tl,
              child: context.width <= _kTwoPanelChangeWidth
                  ? IconButton(
                      icon: const Icon(Icons.menu),
                      color: context.colorScheme.primary,
                      onPressed: favPage.showFolderSelector,
                    )
                  : const SizedBox(),
            ),
            title: GestureDetector(
              onTap: context.width < _kTwoPanelChangeWidth
                  ? favPage.showFolderSelector
                  : null,
              child: Text(title),
            ),
            actions: [
              if (networkSource != null && !isAllFolder)
                Tooltip(
                  message: "Sync".tl,
                  child: Flyout(
                    flyoutBuilder: (context) {
                      final GlobalKey<_SelectUpdatePageNumState>
                          selectUpdatePageNumKey =
                          GlobalKey<_SelectUpdatePageNumState>();
                      var updatePageWidget = _SelectUpdatePageNum(
                        networkSource: networkSource!,
                        networkFolder: networkFolder,
                        key: selectUpdatePageNumKey,
                      );
                      return FlyoutContent(
                        title: "Sync".tl,
                        content: updatePageWidget,
                        actions: [
                          Button.filled(
                            child: Text("Update".tl),
                            onPressed: () {
                              context.pop();
                              importNetworkFolder(
                                networkSource!,
                                selectUpdatePageNumKey
                                    .currentState!
                                    .updatePageNum,
                                currentFolder,
                                networkFolder!,
                              ).then((value) {
                                updateComics();
                              });
                            },
                          ),
                        ],
                      );
                    },
                    child: Builder(
                      builder: (context) {
                        return IconButton(
                          icon: const Icon(Icons.sync),
                          onPressed: () {
                            Flyout.of(context).show();
                          },
                        );
                      },
                    ),
                  ),
                ),
              Tooltip(
                message: "Filter".tl,
                child: Stack(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.sort_rounded),
                      color: hasActiveFilter
                          ? context.colorScheme.primary
                          : null,
                      onPressed: () {
                        showDialog(
                          context: context,
                          builder: (context) {
                            return _LocalFavoritesFilterDialog(
                              initQuery: filterQuery,
                              rawComics: comics,
                              lookup: _tagLookup,
                              tagMatcher: _tagMatcher,
                              updateConfig: (newQuery) {
                                setState(() {
                                  filterQuery = newQuery;
                                  if (!isInstanceScoped) {
                                    appdata.implicitData[
                                            "local_favorites_read_filter"] =
                                        newQuery.readStatus;
                                    appdata.writeImplicitData();
                                  }
                                });
                                updateSearchResult();
                              },
                            );
                          },
                        );
                      },
                    ),
                    if (hasActiveFilter)
                      Positioned(
                        right: 8,
                        top: 8,
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: context.colorScheme.primary,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Tooltip(
                message: "Search".tl,
                child: IconButton(
                  icon: const Icon(Icons.search),
                  onPressed: () {
                    setState(() {
                      keyword = "";
                      searchMode = true;
                      updateSearchResult();
                    });
                  },
                ),
              ),
              if (!isAllFolder)
                MenuButton(
                  entries: [
                    MenuEntry(
                      icon: Icons.edit_outlined,
                      text: "Rename".tl,
                      onClick: () {
                        showInputDialog(
                          context: App.rootContext,
                          title: "Rename".tl,
                          hintText: "New Name".tl,
                          onConfirm: (value) {
                            var err = validateFolderName(value.toString());
                            if (err != null) {
                              return err;
                            }
                            LocalFavoritesManager().rename(
                              currentFolder,
                              value.toString(),
                            );
                            favPage.folderList?.updateFolders();
                            if (!isInstanceScoped) {
                              favPage.setFolder(false, value.toString());
                            } else {
                              setState(() {
                                currentFolder = value.toString();
                              });
                            }
                            return null;
                          },
                        );
                      },
                    ),
                    MenuEntry(
                      icon: Icons.reorder,
                      text: "Reorder".tl,
                      onClick: () {
                        context
                            .to(() {
                              return _ReorderComicsPage(currentFolder, (
                                comics,
                              ) {
                                this.comics = comics;
                                updateSearchResult();
                              });
                            })
                            .then((value) {
                              if (mounted) {
                                setState(() {});
                              }
                            });
                      },
                    ),
                    MenuEntry(
                      icon: Icons.upload_file,
                      text: "Export".tl,
                      onClick: () {
                        var json = LocalFavoritesManager().folderToJson(
                          currentFolder,
                        );
                        saveFile(
                          data: utf8.encode(json),
                          filename: "$currentFolder.json",
                        );
                      },
                    ),
                    MenuEntry(
                      icon: Icons.update,
                      text: "Update Comics Info".tl,
                      onClick: () {
                        updateComicsInfo(currentFolder).then((newComics) {
                          if (mounted) {
                            setState(() {
                              comics = newComics;
                              updateSearchResult();
                            });
                          }
                        });
                      },
                    ),
                    MenuEntry(
                      icon: Icons.delete_outline,
                      text: "Delete Folder".tl,
                      color: context.colorScheme.error,
                      onClick: () {
                        showConfirmDialog(
                          context: App.rootContext,
                          title: "Delete".tl,
                          content: "Delete folder '@f' ?".tlParams({
                            "f": currentFolder,
                          }),
                          btnColor: context.colorScheme.error,
                          onConfirm: () {
                            if (!isInstanceScoped) {
                              favPage.setFolder(false, null);
                            }
                            LocalFavoritesManager().deleteFolder(currentFolder);
                            favPage.folderList?.updateFolders();
                          },
                        );
                      },
                    ),
                  ],
                ),
            ],
          )
        else if (multiSelectMode)
          SliverAppbar(
            style: context.width < changePoint
                ? AppbarStyle.shadow
                : AppbarStyle.blur,
            leading: Tooltip(
              message: "Cancel".tl,
              child: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () {
                  setState(() {
                    multiSelectMode = false;
                    selectedComics.clear();
                  });
                },
              ),
            ),
            title: Text(
              "Selected @c comics".tlParams({"c": selectedComics.length}),
            ),
            actions: [
              MenuButton(
                entries: [
                  if (!isAllFolder)
                    MenuEntry(
                      icon: Icons.drive_file_move,
                      text: "Move to folder".tl,
                      onClick: () => favoriteOption('move'),
                    ),
                  if (!isAllFolder)
                    MenuEntry(
                      icon: Icons.copy,
                      text: "Copy to folder".tl,
                      onClick: () => favoriteOption('add'),
                    ),
                  MenuEntry(
                    icon: Icons.select_all,
                    text: "Select All".tl,
                    onClick: selectAll,
                  ),
                  MenuEntry(
                    icon: Icons.deselect,
                    text: "Deselect".tl,
                    onClick: _cancel,
                  ),
                  MenuEntry(
                    icon: Icons.flip,
                    text: "Invert Selection".tl,
                    onClick: invertSelection,
                  ),
                  if (!isAllFolder)
                    MenuEntry(
                      icon: Icons.delete_outline,
                      text: "Delete Comic".tl,
                      color: context.colorScheme.error,
                      onClick: () {
                        showConfirmDialog(
                          context: context,
                          title: "Delete".tl,
                          content: "Delete @c comics?".tlParams({
                            "c": selectedComics.length,
                          }),
                          btnColor: context.colorScheme.error,
                          onConfirm: () {
                            _deleteComicWithId();
                          },
                        );
                      },
                    ),
                  MenuEntry(
                    icon: Icons.download,
                    text: "Download".tl,
                    onClick: downloadSelected,
                  ),
                  if (selectedComics.length == 1)
                    MenuEntry(
                      icon: Icons.copy,
                      text: "Copy Title".tl,
                      onClick: () {
                        Clipboard.setData(
                          ClipboardData(text: selectedComics.keys.first.title),
                        );
                        context.showMessage(message: "Copied".tl);
                      },
                    ),
                  if (selectedComics.length == 1)
                    MenuEntry(
                      icon: Icons.chrome_reader_mode_outlined,
                      text: "Read".tl,
                      onClick: () {
                        final c = selectedComics.keys.first as FavoriteItem;
                        App.rootContext.to(
                          () => ReaderWithLoading(
                            id: c.id,
                            sourceKey: c.sourceKey,
                          ),
                        );
                      },
                    ),
                  if (selectedComics.length == 1)
                    MenuEntry(
                      icon: Icons.arrow_forward_ios,
                      text: "Jump to Detail".tl,
                      onClick: () {
                        final c = selectedComics.keys.first as FavoriteItem;
                        TabletDualPaneController.openComicFromList(
                          id: c.id,
                          sourceKey: c.sourceKey,
                        );
                      },
                    ),
                ],
              ),
            ],
          )
        else if (searchMode)
          SliverAppbar(
            style: context.width < changePoint
                ? AppbarStyle.shadow
                : AppbarStyle.blur,
            leading: Tooltip(
              message: "Cancel".tl,
              child: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () {
                  setState(() {
                    searchMode = false;
                    keyword = "";
                    updateSearchResult();
                  });
                },
              ),
            ),
            title: TextField(
              autofocus: true,
              decoration: InputDecoration(
                hintText: "Search".tl,
                border: const UnderlineInputBorder(),
              ),
              onChanged: (v) {
                keyword = v;
                searchHasUpper = keyword.contains(RegExp(r'[A-Z]'));
                updateSearchResult();
              },
            ).paddingBottom(8).paddingRight(8),
          ),

        if (hasActiveFilter)
          SliverToBoxAdapter(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: context.colorScheme.surfaceContainerHighest
                    .withOpacity(0.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.filter_list,
                    size: 18,
                    color: context.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      "Filtered @n / @m".tlParams({
                        "n": searchResults.length,
                        "m": comics.length,
                      }),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: context.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: clearFilter,
                    icon: const Icon(Icons.clear, size: 16),
                    label: Text("Clear Filter".tl),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ],
              ),
            ),
          ),

        if (isLoading)
          const SliverToBoxAdapter(
            child: SizedBox(
              height: 200,
              child: Center(child: CircularProgressIndicator()),
            ),
          )
        else if (searchResults.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.filter_alt_off_outlined,
                    size: 64,
                    color: context.colorScheme.outline,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    "No matching favorites".tl,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: context.colorScheme.outline,
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: clearFilter,
                    icon: const Icon(Icons.refresh),
                    label: Text("Clear Filter".tl),
                  ),
                ],
              ),
            ),
          )
        else
          SliverGridComics(
            titleCleanSurface: TitleCleanSurface.favorites,
            filterScope: FilterScope.local,
            comics: searchResults,
            selections: selectedComics,
            menuBuilder: (c) {
              return [
                if (!isAllFolder)
                  MenuEntry(
                    icon: Icons.delete,
                    text: "Delete".tl,
                    onClick: () {
                      LocalFavoritesManager().deleteComicWithId(
                        currentFolder,
                        c.id,
                        (c as FavoriteItem).type,
                      );
                    },
                  ),
                MenuEntry(
                  icon: Icons.check,
                  text: "Select".tl,
                  onClick: () {
                    setState(() {
                      if (!multiSelectMode) {
                        multiSelectMode = true;
                      }
                      if (selectedComics.containsKey(c as FavoriteItem)) {
                        selectedComics.remove(c);
                        _checkExitSelectMode();
                      } else {
                        selectedComics[c] = true;
                      }
                      lastSelectedIndex = searchResults.indexOf(c);
                    });
                  },
                ),
                MenuEntry(
                  icon: Icons.download,
                  text: "Download".tl,
                  onClick: () {
                    downloadComic(c as FavoriteItem);
                    context.showMessage(message: "Download started".tl);
                  },
                ),
                if (appdata.settings["onClickFavorite"] == "viewDetail")
                  MenuEntry(
                    icon: Icons.menu_book_outlined,
                    text: "Read".tl,
                    onClick: () {
                      App.mainNavigatorKey?.currentContext?.to(
                        () =>
                            ReaderWithLoading(id: c.id, sourceKey: c.sourceKey),
                      );
                    },
                  ),
              ];
            },
            onTap: (c, _) {
              final detailHeroID = 'fav_${c.id}_${c.sourceKey}'.hashCode;
              if (multiSelectMode) {
                setState(() {
                  if (selectedComics.containsKey(c as FavoriteItem)) {
                    selectedComics.remove(c);
                    _checkExitSelectMode();
                  } else {
                    selectedComics[c] = true;
                  }
                  lastSelectedIndex = searchResults.indexOf(c);
                });
              } else if (appdata.settings["onClickFavorite"] == "viewDetail") {
                TabletDualPaneController.openComicFromList(
                  id: c.id,
                  sourceKey: c.sourceKey,
                  cover: c.cover,
                  title: c.title,
                  heroID: detailHeroID,
                );
              } else {
                App.mainNavigatorKey?.currentContext?.to(
                  () => ReaderWithLoading(id: c.id, sourceKey: c.sourceKey),
                );
              }
            },
            onLongPressed: (c, _) {
              setState(() {
                if (!multiSelectMode) {
                  multiSelectMode = true;
                  if (!selectedComics.containsKey(c as FavoriteItem)) {
                    selectedComics[c] = true;
                  }
                  lastSelectedIndex = searchResults.indexOf(c);
                } else {
                  if (lastSelectedIndex != null) {
                    int start = lastSelectedIndex!;
                    int end = searchResults.indexOf(c as FavoriteItem);
                    if (start > end) {
                      int temp = start;
                      start = end;
                      end = temp;
                    }

                    for (int i = start; i <= end; i++) {
                      if (i == lastSelectedIndex) continue;

                      var comic = searchResults[i];
                      if (selectedComics.containsKey(comic)) {
                        selectedComics.remove(comic);
                      } else {
                        selectedComics[comic] = true;
                      }
                    }
                  }
                  lastSelectedIndex = searchResults.indexOf(c as FavoriteItem);
                }
                _checkExitSelectMode();
              });
            },
          ),
      ],
      ),
    );
    body = AppScrollBar(
      topPadding: 48,
      controller: scrollController,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: body,
      ),
    );
    return PopScope(
      canPop: !multiSelectMode && !searchMode,
      onPopInvokedWithResult: (didPop, result) {
        if (multiSelectMode) {
          setState(() {
            multiSelectMode = false;
            selectedComics.clear();
          });
        } else if (searchMode) {
          setState(() {
            searchMode = false;
            keyword = "";
            updateSearchResult();
          });
        }
      },
      child: body,
    );
  }

  void favoriteOption(String option) {
    var targetFolders = LocalFavoritesManager().folderNames
        .where((folder) => folder != favPage.folder)
        .toList();

    showPopUpWidget(
      App.rootContext,
      StatefulBuilder(
        builder: (context, setState) {
          return PopUpWidgetScaffold(
            title: favPage.folder ?? "Unselected".tl,
            body: Padding(
              padding: EdgeInsets.only(bottom: context.padding.bottom + 16),
              child: Container(
                constraints: const BoxConstraints(
                  maxHeight: 700,
                  maxWidth: 500,
                ),
                child: Column(
                  children: [
                    Expanded(
                      child: ListView.builder(
                        itemCount: targetFolders.length + 1,
                        itemBuilder: (context, index) {
                          if (index == targetFolders.length) {
                            return SizedBox(
                              height: 36,
                              child: Center(
                                child: TextButton(
                                  onPressed: () {
                                    newFolder().then((v) {
                                      setState(() {
                                        targetFolders = LocalFavoritesManager()
                                            .folderNames
                                            .where(
                                              (folder) =>
                                                  folder != favPage.folder,
                                            )
                                            .toList();
                                      });
                                    });
                                  },
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.add, size: 20),
                                      const SizedBox(width: 4),
                                      Text("New Folder".tl),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }
                          var folder = targetFolders[index];
                          var disabled = false;
                          if (selectedLocalFolders.isNotEmpty) {
                            if (added.contains(folder) &&
                                !added.contains(selectedLocalFolders.first)) {
                              disabled = true;
                            } else if (!added.contains(folder) &&
                                added.contains(selectedLocalFolders.first)) {
                              disabled = true;
                            }
                          }
                          return CheckboxListTile(
                            title: Row(
                              children: [
                                Text(folder),
                                const SizedBox(width: 8),
                              ],
                            ),
                            value: selectedLocalFolders.contains(folder),
                            onChanged: disabled
                                ? null
                                : (v) {
                                    setState(() {
                                      if (v!) {
                                        selectedLocalFolders.add(folder);
                                      } else {
                                        selectedLocalFolders.remove(folder);
                                      }
                                    });
                                  },
                          );
                        },
                      ),
                    ),
                    Center(
                      child: FilledButton(
                        onPressed: () {
                          if (selectedLocalFolders.isEmpty) {
                            return;
                          }
                          if (option == 'move') {
                            var comics = selectedComics.keys
                                .map((e) => e as FavoriteItem)
                                .toList();
                            for (var f in selectedLocalFolders) {
                              LocalFavoritesManager().batchMoveFavorites(
                                currentFolder,
                                f,
                                comics,
                              );
                            }
                          } else {
                            var comics = selectedComics.keys
                                .map((e) => e as FavoriteItem)
                                .toList();
                            for (var f in selectedLocalFolders) {
                              LocalFavoritesManager().batchCopyFavorites(
                                currentFolder,
                                f,
                                comics,
                              );
                            }
                          }
                          App.rootContext.pop();
                          updateComics();
                          _cancel();
                        },
                        child: Text(option == 'move' ? "Move".tl : "Add".tl),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _checkExitSelectMode() {
    if (selectedComics.isEmpty) {
      setState(() {
        multiSelectMode = false;
      });
    }
  }

  void _cancel() {
    setState(() {
      selectedComics.clear();
      multiSelectMode = false;
    });
  }

  void _deleteComicWithId() {
    var toBeDeleted = selectedComics.keys
        .map((e) => e as FavoriteItem)
        .toList();
    LocalFavoritesManager().batchDeleteComics(currentFolder, toBeDeleted);
    _cancel();
  }
}

class _ReorderComicsPage extends StatefulWidget {
  const _ReorderComicsPage(this.name, this.onReorder);

  final String name;

  final void Function(List<FavoriteItem>) onReorder;

  @override
  State<_ReorderComicsPage> createState() => _ReorderComicsPageState();
}

class _ReorderComicsPageState extends State<_ReorderComicsPage> {
  final _key = GlobalKey();
  var reorderWidgetKey = UniqueKey();
  final _scrollController = ScrollController();
  late var comics = LocalFavoritesManager().getFolderComics(widget.name);
  bool changed = false;

  static int _floatToInt8(double x) {
    return (x * 255.0).round() & 0xff;
  }

  Color lightenColor(Color color, double lightenValue) {
    int red = (_floatToInt8(color.r) + ((255 - color.r) * lightenValue))
        .round();
    int green = (_floatToInt8(color.g) * 255 + ((255 - color.g) * lightenValue))
        .round();
    int blue = (_floatToInt8(color.b) * 255 + ((255 - color.b) * lightenValue))
        .round();

    return Color.fromARGB(_floatToInt8(color.a), red, green, blue);
  }

  @override
  void dispose() {
    if (changed) {
      // Delay to ensure navigation is completed
      Future.delayed(const Duration(milliseconds: 200), () {
        LocalFavoritesManager().reorder(comics, widget.name);
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var type = appdata.settings['comicDisplayMode'];
    var tiles = comics.map((e) {
      var comicSource = e.type.comicSource;
      return ComicTile(
        titleCleanSurface: TitleCleanSurface.favorites,
        key: Key(e.hashCode.toString()),
        enableLongPressed: false,
        comic: Comic(
          e.name,
          e.coverPath,
          e.id,
          e.author,
          e.tags,
          type == 'detailed'
              ? "${e.time} | ${comicSource?.name ?? "Unknown"}"
              : "${e.type.comicSource?.name ?? "Unknown"} | ${e.time}",
          comicSource?.key ?? (e.type == ComicType.local ? "local" : "Unknown"),
          null,
          null,
        ),
      );
    }).toList();
    return Scaffold(
      appBar: Appbar(
        title: Text("Reorder".tl),
        actions: [
          Tooltip(
            message: "Information".tl,
            child: IconButton(
              icon: const Icon(Icons.info_outline),
              onPressed: () {
                showInfoDialog(
                  context: context,
                  title: "Reorder".tl,
                  content: "Long press and drag to reorder.".tl,
                );
              },
            ),
          ),
          Tooltip(
            message: "Reverse".tl,
            child: IconButton(
              icon: const Icon(Icons.swap_vert),
              onPressed: () {
                setState(() {
                  comics = comics.reversed.toList();
                  changed = true;
                });
              },
            ),
          ),
        ],
      ),
      body: ReorderableBuilder<FavoriteItem>(
        key: reorderWidgetKey,
        scrollController: _scrollController,
        longPressDelay: App.isDesktop
            ? const Duration(milliseconds: 100)
            : const Duration(milliseconds: 500),
        onReorder: (reorderFunc) {
          changed = true;
          setState(() {
            comics = reorderFunc(comics);
          });
          widget.onReorder(comics);
        },
        dragChildBoxDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: lightenColor(
            Theme.of(context).splashColor.withAlpha(255),
            0.2,
          ),
        ),
        builder: (children) {
          return GridView(
            key: _key,
            controller: _scrollController,
            gridDelegate: SliverGridDelegateWithComics(),
            children: children,
          );
        },
        children: tiles,
      ),
    );
  }
}

class _SelectUpdatePageNum extends StatefulWidget {
  const _SelectUpdatePageNum({
    required this.networkSource,
    this.networkFolder,
    super.key,
  });

  final String? networkFolder;
  final String networkSource;

  @override
  State<_SelectUpdatePageNum> createState() => _SelectUpdatePageNumState();
}

class _SelectUpdatePageNumState extends State<_SelectUpdatePageNum> {
  int updatePageNum = 9999999;

  String get _allPageText => 'All'.tl;

  List<String> get pageNumList => [
    '1',
    '2',
    '3',
    '5',
    '10',
    '20',
    '50',
    '100',
    '200',
    _allPageText,
  ];

  @override
  void initState() {
    updatePageNum =
        appdata.implicitData["local_favorites_update_page_num"] ?? 9999999;
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    var source = ComicSource.find(widget.networkSource);
    var sourceName = source?.name ?? widget.networkSource;
    var text = "The folder is Linked to @source".tlParams({
      "source": sourceName,
    });
    if (widget.networkFolder != null && widget.networkFolder!.isNotEmpty) {
      text += "\n${"Source Folder".tl}: ${widget.networkFolder}";
    }

    return Column(
      children: [
        Row(children: [Text(text)]),
        Row(
          children: [
            Text("Update the page number by the latest collection".tl),
            Spacer(),
            Select(
              current: updatePageNum.toString() == '9999999'
                  ? _allPageText
                  : updatePageNum.toString(),
              values: pageNumList,
              minWidth: 48,
              onTap: (index) {
                setState(() {
                  updatePageNum = int.parse(
                    pageNumList[index] == _allPageText
                        ? '9999999'
                        : pageNumList[index],
                  );
                  appdata.implicitData["local_favorites_update_page_num"] =
                      updatePageNum;
                  appdata.writeImplicitData();
                });
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _LocalFavoritesFilterDialog extends StatefulWidget {
  const _LocalFavoritesFilterDialog({
    required this.initQuery,
    required this.rawComics,
    required this.lookup,
    required this.tagMatcher,
    required this.updateConfig,
  });

  final FavoritesFilterQuery initQuery;
  final List<FavoriteItem> rawComics;
  final Map<String, String> lookup;
  final TagMatcher tagMatcher;
  final ValueChanged<FavoritesFilterQuery> updateConfig;

  @override
  State<_LocalFavoritesFilterDialog> createState() =>
      _LocalFavoritesFilterDialogState();
}

const readFilterList = ['All', 'UnCompleted', 'Completed'];

class _LocalFavoritesFilterDialogState
    extends State<_LocalFavoritesFilterDialog> {
  late List<String> selectedSources;
  late List<String> includeTags;
  late List<String> excludeTags;
  late String includeMode;
  late String readFilter;
  late bool showDateTags;

  String tagSearchKeyword = '';

  @override
  void initState() {
    super.initState();
    selectedSources = List.from(widget.initQuery.sources);
    includeTags = List.from(widget.initQuery.includeTags);
    excludeTags = List.from(widget.initQuery.excludeTags);
    includeMode = widget.initQuery.includeMode;
    readFilter = widget.initQuery.readStatus;
    showDateTags = widget.initQuery.showDateTags;
  }

  @override
  Widget build(BuildContext context) {
    final scopedByReadStatus = widget.rawComics.where((comic) {
      if (readFilter == 'All') return true;
      final history = HistoryManager().find(
        comic.id,
        ComicType(comic.sourceKey.hashCode),
      );
      if (readFilter == 'UnCompleted') {
        return history == null || history.page != history.maxPage;
      } else if (readFilter == 'Completed') {
        return history != null && history.page == history.maxPage;
      }
      return true;
    }).toList();

    final sourceCounts = <String, int>{};
    for (final comic in scopedByReadStatus) {
      final key = comic.sourceKey;
      sourceCounts[key] = (sourceCounts[key] ?? 0) + 1;
    }

    final scopedBySources = scopedByReadStatus.where((comic) {
      if (selectedSources.isEmpty) return true;
      return selectedSources.contains(comic.sourceKey);
    }).toList();

    final tagCounts = computeTagCounts(
      comics: scopedBySources,
      lookup: widget.lookup,
      showDateTags: showDateTags,
    );

    var tagEntries = tagCounts.entries.toList()
      ..sort((a, b) {
        final cmp = b.value.compareTo(a.value);
        if (cmp != 0) return cmp;
        return a.key.compareTo(b.key);
      });

    if (tagSearchKeyword.trim().isNotEmpty) {
      final normKeyword = normalizeTagKey(tagSearchKeyword);
      tagEntries = tagEntries.where((e) {
        final normTag = normalizeTagKey(e.key);
        return normTag.contains(normKeyword) ||
            e.key.toLowerCase().contains(tagSearchKeyword.toLowerCase());
      }).toList();
    }

    return ContentDialog(
      title: "Filter".tl,
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text("Filter reading status".tl),
                trailing: Select(
                  current: readFilter.tl,
                  values: readFilterList.map((e) => e.tl).toList(),
                  minWidth: 64,
                  onTap: (index) {
                    setState(() {
                      readFilter = readFilterList[index];
                    });
                  },
                ),
              ),
              const Divider(height: 24),

              Row(
                children: [
                  Text(
                    "Sources".tl,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const Spacer(),
                  if (selectedSources.isNotEmpty)
                    TextButton(
                      onPressed: () {
                        setState(() {
                          selectedSources.clear();
                        });
                      },
                      child: Text("Clear".tl),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (sourceCounts.isEmpty)
                Text("None".tl, style: Theme.of(context).textTheme.bodySmall)
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: sourceCounts.entries.map((e) {
                    final sourceKey = e.key;
                    final count = e.value;
                    final source = ComicSource.find(sourceKey);
                    final sourceName = sourceKey == 'local'
                        ? "Local".tl
                        : (source?.name ?? "Unknown Source".tl);
                    final isSelected = selectedSources.contains(sourceKey);
                    return FilterChip(
                      selected: isSelected,
                      label: Text('$sourceName ($count)'),
                      onSelected: (val) {
                        setState(() {
                          if (val) {
                            selectedSources.add(sourceKey);
                          } else {
                            selectedSources.remove(sourceKey);
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
              const Divider(height: 24),

              Row(
                children: [
                  Text(
                    "Tags".tl,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const Spacer(),
                  Text("Show Date Tags".tl),
                  Switch(
                    value: showDateTags,
                    onChanged: (val) {
                      setState(() {
                        showDateTags = val;
                      });
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),

              Row(
                children: [
                  Text("Inclusion Mode".tl),
                  const Spacer(),
                  SegmentedButton<String>(
                    segments: [
                      ButtonSegment(
                        value: 'all',
                        label: Text("Match All".tl),
                      ),
                      ButtonSegment(
                        value: 'any',
                        label: Text("Match Any".tl),
                      ),
                    ],
                    selected: {includeMode},
                    onSelectionChanged: (val) {
                      setState(() {
                        includeMode = val.first;
                      });
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),

              TextField(
                decoration: InputDecoration(
                  hintText: "Search Tags".tl,
                  prefixIcon: const Icon(Icons.search, size: 20),
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onChanged: (val) {
                  setState(() {
                    tagSearchKeyword = val;
                  });
                },
              ),
              if (tagSearchKeyword.trim().isNotEmpty && tagEntries.length >= 2) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    FilledButton.tonal(
                      onPressed: () {
                        final targets = tagEntries.take(100).map((e) => e.key).toList();
                        void applyInclude() {
                          setState(() {
                            for (final t in targets) {
                              if (!includeTags.contains(t)) includeTags.add(t);
                              excludeTags.remove(t);
                            }
                            includeMode = 'any';
                          });
                          if (tagEntries.length > 100) {
                            context.showMessage(message: 'Applied to first 100 tags'.tl);
                          }
                        }

                        if (includeTags.isNotEmpty && includeMode == 'all') {
                          showDialog(
                            context: context,
                            builder: (ctx) => ContentDialog(
                              title: 'Change inclusion mode?'.tl,
                              content: Text('Change inclusion mode to Match Any?'.tl),
                              actions: [
                                Button.outlined(
                                  onPressed: () => Navigator.pop(ctx),
                                  child: Text('Cancel'.tl),
                                ),
                                Button.filled(
                                  onPressed: () {
                                    Navigator.pop(ctx);
                                    applyInclude();
                                  },
                                  child: Text('Confirm'.tl),
                                ),
                              ],
                            ),
                          );
                        } else {
                          applyInclude();
                        }
                      },
                      child: Text('Include All (@a)'.tlParams({'a': tagEntries.length > 100 ? '100' : tagEntries.length.toString()})),
                    ),
                    FilledButton.tonal(
                      onPressed: () {
                        final targets = tagEntries.take(100).map((e) => e.key).toList();
                        setState(() {
                          for (final t in targets) {
                            if (!excludeTags.contains(t)) excludeTags.add(t);
                            includeTags.remove(t);
                          }
                        });
                        if (tagEntries.length > 100) {
                          context.showMessage(message: 'Applied to first 100 tags'.tl);
                        }
                      },
                      child: Text('Exclude All (@a)'.tlParams({'a': tagEntries.length > 100 ? '100' : tagEntries.length.toString()})),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),

              Container(
                constraints: const BoxConstraints(maxHeight: 260),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: context.colorScheme.outlineVariant,
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                padding: const EdgeInsets.all(8),
                child: tagEntries.isEmpty
                    ? Center(
                        child: Text("None".tl, style: Theme.of(context).textTheme.bodyMedium),
                      )
                    : SingleChildScrollView(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: tagEntries.map((e) {
                            final tag = e.key;
                            final count = e.value;
                            final isInc = includeTags.contains(tag);
                            final isExc = excludeTags.contains(tag);

                            Color? chipColor;
                            IconData? chipIcon;
                            if (isInc) {
                              chipColor = context.colorScheme.primaryContainer;
                              chipIcon = Icons.add_circle_outline;
                            } else if (isExc) {
                              chipColor = context.colorScheme.errorContainer;
                              chipIcon = Icons.remove_circle_outline;
                            }

                            return FilterChip(
                              selected: isInc || isExc,
                              backgroundColor: chipColor,
                              selectedColor: chipColor,
                              avatar: chipIcon != null ? Icon(chipIcon, size: 16) : null,
                              label: Text('$tag ($count)'),
                              onSelected: (_) {
                                setState(() {
                                  if (!isInc && !isExc) {
                                    includeTags.add(tag);
                                  } else if (isInc) {
                                    includeTags.remove(tag);
                                    excludeTags.add(tag);
                                  } else {
                                    excludeTags.remove(tag);
                                  }
                                });
                              },
                            );
                          }).toList(),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            setState(() {
              selectedSources.clear();
              includeTags.clear();
              excludeTags.clear();
              includeMode = 'all';
              readFilter = readFilterList[0];
              showDateTags = false;
              tagSearchKeyword = '';
            });
          },
          child: Text("Reset".tl),
        ),
        FilledButton(
          onPressed: () {
            Navigator.pop(context);
            widget.updateConfig(
              FavoritesFilterQuery(
                sources: selectedSources,
                includeTags: includeTags,
                excludeTags: excludeTags,
                includeMode: includeMode,
                readStatus: readFilter,
                showDateTags: showDateTags,
              ),
            );
          },
          child: Text("Confirm".tl),
        ),
      ],
    );
  }
}
