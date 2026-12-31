part of 'favorites_page.dart';

Future<bool> _deleteComic(
  String cid,
  String? fid,
  String sourceKey,
  String? favId, {
  String? snapshotFolderId,
}) async {
  var source = ComicSource.find(sourceKey);
  if (source == null) {
    return false;
  }

  var result = false;

  await showDialog(
    context: App.rootContext,
    builder: (context) {
      bool loading = false;
      return StatefulBuilder(
        builder: (context, setState) {
          return ContentDialog(
            title: "Remove".tl,
            content: Text(
              "Remove comic from favorite?".tl,
            ).paddingHorizontal(16),
            actions: [
              Button.filled(
                isLoading: loading,
                color: context.colorScheme.error,
                onPressed: () async {
                  setState(() {
                    loading = true;
                  });
                  var res = await source.favoriteData!.addOrDelFavorite!(
                    cid,
                    fid ?? '',
                    false,
                    favId,
                  );
                  if (res.success) {
                    try {
                      NetworkFavoriteSnapshotStore().removeComic(
                        sourceKey: sourceKey,
                        folderId: snapshotFolderId,
                        comicId: cid,
                      );
                    } catch (_) {}
                    // Invalidate network cache so next loads fetch fresh data
                    NetworkCacheManager().clear();
                    context.showMessage(message: "Deleted".tl);
                    result = true;
                    context.pop();
                  } else {
                    setState(() {
                      loading = false;
                    });
                    context.showMessage(message: res.errorMessage!);
                  }
                },
                child: Text("Confirm".tl),
              ),
            ],
          );
        },
      );
    },
  );

  return result;
}

/// Wraps the original network-favorite loaders: passive snapshot
/// observation only, no extra fetching. Incomplete refreshes only
/// upsert; deletion happens solely on proven-complete refresh.
class _NetFavSnapshotRecorder {
  _NetFavSnapshotRecorder({
    required this.sourceKey,
    required this.folderId,
    this.title,
  });

  final String sourceKey;
  final String folderId;
  final String? title;

  int? _generation;
  int _nextExpectedPage = 1;
  bool _continuous = false;
  String? _expectedCursor;
  bool _cursorStarted = false;
  int _cursorPageNo = 1;

  bool get enabled {
    try {
      return TopicRepository().loadScope().networkFavoriteSnapshotEnabled;
    } catch (_) {
      return true;
    }
  }

  List<Comic> loadCached() {
    if (!enabled) return const [];
    try {
      return NetworkFavoriteSnapshotStore().loadScopeComics(
        sourceKey,
        folderId,
      );
    } catch (_) {
      return const [];
    }
  }

  Future<Res<List<Comic>>> wrapPage(
    int page,
    Future<Res<List<Comic>>> Function() load,
  ) async {
    if (page == 1) {
      _generation = enabled
          ? NetworkFavoriteSnapshotStore().beginRefreshGeneration(
              sourceKey,
              folderId,
              title: title,
            )
          : null;
      _nextExpectedPage = 1;
      _continuous = true;
    }
    final res = await load();
    if (res.success && enabled && _generation != null) {
      final maxPage = res.subData is int ? res.subData as int : null;
      final inSequence = _continuous && page == _nextExpectedPage;
      final isComplete =
          inSequence &&
          (res.data.isEmpty ||
              (maxPage != null && maxPage > 0 && page >= maxPage));
      if (inSequence) {
        _nextExpectedPage++;
      } else {
        _continuous = false;
      }
      try {
        NetworkFavoriteSnapshotStore().recordPage(
          sourceKey: sourceKey,
          folderId: folderId,
          generation: _generation!,
          pageNo: page,
          comics: res.data,
          maxPage: maxPage,
          isComplete: isComplete,
          title: title,
        );
      } catch (_) {}
    }
    return res;
  }

  Future<Res<List<Comic>>> wrapNext(
    String? next,
    Future<Res<List<Comic>>> Function() load,
  ) async {
    if (next == null) {
      _generation = enabled
          ? NetworkFavoriteSnapshotStore().beginRefreshGeneration(
              sourceKey,
              folderId,
              title: title,
            )
          : null;
      _cursorStarted = true;
      _continuous = true;
      _expectedCursor = null;
      _cursorPageNo = 1;
    }
    final res = await load();
    if (res.success && enabled && _generation != null) {
      final inSequence =
          _cursorStarted && _continuous && next == _expectedCursor;
      final isComplete =
          inSequence && (res.data.isEmpty || res.subData == null);
      final pageNo = _cursorPageNo;
      if (inSequence) {
        _cursorPageNo++;
        _expectedCursor = res.subData?.toString();
      } else {
        _continuous = false;
      }
      try {
        NetworkFavoriteSnapshotStore().recordPage(
          sourceKey: sourceKey,
          folderId: folderId,
          generation: _generation!,
          pageNo: pageNo,
          comics: res.data,
          isComplete: isComplete,
          title: title,
        );
      } catch (_) {}
    }
    return res;
  }
}

