import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/library_filter.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/local_comic_details.dart';
import 'package:venera/pages/local_comic_detail_page.dart';
import 'package:venera/pages/local_comic_manage_page.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/storage/storage_models.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/pages/downloading_page.dart';
import 'package:venera/pages/favorites/favorites_page.dart';
import 'package:venera/pages/reading_timeline/comic_timeline_page.dart';
import 'package:venera/utils/cbz.dart';
import 'package:venera/utils/epub.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/pdf.dart';
import 'package:venera/utils/translations.dart';
import 'package:zip_flutter/zip_flutter.dart';
import 'package:url_launcher/url_launcher_string.dart';

class LocalComicsPage extends StatefulWidget {
  const LocalComicsPage({super.key});

  @override
  State<LocalComicsPage> createState() => _LocalComicsPageState();
}

class _LocalComicsPageState extends State<LocalComicsPage> {
  late List<LocalComic> comics;

  late LocalSortType sortType;

  String keyword = "";

  bool searchMode = false;
  String? sourceFilter;

  List<LocalComic> get filtered =>
      filterLocalComics(comics, sourceKey: sourceFilter);
  List<String> get sources => librarySourceKeys(comics.map((c) => c.sourceKey));

  bool multiSelectMode = false;

  Map<LocalComic, bool> selectedComics = {};

  void update() {
    if (keyword.isEmpty) {
      setState(() {
        comics = LocalManager().getComics(sortType);
      });
    } else {
      setState(() {
        comics = LocalManager().search(keyword);
      });
    }
  }

  @override
  void initState() {
    var sort = appdata.implicitData["local_sort"] ?? "name";
    sortType = LocalSortType.fromString(sort);
    comics = LocalManager().getComics(sortType);
    LocalManager().addListener(update);
    super.initState();
  }

  @override
  void dispose() {
    LocalManager().removeListener(update);
    super.dispose();
  }

