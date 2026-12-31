part of 'comic_page.dart';

abstract mixin class ComicPageAction {
  BuildContext get context;

  void update();

  ComicDetails get comic;

  ComicSource get comicSource => ComicSource.find(comic.sourceKey)!;

  ComicSource? get comicSourceOrNull => ComicSource.find(comic.sourceKey);

  /// Local/imported detail (or source uninstalled): online-only
  /// actions must degrade instead of crashing on a missing source.
  bool get isLocalDetail => comicSourceOrNull == null;

  History? get history;

  bool isLiking = false;

  bool isLiked = false;

  void likeOrUnlike() async {
    if (isLiking || comicSourceOrNull?.likeOrUnlikeComic == null) return;
    isLiking = true;
    update();
    var res = await comicSource.likeOrUnlikeComic!(comic.id, isLiked);
    if (res.error) {
      App.rootContext.showMessage(message: res.errorMessage!);
    } else {
      isLiked = !isLiked;
    }
    isLiking = false;
    update();
  }

  /// whether the comic is added to local favorite
  bool isAddToLocalFav = false;

  /// whether the comic is favorite on the server
  bool isFavorite = false;

  FavoriteItem _toFavoriteItem() {
    var tags = <String>[];
    for (var e in comic.tags.entries) {
      tags.addAll(e.value.map((tag) => '${e.key}:$tag'));
    }
    return FavoriteItem(
      id: comic.id,
      name: comic.title,
      coverPath: comic.cover,
      author: comic.subTitle ?? comic.uploader ?? '',
      type: comic.comicType,
      tags: tags,
    );
  }

  void openFavPanel() {
    showSideBar(
      App.rootContext,
      _FavoritePanel(
        cid: comic.id,
        type: comic.comicType,
        isFavorite: isFavorite,
        onFavorite: (local, network) {
          if (network != null) {
            isFavorite = network;
          }
          if (local != null) {
            isAddToLocalFav = local;
          }
          update();
        },
        favoriteItem: _toFavoriteItem(),
        updateTime: comic.findUpdateTime(),
      ),
    );
  }

  void quickFavorite() {
    var folder = appdata.settings['quickFavorite'];
    if (folder is! String) {
      return;
    }
    LocalFavoritesManager().addComic(
      folder,
      _toFavoriteItem(),
      null,
      comic.findUpdateTime(),
    );
    isAddToLocalFav = true;
    update();
    App.rootContext.showMessage(message: "Added".tl);
  }

  void share() {
    var text = comic.title;
    if (comic.url != null) {
      text += '\n${comic.url}';
    }
    Share.shareText(text);
  }

  /// read the comic
  ///
  /// [ep] the episode number, start from 1
  ///
  /// [page] the page number, start from 1
  ///
  /// [group] the chapter group number, start from 1
  void read([int? ep, int? page, int? group, bool keepSidebar = false]) {
    final hostTab = TabItemScope.of(context);
    final snapshot = hostTab?.progressSnapshot;
    final int targetEp;
    final int targetPage;
    final int? targetGroup;
    final bool isLocked;

    if (ep != null) {
      targetEp = ep;
      targetPage = page ?? 1;
      targetGroup = group;
      isLocked = false;
    } else {
      if (snapshot?.ep != null) {
        targetEp = snapshot!.ep!;
        targetPage = page ?? snapshot.page ?? 1;
        targetGroup = snapshot.group;
      } else {
        targetEp = history?.ep ?? 1;
        targetPage = page ?? history?.page ?? 1;
        targetGroup = history?.group;
      }
      isLocked = !(hostTab?.historySyncUnlocked ?? true);
    }

    // Prepare upgraded history and persist changes BEFORE entering route builder
    History useHistory;
    if (history != null) {
      useHistory = HistoryManager.upgradeHistoryFromModel(history!, comic);
      if (!isLocked && useHistory.title != history!.title) {
        // Persist upgrade now (outside of route builder) to avoid setState during build
        HistoryManager().addHistory(useHistory);
      }
    } else {
      useHistory = History.fromModel(
        model: comic,
        ep: targetEp,
        page: targetPage,
        group: targetGroup,
      );
    }

    final readerWidget = Reader(
      type: comic.comicType,
      cid: comic.id,
      name: comic.title,
      chapters: comic.chapters,
      initialChapter: targetEp,
      initialPage: targetPage,
      initialChapterGroup: targetGroup,
      history: useHistory,
      author: comic.findAuthor() ?? '',
      tags: comic.plainTags,
      tagsMap: comic.tags,
      hostTab: hostTab,
      initialHistorySyncLocked: isLocked,
    );

    if (keepSidebar) {
      final nav =
          App.contentNavigatorKey?.currentState ??
          App.mainNavigatorKey?.currentState;
      if (nav != null) {
        nav.push(AppPageRoute(builder: (_) => readerWidget)).then((_) {
          onReadEnd();
        });
        return;
      }
    }

    App.rootContext.to(() => readerWidget).then((_) {
      onReadEnd();
    });
  }

  void continueRead([bool keepSidebar = false]) {
    read(null, null, null, keepSidebar);
  }

  void onReadEnd();

  void download() async {
    if (isLocalDetail) {
      App.rootContext.showMessage(message: "The comic is downloaded".tl);
      return;
    }
    if (LocalManager().isDownloading(comic.id, comic.comicType)) {
      App.rootContext.showMessage(message: "The comic is downloading".tl);
      return;
    }
    if (comic.chapters == null &&
        LocalManager().isDownloaded(comic.id, comic.comicType, 0)) {
      App.rootContext.showMessage(message: "The comic is downloaded".tl);
      return;
    }

    if (comicSource.archiveDownloader != null) {
      bool useNormalDownload = false;
      List<ArchiveInfo>? archives;
      int selected = -1;
      bool isLoading = false;
      bool isGettingLink = false;
      await showDialog(
        context: App.rootContext,
        builder: (context) {
          return StatefulBuilder(
            builder: (context, setState) {
              return ContentDialog(
                title: "Download".tl,
                content: RadioGroup<int>(
                  groupValue: selected,
                  onChanged: (v) {
                    setState(() {
                      selected = v ?? selected;
                    });
                  },
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      RadioListTile<int>(value: -1, title: Text("Normal".tl)),
                      ExpansionTile(
                        title: Text("Archive".tl),
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.zero,
                        ),
                        collapsedShape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.zero,
                        ),
                        onExpansionChanged: (b) {
                          if (!isLoading && b && archives == null) {
                            isLoading = true;
                            comicSource.archiveDownloader!
                                .getArchives(comic.id)
                                .then((value) {
                                  if (value.success) {
                                    archives = value.data;
                                  } else {
                                    App.rootContext.showMessage(
                                      message: value.errorMessage!,
                                    );
                                  }
                                  setState(() {
                                    isLoading = false;
                                  });
                                });
                          }
                        },
                        children: [
                          if (archives == null)
                            const ListLoadingIndicator().toCenter()
                          else
                            for (int i = 0; i < archives!.length; i++)
                              RadioListTile<int>(
                                value: i,
                                title: Text(archives![i].title),
                                subtitle: Text(archives![i].description),
                              ),
                        ],
                      ),
                    ],
                  ),
                ),
                actions: [
                  Button.filled(
                    isLoading: isGettingLink,
                    onPressed: () async {
                      if (selected == -1) {
                        useNormalDownload = true;
                        context.pop();
                        return;
                      }
                      setState(() {
                        isGettingLink = true;
                      });
                      var res = await comicSource.archiveDownloader!
                          .getDownloadUrl(comic.id, archives![selected].id);
                      if (res.error) {
                        App.rootContext.showMessage(message: res.errorMessage!);
                        setState(() {
                          isGettingLink = false;
                        });
                      } else if (context.mounted) {
                        if (res.data.isNotEmpty) {
                          LocalManager().addTask(
                            ArchiveDownloadTask(res.data, comic),
                          );
                          App.rootContext.showMessage(
                            message: "Download started".tl,
                          );
                        }
                        context.pop();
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
      if (!useNormalDownload) {
        return;
      }
    }

    if (comic.chapters == null) {
      LocalManager().addTask(
        ImagesDownloadTask(
          source: comicSource,
          comicId: comic.id,
          comic: comic,
        ),
      );
    } else {
      List<int>? selected;
      var downloaded = <int>[];
      var localComic = LocalManager().find(comic.id, comic.comicType);
      if (localComic != null) {
        for (int i = 0; i < comic.chapters!.length; i++) {
          if (localComic.downloadedChapters.contains(
            comic.chapters!.ids.elementAt(i),
          )) {
            downloaded.add(i);
          }
        }
      }
      await showSideBar(
        App.rootContext,
        _SelectDownloadChapter(
          comic.chapters!.titles.toList(),
          (v) => selected = v,
          downloaded,
        ),
      );
      if (selected == null) return;
      LocalManager().addTask(
        ImagesDownloadTask(
          source: comicSource,
          comicId: comic.id,
          comic: comic,
          chapters: selected!.map((i) {
            return comic.chapters!.ids.elementAt(i);
          }).toList(),
        ),
      );
    }
    App.rootContext.showMessage(message: "Download started".tl);
    update();
  }

  void onTapTag(String tag, String namespace) {
    final target = comicSourceOrNull?.handleClickTagEvent?.call(namespace, tag);
    if (target == null) return;
    if (TabletDualPaneController.enabled ||
        TabletDualPaneController.tabsEnabled) {
      TabletDualPaneController.openJumpTarget(target);
      return;
    }
    final context = App.mainNavigatorKey!.currentContext!;
    target.jump(context);
  }

  void editLocalDetail() async {
    final local = LocalManager().find(comic.id, comic.comicType);
    if (local == null) return;
    final descCtrl = TextEditingController(text: comic.description ?? '');
    final tagsCtrl = TextEditingController(
      text: comic.tags.entries
          .map((e) => '${e.key}: ${e.value.join(', ')}')
          .join('\n'),
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => ContentDialog(
        title: 'Edit detail'.tl,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: descCtrl,
                maxLines: 5,
                decoration: InputDecoration(labelText: 'Description'.tl),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: tagsCtrl,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText: 'Tags'.tl,
                  hintText: 'namespace: tag1, tag2',
                ),
              ),
            ],
          ),
        ),
        actions: [
          Button.text(
            onPressed: () => ctx.pop(false),
            child: Text('Cancel'.tl),
          ),
          Button.filled(onPressed: () => ctx.pop(true), child: Text('Save'.tl)),
        ],
      ),
    );
    if (ok == true) {
      saveManualLocalDetail(
        local,
        description: descCtrl.text,
        tagsText: tagsCtrl.text,
      );
      update();
    }
  }

  void showMoreActions() {
    final pageContext = context;
    // Menu belongs to the pane hosting this detail page: push on the
    // pane Navigator with pane-local coordinates, not the root window
    // (which put it in the top pane in top/bottom layouts).
    final menuContext = pageContext;
    showMenuX(
      menuContext,
      Offset(
        MediaQuery.sizeOf(menuContext).width - 16,
        MediaQuery.paddingOf(menuContext).top + 52,
      ),
      [
        MenuEntry(
          icon: (isFavorite || isAddToLocalFav)
              ? Icons.bookmark
              : Icons.bookmark_outline,
          text: 'Favorite'.tl,
          onClick: openFavPanel,
        ),
        MenuEntry(
          icon: Icons.download_outlined,
          text: 'Download'.tl,
          onClick: download,
        ),
        if (localComicOptimizationEnabled &&
            LocalManager().find(comic.id, comic.comicType) != null)
          MenuEntry(
            icon: Icons.save_outlined,
            text: 'Save detail'.tl,
            onClick: () async {
              final local = LocalManager().find(comic.id, comic.comicType);
              if (local == null) return;
              final r = await saveLocalComicDetail(local);
              menuContext.showMessage(
                message: switch (r) {
                  SaveDetailResult.saved => 'Detail saved'.tl,
                  SaveDetailResult.noOnlineIdentity =>
                    'No online source recorded; bind one first'.tl,
                  SaveDetailResult.sourceUnavailable =>
                    'Online source unavailable'.tl,
                  SaveDetailResult.loadFailed =>
                    'Failed to fetch detail; previous snapshot kept'.tl,
                  SaveDetailResult.disabled =>
                    'Local comic optimization is off'.tl,
                },
              );
              if (r == SaveDetailResult.saved) update();
            },
          ),
        if (LocalManager().find(comic.id, comic.comicType) != null)
          MenuEntry(
            icon: Icons.edit_outlined,
            text: 'Edit detail'.tl,
            onClick: editLocalDetail,
          ),
        MenuEntry(icon: Icons.share_outlined, text: 'Share'.tl, onClick: share),
        if (LocalManager().find(comic.id, comic.comicType) != null)
          MenuEntry(
            icon: Icons.inventory_2_outlined,
            text: '本地存储管理'.tl,
            onClick: () {
              final localComic = LocalManager().find(comic.id, comic.comicType);
              if (localComic == null) return;
              final targetNav =
                  TabItemScope.of(pageContext)?.navigatorKey.currentState ??
                  Navigator.of(pageContext);
              targetNav.push(
                AppPageRoute(
                  builder: (_) => StorageContentDetailPage(
                    type: ContentDetailType.comic,
                    title: localComic.title,
                    subTitle: localComic.directory,
                    mainPath: localComic.baseDir,
                    comicId: localComic.id,
                    sourceKey: localComic.comicType.sourceKey,
                    coverPath: localComic.coverFile.existsSync()
                        ? localComic.coverFile.path
                        : null,
                  ),
                ),
              );
            },
          ),
        MenuEntry(
          icon: Icons.copy,
          text: "Copy Title".tl,
          onClick: () {
            Clipboard.setData(ClipboardData(text: comic.title));
            menuContext.showMessage(message: "Copied".tl);
          },
        ),
        MenuEntry(
          icon: Icons.copy_rounded,
          text: "Copy ID".tl,
          onClick: () {
            Clipboard.setData(ClipboardData(text: comic.id));
            menuContext.showMessage(message: "Copied".tl);
          },
        ),
        if (comic.url != null)
          MenuEntry(
            icon: Icons.link,
            text: "Copy URL".tl,
            onClick: () {
              Clipboard.setData(ClipboardData(text: comic.url!));
              menuContext.showMessage(message: "Copied".tl);
            },
          ),
        if (comic.url != null)
          MenuEntry(
            icon: Icons.open_in_browser,
            text: "Open in Browser".tl,
            onClick: () {
              launchUrlString(comic.url!);
            },
          ),
        if (localComicOptimizationEnabled)
          MenuEntry(
            icon: Icons.link,
            text: 'Bind to local comic'.tl,
            onClick: () => bindToLocalComic(pageContext),
          ),
        MenuEntry(
          icon: Icons.merge_type,
          text: 'Cross-source alias'.tl,
          onClick: () => showCrossSourceAliasDialog(
            pageContext,
            currentKey: '${comic.sourceKey}@${comic.id}',
            currentTitle: comic.title,
            onOpenComic: (key) {
              final i = key.indexOf('@');
              if (i <= 0) return;
              Navigator.of(pageContext).push(
                AppPageRoute(
                  builder: (_) => ComicPage(
                    id: key.substring(i + 1),
                    sourceKey: key.substring(0, i),
                  ),
                ),
              );
            },
          ),
        ),
        MenuEntry(
          icon: Icons.collections_bookmark_outlined,
          text: 'Add to topic'.tl,
          onClick: () {
            try {
              ComicMetaCache().observeDetails(comic);
            } catch (_) {}
            showAddToTopicDialog(
              pageContext,
              currentKey: '${comic.sourceKey}@${comic.id}',
              currentTitle: comic.title,
            );
          },
        ),
        MenuEntry(
          icon: Icons.notifications_active_outlined,
          text: 'Follow strategy'.tl,
          onClick: () {
            if (this is _ComicPageState) {
              (this as _ComicPageState)._openComicFollowPolicyDialog(comic);
            }
          },
        ),
        MenuEntry(
          icon: Icons.palette_outlined,
          text: "Customize appearance".tl,
          onClick: () => showComicAppearanceDialog(pageContext),
        ),
        MenuEntry(
          icon: Icons.wallpaper_outlined,
          text: "Background settings".tl,
          onClick: () {
            if (this is _ComicPageState) {
              (this as _ComicPageState).openBackgroundSettingsDialog();
            }
          },
        ),
      ],
      useRootNavigator: false,
    );
  }

  Future<void> bindToLocalComic(BuildContext ctx) async {
    final locals = LocalManager().getComics(LocalSortType.timeDesc);
    final chosen = await showDialog<LocalComic>(
      context: ctx,
      useRootNavigator: false,
      builder: (dialogContext) => AlertDialog(
        title: Text('Bind to local comic'.tl),
        content: SizedBox(
          width: 400,
          child: locals.isEmpty
              ? Text('No local comics'.tl)
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: locals.length,
                  itemBuilder: (_, i) => ListTile(
                    title: Text(locals[i].title),
                    subtitle: Text('${comic.title} · ${comic.sourceKey}'),
                    onTap: () => Navigator.pop(dialogContext, locals[i]),
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text('Cancel'.tl),
          ),
        ],
      ),
    );
    if (chosen == null) return;
    final key = localComicKey(chosen);
    final existing = localComicDetailsStore().recordFor(key)?.binding;
    if (existing != null &&
        (existing.sourceKey != comic.sourceKey ||
            existing.sourceComicId != comic.id)) {
      // Never silently overwrite an existing binding.
      ctx.showMessage(message: 'Already bound to another online comic'.tl);
      return;
    }
    localComicDetailsStore().setBinding(
      key,
      OnlineBinding(
        sourceKey: comic.sourceKey,
        sourceComicId: comic.id,
        originalUrl: comic.url,
        boundAt: DateTime.now(),
        status: OnlineBindingStatus.bound,
      ),
    );
    // Save the snapshot right away from the already-loaded details.
    localComicDetailsStore().saveSnapshot(
      key,
      LocalDetailSnapshot.fromDetails(key, comic),
    );
    ctx.showMessage(message: 'Detail saved'.tl);
  }

  Future<void> showComicAppearanceDialog(BuildContext ctx) async {
    var cfg = loadThemeSystemConfig();
    var appearance =
        cfg.comicAppearanceFor(comic.sourceKey, comic.id) ?? ComicAppearance();
    final nameController = TextEditingController(text: appearance.name ?? '');
    await showDialog<void>(
      context: ctx,
      useRootNavigator: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text('Customize appearance'.tl),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameController,
                  decoration: InputDecoration(
                    labelText: 'Custom name'.tl,
                    hintText: comic.title,
                  ),
                ),
                const SizedBox(height: 12),
                Text('Cover: ${appearance.coverPath ?? '-'}'),
                Text('Background: ${appearance.backgroundPath ?? '-'}'),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: () async {
                        final f = await selectFile(
                          ext: ['png', 'jpg', 'jpeg', 'webp', 'gif'],
                        );
                        if (f != null) {
                          setLocal(
                            () => appearance = appearance.copyWith(
                              coverPath: f.path,
                            ),
                          );
                        }
                      },
                      child: Text('Import cover'.tl),
                    ),
                    TextButton(
                      onPressed: () async {
                        final f = await selectFile(
                          ext: [
                            'png',
                            'jpg',
                            'jpeg',
                            'webp',
                            'gif',
                            'mp4',
                            'webm',
                          ],
                        );
                        if (f != null) {
                          setLocal(
                            () => appearance = appearance.copyWith(
                              backgroundPath: f.path,
                            ),
                          );
                        }
                      },
                      child: Text('Import background'.tl),
                    ),
                    TextButton(
                      onPressed: () => setLocal(() {
                        appearance = ComicAppearance();
                        nameController.clear();
                      }),
                      child: Text('Clear'.tl),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text('Cancel'.tl),
            ),
            FilledButton(
              onPressed: () {
                appearance = appearance.copyWith(
                  name: nameController.text.trim().isEmpty
                      ? null
                      : nameController.text.trim(),
                  clearName: nameController.text.trim().isEmpty,
                );
                saveThemeSystemConfig(
                  cfg.withComicAppearance(
                    comic.sourceKey,
                    comic.id,
                    appearance,
                  ),
                );
                Navigator.pop(dialogContext);
                update();
              },
              child: Text('Save'.tl),
            ),
          ],
        ),
      ),
    );
  }

  void showComments() {
    _openUnifiedComments(initialTab: 'source');
  }

  void showPersonalRecords() {
    _openUnifiedComments(initialTab: 'mine');
  }

  void _openUnifiedComments({required String initialTab}) {
    final targetContext = isDualPaneScopedContext(context)
        ? context
        : App.rootContext;
    showSideBar(
      targetContext,
      ComicUnifiedCommentsPage(
        data: comic,
        source: comicSourceOrNull,
        initialTab: comicSourceOrNull?.commentsLoader != null
            ? initialTab
            : 'mine',
      ),
    );
  }

  void starRating() {
    if (comicSourceOrNull?.isLogged != true ||
        comicSourceOrNull?.starRatingFunc == null) {
      return;
    }
    var rating = 0.0;
    var isLoading = false;
    showDialog(
      context: App.rootContext,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => SimpleDialog(
          title: const Text("Rating"),
          alignment: Alignment.center,
          children: [
            SizedBox(
              height: 100,
              child: Center(
                child: SizedBox(
                  width: 210,
                  child: Column(
                    children: [
                      const SizedBox(height: 10),
                      RatingWidget(
                        padding: 2,
                        onRatingUpdate: (value) => rating = value,
                        value: 1,
                        selectable: true,
                        size: 40,
                      ),
                      const Spacer(),
                      Button.filled(
                        isLoading: isLoading,
                        onPressed: () {
                          setState(() {
                            isLoading = true;
                          });
                          comicSource.starRatingFunc!(comic.id, rating.round())
                              .then((value) {
                                if (value.success) {
                                  App.rootContext.showMessage(
                                    message: "Success".tl,
                                  );
                                  Navigator.of(dialogContext).pop();
                                } else {
                                  App.rootContext.showMessage(
                                    message: value.errorMessage!,
                                  );
                                  setState(() {
                                    isLoading = false;
                                  });
                                }
                              });
                        },
                        child: Text("Submit".tl),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

typedef _ComicPageActions = ComicPageAction;