class NetworkFavoritePage extends StatelessWidget {
  const NetworkFavoritePage(this.data, {super.key});

  final FavoriteData data;

  @override
  Widget build(BuildContext context) {
    return data.multiFolder
        ? _MultiFolderFavoritesPage(data)
        : _NormalFavoritePage(data);
  }
}

class _NormalFavoritePage extends StatefulWidget {
  const _NormalFavoritePage(this.data);

  final FavoriteData data;

  @override
  State<_NormalFavoritePage> createState() => _NormalFavoritePageState();
}

class _NormalFavoritePageState extends State<_NormalFavoritePage> {
  final comicListKey = GlobalKey<ComicListState>();
  late final _NetFavSnapshotRecorder _recorder = _NetFavSnapshotRecorder(
    sourceKey: widget.data.key,
    folderId: '',
    title: widget.data.title,
  );
  late final List<Comic> _cached = _recorder.loadCached();

  void showFolders() {
    context
        .findAncestorStateOfType<_FavoritesPageState>()!
        .showFolderSelector();
  }

  @override
  Widget build(BuildContext context) {
    return ComicList(
      surface: 'networkFavorites',
      key: comicListKey,
      filterContext: FilterContext.favorites,
      leadingSliver: SliverAppbar(
        style: context.width < changePoint
            ? AppbarStyle.shadow
            : AppbarStyle.blur,
        leading: Tooltip(
          message: "Folders".tl,
          child: context.width <= _kTwoPanelChangeWidth
              ? IconButton(
                  icon: const Icon(Icons.menu),
                  color: context.colorScheme.primary,
                  onPressed: showFolders,
                )
              : null,
        ),
        title: GestureDetector(
          onTap: context.width < _kTwoPanelChangeWidth ? showFolders : null,
          child: Text(widget.data.title),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.filter_alt_outlined),
            tooltip: 'Page Filter Settings'.tl,
            onPressed: () {
              openContentFilterPage(
                context,
                initialContext: FilterContext.favorites,
                initialSourceKey: widget.data.key,
              );
            },
          ),
          Tooltip(
            message: "Refresh".tl,
            child: IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: () {
                // Force refresh bypassing cache
                NetworkCacheManager().clear();
                comicListKey.currentState!.refresh();
              },
            ),
          ),
          MenuButton(
            entries: [
              MenuEntry(
                icon: Icons.sync,
                text: "Convert to local".tl,
                onClick: () {
                  importNetworkFolder(widget.data.key, 9999999, null, null);
                },
              ),
            ],
          ),
        ],
      ),
      errorLeading: Appbar(
        leading: Tooltip(
          message: "Folders".tl,
          child: context.width <= _kTwoPanelChangeWidth
              ? IconButton(
                  icon: const Icon(Icons.menu),
                  color: context.colorScheme.primary,
                  onPressed: context
                      .findAncestorStateOfType<_FavoritesPageState>()!
                      .showFolderSelector,
                )
              : null,
        ),
        title: GestureDetector(
          onTap: context.width < _kTwoPanelChangeWidth ? showFolders : null,
          child: Text(widget.data.title),
        ),
      ),
      initialData: _cached.isEmpty ? null : {1: _cached},
      revalidateInitialData: _cached.isNotEmpty,
      onInitialRevalidateError: (_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Showing cached snapshot; refresh failed'.tl)),
        );
      },
      loadPage: widget.data.loadComic == null
          ? null
          : (i) => _recorder.wrapPage(i, () => widget.data.loadComic!(i)),
      loadNext: widget.data.loadNext == null
          ? null
          : (next) =>
                _recorder.wrapNext(next, () => widget.data.loadNext!(next)),
      menuBuilder: (comic) {
        return [
          MenuEntry(
            icon: Icons.delete_outline,
            text: "Remove".tl,
            onClick: () async {
              var res = await _deleteComic(
                comic.id,
                null,
                comic.sourceKey,
                comic.favoriteId,
                snapshotFolderId: '',
              );
              if (res) {
                comicListKey.currentState!.remove(comic);
              }
            },
          ),
        ];
      },
      enablePageStorage: true,
    );
  }
}

class _MultiFolderFavoritesPage extends StatefulWidget {
  const _MultiFolderFavoritesPage(this.data);

  final FavoriteData data;

  @override
  State<_MultiFolderFavoritesPage> createState() =>
      _MultiFolderFavoritesPageState();
}