  void sort() {
    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return ContentDialog(
              title: "Sort".tl,
              content: RadioGroup<LocalSortType>(
                groupValue: sortType,
                onChanged: (v) {
                  setState(() {
                    sortType = v ?? sortType;
                  });
                },
                child: Column(
                  children: [
                    RadioListTile<LocalSortType>(
                      title: Text("Name".tl),
                      value: LocalSortType.name,
                    ),
                    RadioListTile<LocalSortType>(
                      title: Text("Date".tl),
                      value: LocalSortType.timeAsc,
                    ),
                    RadioListTile<LocalSortType>(
                      title: Text("Date Desc".tl),
                      value: LocalSortType.timeDesc,
                    ),
                  ],
                ),
              ),
              actions: [
                FilledButton(
                  onPressed: () {
                    appdata.implicitData["local_sort"] = sortType.value;
                    appdata.writeImplicitData();
                    Navigator.pop(context);
                    update();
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


  Future<bool> renameComic(LocalComic comic) async {
    var confirmed = false;
    await showInputDialog(
      context: context,
      title: "Rename Comic".tl,
      initialValue: comic.title,
      onConfirm: (value) async {
        if (value.trim().isEmpty) return "Title cannot be empty";
        await LocalManager().renameComic(comic, value);
        confirmed = true;
        return null;
      },
    );
    return confirmed;
  }

  Future<void> batchRename(List<LocalComic> comics) async {
    for (final comic in comics) {
      if (!mounted) return;
      final ok = await renameComic(comic);
      if (!ok) return; // cancel stops the batch
    }
  }

  Future<void> importComic(bool fromPhotos) async {
    final files = fromPhotos
        ? await pickPhotos()
        : await selectMultipleFiles(
            ext: const ['jpg','jpeg','png','gif','webp','bmp','avif','heic','heif']);
    if (files.isEmpty || !mounted) return;
    try {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => LocalComicImportPage(
            paths: files.map((e) => e.path).toList()),
      ));
    } finally {
      // Clean PHPicker temp copies (import copies into managed storage).
      for (final f in files) {
        if (f.path.contains('venera_pick_')) {
          await File(f.path).deleteIgnoreError();
        }
      }
    }
    update();
  }

  Widget buildMultiSelectMenu() {
    return MenuButton(
      entries: [
        MenuEntry(
          icon: Icons.delete_outline,
          text: "Delete".tl,
          onClick: () {
            deleteComics(selectedComics.keys.toList()).then((value) {
              if (value) {
                setState(() {
                  multiSelectMode = false;
                  selectedComics.clear();
                });
              }
            });
          },
        ),
        if (selectedComics.length == 1) ...[
          MenuEntry(
            icon: Icons.photo_library_outlined,
            text: "Edit Downloaded Pages".tl,
            onClick: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => LocalComicPagesPage(
                    comic: selectedComics.keys.first))),
          ),
          MenuEntry(
            icon: Icons.drive_file_rename_outline,
            text: "Rename Comic".tl,
            onClick: () => renameComic(selectedComics.keys.first),
          ),
        ],
        if (selectedComics.length > 1)
          MenuEntry(
            icon: Icons.drive_file_rename_outline,
            text: "Batch Rename".tl,
            onClick: () => batchRename(selectedComics.keys.toList()),
          ),
        MenuEntry(
          icon: Icons.favorite_border,
          text: "Add to favorites".tl,
          onClick: () {
            addFavorite(selectedComics.keys.toList());
          },
        ),
        if (selectedComics.length == 1)
          MenuEntry(
            icon: Icons.folder_open,
            text: "Open Folder".tl,
            onClick: () {
              openComicFolder(selectedComics.keys.first);
            },
          ),
        if (selectedComics.length == 1 &&
            selectedComics.keys.first.comicType == ComicType.local)
          MenuEntry(
            icon: Icons.label_outline,
            text: "Edit Tags".tl,
            onClick: () {
              var comic = selectedComics.keys.first;
              showInputDialog(
                context: context,
                title: "Edit Tags".tl,
                hintText: "Comma-separated tags".tl,
                initialValue: comic.tags.join(', '),
                onConfirm: (value) async {
                  final tags = value
                      .split(',')
                      .map((tag) => tag.trim())
                      .where((tag) => tag.isNotEmpty)
                      .toList();
                  await LocalManager().updateComicTags(
                    comic.id,
                    comic.comicType,
                    tags,
                  );
                  return null;
                },
              );
            },
          ),
        if (selectedComics.length == 1)
          MenuEntry(
            icon: Icons.chrome_reader_mode_outlined,
            text: "View Detail".tl,
            onClick: () {
              final comic = selectedComics.keys.first;
              TabRouter.openComic(
                id: comic.id,
                sourceKey: comic.sourceKey,
                title: comic.title,
                cover: comic.cover,
                fallbackContext: context,
              );
            },
          ),
        if (selectedComics.isNotEmpty && localComicOptimizationEnabled)
          MenuEntry(
            icon: Icons.save_outlined,
            text: "Save detail".tl,
            onClick: () async {
              var ok = 0;
              for (final c in selectedComics.keys.toList()) {
                if (await saveLocalComicDetail(c) == SaveDetailResult.saved) {
                  ok++;
                }
              }
              if (mounted) {
                context.showMessage(message: '${"Detail saved".tl}: $ok');
              }
            },
          ),
        if (selectedComics.isNotEmpty)
          ...exportActions(selectedComics.keys.toList()),
      ],
    );
  }

  void selectAll() {
    setState(() {
      selectedComics = filtered.asMap().map((k, v) => MapEntry(v, true));
    });
  }

  void deSelect() {
    setState(() {
      selectedComics.clear();
    });
  }

  void invertSelection() {
    setState(() {
      filtered.asMap().forEach((k, v) {
        selectedComics[v] = !selectedComics.putIfAbsent(v, () => false);
      });
      selectedComics.removeWhere((k, v) => !v);
    });
  }

  @override
  Widget build(BuildContext context) {
    List<Widget> selectActions = [
      IconButton(
        icon: const Icon(Icons.select_all),
        tooltip: "Select All".tl,
        onPressed: selectAll,
      ),
      IconButton(
        icon: const Icon(Icons.deselect),
        tooltip: "Deselect".tl,
        onPressed: deSelect,
      ),
      IconButton(
        icon: const Icon(Icons.flip),
        tooltip: "Invert Selection".tl,
        onPressed: invertSelection,
      ),
      buildMultiSelectMenu(),
    ];

    List<Widget> normalActions = [
      MenuButton(entries: [
        MenuEntry(
          icon: Icons.photo_library_outlined,
          text: "Import from Photos".tl,
          onClick: () => importComic(true),
        ),
        MenuEntry(
          icon: Icons.folder_open,
          text: "Import from Files".tl,
          onClick: () => importComic(false),
        ),
      ]),
      Tooltip(
        message: "Search".tl,
        child: IconButton(
          icon: const Icon(Icons.search),
          onPressed: () {
            setState(() {
              searchMode = true;
            });
          },
        ),
      ),
      Tooltip(
        message: "Sort".tl,
        child: IconButton(icon: const Icon(Icons.sort), onPressed: sort),
      ),
      Tooltip(
        message: "Downloading".tl,
        child: IconButton(
          icon: const Icon(Icons.download),
          onPressed: () {
            showPopUpWidget(context, const DownloadingPage());
          },
        ),
      ),
    ];

    var body = Scaffold(
      body: wrapWithPreloadLayout(
        context: context,
        builder: (context, cacheExtent) => SmoothCustomScrollView(
          cacheExtent: cacheExtent,
          slivers: [
            if (!searchMode)
              SliverAppbar(
                leading: Tooltip(
                  message: multiSelectMode ? "Cancel".tl : "Back".tl,
                  child: IconButton(
                    onPressed: () {
                      if (multiSelectMode) {
                        setState(() {
                          multiSelectMode = false;
                          selectedComics.clear();
                        });
                      } else {
                        context.pop();
                      }
                    },
                    icon: multiSelectMode
                        ? const Icon(Icons.close)
                        : const Icon(Icons.arrow_back),
                  ),
                ),
                title: multiSelectMode
                    ? Text(selectedComics.length.toString())
                    : Text("Local".tl),
                actions: multiSelectMode ? selectActions : normalActions,
              )
            else if (searchMode)
              SliverAppbar(
                leading: Tooltip(
                  message: multiSelectMode ? "Cancel".tl : "Cancel".tl,
                  child: IconButton(
                    icon: multiSelectMode
                        ? const Icon(Icons.close)
                        : const Icon(Icons.close),
                    onPressed: () {
                      if (multiSelectMode) {
                        setState(() {
                          multiSelectMode = false;
                          selectedComics.clear();
                        });
                      } else {
                        setState(() {
                          searchMode = false;
                          keyword = "";
                          update();
                        });
                      }
                    },
                  ),
                ),
                title: multiSelectMode
                    ? Text(selectedComics.length.toString())
                    : TextField(
                        autofocus: true,
                        decoration: InputDecoration(
                          hintText: "Search".tl,
                          border: InputBorder.none,
                        ),
                        onChanged: (v) {
                          keyword = v;
                          update();
                        },
                      ),
                actions: multiSelectMode ? selectActions : null,
              ),
            if (sources.length > 1)
              SliverToBoxAdapter(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      ChoiceChip(
                        label: Text('All'.tl),
                        selected: sourceFilter == null,
                        onSelected: (_) => setState(() => sourceFilter = null),
                      ),
                      for (final src in sources) ...[
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text(ComicSource.find(src)?.name ?? src),
                          selected: sourceFilter == src,
                          onSelected: (_) => setState(() => sourceFilter = src),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            SliverGridComics(
              filterScope: FilterScope.local,
              comics: filtered,
              selections: selectedComics,
              onLongPressed: (c, heroID) {
                setState(() {
                  multiSelectMode = true;
                  selectedComics[c as LocalComic] = true;
                });
              },
              onTap: (c, heroID) {
                if (multiSelectMode) {
                  setState(() {
                    if (selectedComics.containsKey(c as LocalComic)) {
                      selectedComics.remove(c);
                    } else {
                      selectedComics[c] = true;
                    }
                    if (selectedComics.isEmpty) {
                      multiSelectMode = false;
                    }
                  });
                } else {
                  // Default tap opens the detail page (same as online
                  // comics); reading starts from the detail page.
                  TabRouter.openComic(
                    id: c.id,
                    sourceKey: c.sourceKey,
                    title: c.title,
                    cover: c.cover,
                    heroID: heroID,
                    fallbackContext: context,
                  );
                }
              },
              menuBuilder: (c) {
                return [
                  MenuEntry(
                    icon: Icons.photo_library_outlined,
                    text: "Edit Downloaded Pages".tl,
                    onClick: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => LocalComicPagesPage(
                                comic: c as LocalComic))),
                  ),
                  MenuEntry(
                    icon: Icons.drive_file_rename_outline,
                    text: "Rename Comic".tl,
                    onClick: () => renameComic(c as LocalComic),
                  ),
                  MenuEntry(
                    icon: Icons.folder_open,
                    text: "Open Folder".tl,
                    onClick: () {
                      openComicFolder(c as LocalComic);
                    },
                  ),
                  MenuEntry(
                    icon: Icons.rate_review_outlined,
                    text: "评价与阅读记录".tl,
                    onClick: () {
                      final localComic = c as LocalComic;
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => ComicTimelinePage(
                            sourceKey: 'local',
                            comicId: localComic.id,
                            comicTitleSnapshot: localComic.title,
                            comicCoverSnapshot: localComic.cover,
                            chapters: localComic.chapters,
                          ),
                        ),
                      );
                    },
                  ),
                  if (localComicOptimizationEnabled) ...[
                    MenuEntry(
                      icon: Icons.info_outline,
                      text: "Local detail".tl,
                      onClick: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) =>
                                LocalComicDetailPage(comic: c as LocalComic),
                          ),
                        );
                      },
                    ),
                    MenuEntry(
                      icon: Icons.save_outlined,
                      text: "Save detail".tl,
                      onClick: () async {
                        final r = await saveLocalComicDetail(c as LocalComic);
                        if (mounted) {
                          context.showMessage(
                            message: r == SaveDetailResult.saved
                                ? "Detail saved".tl
                                : "Failed to fetch detail; previous snapshot kept"
                                      .tl,
                          );
                        }
                      },
                    ),
                  ],
                  MenuEntry(
                    icon: Icons.delete,
                    text: "Delete".tl,
                    onClick: () {
                      deleteComics([c as LocalComic]).then((value) {
                        if (value && multiSelectMode) {
                          setState(() {
                            multiSelectMode = false;
                            selectedComics.clear();
                          });
                        }
                      });
                    },
                  ),
                  ...exportActions([c as LocalComic]),
                ];
              },
            ),
          ],
        ),
      ),
    );

    return PopScope(
      canPop: !multiSelectMode && !searchMode,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (multiSelectMode) {
          setState(() {
            multiSelectMode = false;
            selectedComics.clear();
          });
        } else if (searchMode) {
          setState(() {
            searchMode = false;
            keyword = "";
            update();
          });
        }
      },
      child: body,
    );
  }

  Future<bool> deleteComics(List<LocalComic> comics) async {
    bool isDeleted = false;
    await showDialog(
      context: App.rootContext,
      builder: (context) {
        bool removeComicFile = true;
        bool removeFavoriteAndHistory = true;
        return StatefulBuilder(
          builder: (context, state) {
            return ContentDialog(
              title: "Delete".tl,
              content: Column(
                children: [
                  CheckboxListTile(
                    title: Text("Remove local favorite and history".tl),
                    value: removeFavoriteAndHistory,
                    onChanged: (v) {
                      state(() {
                        removeFavoriteAndHistory = !removeFavoriteAndHistory;
                      });
                    },
                  ),
                  CheckboxListTile(
                    title: Text("Also remove files on disk".tl),
                    value: removeComicFile,
                    onChanged: (v) {
                      state(() {
                        removeComicFile = !removeComicFile;
                      });
                    },
                  ),
                ],
              ),
              actions: [
                if (comics.length == 1 && comics.first.hasChapters)
                  TextButton(
                    child: Text("Delete Chapters".tl),
                    onPressed: () {
                      context.pop();
                      showDeleteChaptersPopWindow(context, comics.first);
                    },
                  ),
                FilledButton(
                  onPressed: () {
                    context.pop();
                    LocalManager().batchDeleteComics(
                      comics,
                      removeComicFile,
                      removeFavoriteAndHistory,
                    );
                    isDeleted = true;
                  },
                  child: Text("Confirm".tl),
                ),
              ],
            );
          },
        );
      },
    );
    return isDeleted;
  }

  List<MenuEntry> exportActions(List<LocalComic> comics) {
    return [
      MenuEntry(
        icon: Icons.outbox_outlined,
        text: "Export as cbz".tl,
        onClick: () {
          exportComics(comics, CBZ.export, ".cbz");
        },
      ),
      MenuEntry(
        icon: Icons.picture_as_pdf_outlined,
        text: "Export as pdf".tl,
        onClick: () async {
          exportComics(comics, createPdfFromComicIsolate, ".pdf");
        },
      ),
      MenuEntry(
        icon: Icons.import_contacts_outlined,
        text: "Export as epub".tl,
        onClick: () async {
          exportComics(comics, createEpubWithLocalComic, ".epub");
        },
      ),
    ];
  }

  /// Export given comics to a file
  void exportComics(
    List<LocalComic> comics,
    ExportComicFunc export,
    String ext,
  ) async {
    ActiveTaskTracker.startComicsExport();
    var current = 0;
    var cacheDir = FilePath.join(App.cachePath, 'comics_export');
    var outFile = FilePath.join(App.cachePath, 'comics_export.zip');
    bool canceled = false;
    if (Directory(cacheDir).existsSync()) {
      Directory(cacheDir).deleteSync(recursive: true);
    }
    Directory(cacheDir).createSync();
    var loadingController = showLoadingDialog(
      context,
      allowCancel: true,
      message: "${"Exporting".tl} $current/${comics.length}",
      withProgress: comics.length > 1,
      onCancel: () {
        canceled = true;
      },
    );
    try {
      var fileName = "";
      // For each comic, export it to a file
      for (var comic in comics) {
        fileName = FilePath.join(
          cacheDir,
          sanitizeFileName(comic.title, maxLength: 100) + ext,
        );
        await export(comic, fileName);
        current++;
        if (comics.length > 1) {
          loadingController.setMessage(
            "${"Exporting".tl} $current/${comics.length}",
          );
          loadingController.setProgress(current / comics.length);
        }
        if (canceled) {
          return;
        }
      }
      // For single comic, just save the file
      if (comics.length == 1) {
        await saveFile(file: File(fileName), filename: File(fileName).name);
        Directory(cacheDir).deleteSync(recursive: true);
        loadingController.close();
        return;
      }
      // For multiple comics, compress the folder
      loadingController.setProgress(null);
      loadingController.setMessage("Compressing".tl);
      await ZipFile.compressFolderAsync(cacheDir, outFile);
      if (canceled) {
        File(outFile).deleteIgnoreError();
        return;
      }
    } catch (e, s) {
      Log.error("Export Comics", e, s);
      context.showMessage(message: e.toString());
      loadingController.close();
      return;
    } finally {
      Directory(cacheDir).deleteIgnoreError(recursive: true);
      ActiveTaskTracker.endComicsExport();
    }
    await saveFile(file: File(outFile), filename: "comics_export.zip");
    loadingController.close();
    File(outFile).deleteIgnoreError();
  }
}