class _MultiFolderFavoritesPageState extends State<_MultiFolderFavoritesPage> {
  bool _loading = true;

  String? _errorMessage;

  Map<String, String>? folders;

  void showFolders() {
    context
        .findAncestorStateOfType<_FavoritesPageState>()!
        .showFolderSelector();
  }

  void loadPage() async {
    var res = await widget.data.loadFolders!();
    _loading = false;
    if (res.error) {
      setState(() {
        _errorMessage = res.errorMessage;
      });
    } else {
      setState(() {
        folders = res.data;
      });
    }
  }

  void openFolder(String key, String title) {
    context.to(() => _FavoriteFolder(widget.data, key, title));
  }

  @override
  Widget build(BuildContext context) {
    var sliverAppBar = SliverAppbar(
      style: context.width < changePoint
          ? AppbarStyle.shadow
          : AppbarStyle.blur,
      leading: Tooltip(
        message: "Folders".tl,
        child: context.width <= _kTwoPanelChangeWidth
            ? IconButton(
                icon: const Icon(Icons.menu),
                color: context.colorScheme.primary,
                onPressed: showFolders,
              )
            : null,
      ),
      title: GestureDetector(
        onTap: context.width < _kTwoPanelChangeWidth ? showFolders : null,
        child: Text(widget.data.title),
      ),
    );

    var appBar = Appbar(
      leading: Tooltip(
        message: "Folders".tl,
        child: context.width <= _kTwoPanelChangeWidth
            ? IconButton(
                icon: const Icon(Icons.menu),
                color: context.colorScheme.primary,
                onPressed: showFolders,
              )
            : null,
      ),
      title: GestureDetector(
        onTap: context.width < _kTwoPanelChangeWidth ? showFolders : null,
        child: Text(widget.data.title),
      ),
    );

    if (_loading) {
      loadPage();
      return Column(
        children: [
          appBar,
          const Expanded(child: Center(child: CircularProgressIndicator())),
        ],
      );
    } else if (_errorMessage != null) {
      return Column(
        children: [
          appBar,
          Expanded(
            child: NetworkError(
              message: _errorMessage!,
              withAppbar: false,
              retry: () {
                setState(() {
                  _loading = true;
                  _errorMessage = null;
                });
              },
            ),
          ),
        ],
      );
    } else {
      var length = folders!.length;
      if (widget.data.allFavoritesId != null) length++;
      final keys = folders!.keys.toList();

      return SmoothCustomScrollView(
        slivers: [
          sliverAppBar,
          SliverGridViewWithFixedItemHeight(
            delegate: SliverChildBuilderDelegate(childCount: length, (
              context,
              i,
            ) {
              if (widget.data.allFavoritesId != null) {
                if (i == 0) {
                  return _FolderTile(
                    name: "All".tl,
                    onTap: () =>
                        openFolder(widget.data.allFavoritesId!, "All".tl),
                  );
                } else {
                  i--;
                  return _FolderTile(
                    name: folders![keys[i]]!,
                    onTap: () => openFolder(keys[i], folders![keys[i]]!),
                    deleteFolder: widget.data.deleteFolder == null
                        ? null
                        : () => widget.data.deleteFolder!(keys[i]),
                    updateState: () => setState(() {
                      _loading = true;
                    }),
                  );
                }
              } else {
                return _FolderTile(
                  name: folders![keys[i]]!,
                  onTap: () => openFolder(keys[i], folders![keys[i]]!),
                  deleteFolder: widget.data.deleteFolder == null
                      ? null
                      : () => widget.data.deleteFolder!(keys[i]),
                  updateState: () => setState(() {
                    _loading = true;
                  }),
                );
              }
            }),
            maxCrossAxisExtent: 450,
            itemHeight: 52,
          ),
          if (widget.data.addFolder != null)
            SliverToBoxAdapter(
              child: SizedBox(
                height: 60,
                width: double.infinity,
                child: Center(
                  child: TextButton(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text("Create a folder".tl),
                        const Icon(Icons.add, size: 18),
                      ],
                    ),
                    onPressed: () {
                      showDialog(
                        context: context,
                        builder: (context) {
                          return _CreateFolderDialog(
                            widget.data,
                            () => setState(() {
                              _loading = true;
                            }),
                          );
                        },
                      );
                    },
                  ),
                ),
              ),
            ),
        ],
      );
    }
  }
}

class _FolderTile extends StatelessWidget {
  const _FolderTile({
    required this.name,
    required this.onTap,
    this.deleteFolder,
    this.updateState,
  });

  final String name;

  final Future<Res<bool>> Function()? deleteFolder;

  final void Function()? updateState;

  final void Function() onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              Icon(
                Icons.folder,
                size: 28,
                color: Theme.of(context).colorScheme.secondary,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    name,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
              if (deleteFolder != null)
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => onDeleteFolder(context),
                )
              else
                const Icon(Icons.arrow_right),
            ],
          ),
        ),
      ),
    );
  }

  void onDeleteFolder(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) {
        bool loading = false;
        return StatefulBuilder(
          builder: (context, setState) {
            return ContentDialog(
              title: "Delete".tl,
              content: Text("Delete folder?".tl).paddingHorizontal(16),
              actions: [
                Button.filled(
                  isLoading: loading,
                  color: context.colorScheme.error,
                  onPressed: () async {
                    setState(() {
                      loading = true;
                    });
                    var res = await deleteFolder!();
                    if (res.success) {
                      context.showMessage(message: "Deleted".tl);
                      context.pop();
                      updateState?.call();
                    } else {
                      setState(() {
                        loading = false;
                      });
                      context.showMessage(message: res.errorMessage!);
                    }
                  },
                  child: Text("Confirm".tl),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _CreateFolderDialog extends StatefulWidget {
  const _CreateFolderDialog(this.data, this.updateState);

  final FavoriteData data;

  final void Function() updateState;

  @override
  State<_CreateFolderDialog> createState() => _CreateFolderDialogState();
}

class _CreateFolderDialogState extends State<_CreateFolderDialog> {
  var controller = TextEditingController();
  bool loading = false;

  @override
  Widget build(BuildContext context) {
    return ContentDialog(
      title: "Create a folder".tl,
      content: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
            child: TextField(
              controller: controller,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                labelText: "name".tl,
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
      actions: [
        Button.filled(
          isLoading: loading,
          onPressed: () {
            setState(() {
              loading = true;
            });
            widget.data.addFolder!(controller.text).then((b) {
              if (b.error) {
                context.showMessage(message: b.errorMessage!);
                setState(() {
                  loading = false;
                });
              } else {
                context.pop();
                context.showMessage(message: "Created successfully".tl);
                widget.updateState();
              }
            });
          },
          child: Text("Submit".tl),
        ),
      ],
    );
  }
}

class _FavoriteFolder extends StatefulWidget {
  const _FavoriteFolder(this.data, this.folderID, this.title);

  final FavoriteData data;

  final String folderID;

  final String title;

  @override
  State<_FavoriteFolder> createState() => _FavoriteFolderState();
}

class _FavoriteFolderState extends State<_FavoriteFolder> {
  final comicListKey = GlobalKey<ComicListState>();
  late final _NetFavSnapshotRecorder _recorder = _NetFavSnapshotRecorder(
    sourceKey: widget.data.key,
    folderId: widget.folderID,
    title: widget.title,
  );
  late final List<Comic> _cached = _recorder.loadCached();

  FavoriteData get data => widget.data;
  String get folderID => widget.folderID;
  String get title => widget.title;

  @override
  Widget build(BuildContext context) {
    return ComicList(
      surface: 'networkFavorites',
      key: comicListKey,
      filterContext: FilterContext.favorites,
      enablePageStorage: true,
      leadingSliver: SliverAppbar(
        title: Text(title),
        actions: [
          IconButton(
            icon: const Icon(Icons.filter_alt_outlined),
            tooltip: 'Page Filter Settings'.tl,
            onPressed: () {
              openContentFilterPage(
                context,
                initialContext: FilterContext.favorites,
                initialSourceKey: data.key,
              );
            },
          ),
          MenuButton(
            entries: [
              MenuEntry(
                icon: Icons.sync,
                text: "Convert to local".tl,
                onClick: () {
                  importNetworkFolder(data.key, 9999999, title, folderID);
                },
              ),
            ],
          ),
        ],
      ),
      errorLeading: Appbar(title: Text(title)),
      initialData: _cached.isEmpty ? null : {1: _cached},
      revalidateInitialData: _cached.isNotEmpty,
      onInitialRevalidateError: (_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Showing cached snapshot; refresh failed'.tl)),
        );
      },
      loadPage: data.loadComic == null
          ? null
          : (i) => _recorder.wrapPage(i, () => data.loadComic!(i, folderID)),
      loadNext: data.loadNext == null
          ? null
          : (next) =>
                _recorder.wrapNext(next, () => data.loadNext!(next, folderID)),
      menuBuilder: (comic) {
        return [
          MenuEntry(
            icon: Icons.delete_outline,
            text: "Remove".tl,
            onClick: () async {
              var res = await _deleteComic(
                comic.id,
                null,
                comic.sourceKey,
                comic.favoriteId,
                snapshotFolderId: folderID,
              );
              if (res) {
                comicListKey.currentState!.remove(comic);
              }
            },
          ),
        ];
      },
    );
  }
}