typedef ExportComicFunc =
    Future<File> Function(LocalComic comic, String outFilePath);

/// Opens the folder containing the comic in the system file explorer
Future<void> openComicFolder(LocalComic comic) async {
  try {
    final folderPath = comic.baseDir;

    if (App.isWindows) {
      await Process.run('explorer', [folderPath]);
    } else if (App.isMacOS) {
      await Process.run('open', [folderPath]);
    } else if (App.isLinux) {
      // Try different file managers commonly found on Linux
      try {
        await Process.run('xdg-open', [folderPath]);
      } catch (e) {
        // Fallback to other common file managers
        try {
          await Process.run('nautilus', [folderPath]);
        } catch (e) {
          try {
            await Process.run('dolphin', [folderPath]);
          } catch (e) {
            try {
              await Process.run('thunar', [folderPath]);
            } catch (e) {
              // Last resort: use the URL launcher with file:// protocol
              await launchUrlString('file://$folderPath');
            }
          }
        }
      }
    } else {
      // For mobile platforms, use the URL launcher with file:// protocol
      await launchUrlString('file://$folderPath');
    }
  } catch (e, s) {
    Log.error("Open Folder", "Failed to open comic folder: $e", s);
    // Show error message to user
    if (App.rootContext.mounted) {
      App.rootContext.showMessage(message: "Failed to open folder: $e");
    }
  }
}

void showDeleteChaptersPopWindow(BuildContext context, LocalComic comic) {
  var chapters = <String>[];

  showPopUpWidget(
    context,
    PopUpWidgetScaffold(
      title: "Delete Chapters".tl,
      body: StatefulBuilder(
        builder: (context, setState) {
          return Column(
            children: [
              Expanded(
                child: ListView.builder(
                  itemCount: comic.downloadedChapters.length,
                  itemBuilder: (context, index) {
                    var id = comic.downloadedChapters[index];
                    var chapter = comic.chapters![id] ?? "Unknown Chapter";
                    return CheckboxListTile(
                      title: Text(chapter),
                      value: chapters.contains(id),
                      onChanged: (v) {
                        setState(() {
                          if (v == true) {
                            chapters.add(id);
                          } else {
                            chapters.remove(id);
                          }
                        });
                      },
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    FilledButton(
                      onPressed: () {
                        Future.delayed(const Duration(milliseconds: 200), () {
                          LocalManager().deleteComicChapters(comic, chapters);
                        });
                        App.rootContext.pop();
                      },
                      child: Text("Submit".tl),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}
