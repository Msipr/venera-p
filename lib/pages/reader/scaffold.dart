part of 'reader.dart';

class ReaderToolbarNotification extends Notification {
  const ReaderToolbarNotification(this.isOpen);
  final bool isOpen;
}

class _ReaderScaffold extends StatefulWidget {
  const _ReaderScaffold({required this.child});

  final Widget child;

  @override
  State<_ReaderScaffold> createState() => _ReaderScaffoldState();
}

class _ReaderScaffoldState extends State<_ReaderScaffold> {
  bool _isOpen = false;

  static const kTopBarHeight = 56.0;

  static const kBottomBarHeight = 105.0;

  bool get isOpen => _isOpen;

  bool get isReversed =>
      context.reader.mode == ReaderMode.galleryRightToLeft ||
      context.reader.mode == ReaderMode.continuousRightToLeft;

  int showFloatingButtonValue = 0;

  var lastValue = 0;

  _ReaderGestureDetectorState? _gestureDetectorState;

  void setFloatingButton(int value) {
    lastValue = showFloatingButtonValue;
    if (value == 0) {
      if (showFloatingButtonValue != 0) {
        showFloatingButtonValue = 0;
        update();
      }
    }
    if (value == 1 && showFloatingButtonValue == 0) {
      showFloatingButtonValue = 1;
      update();
    } else if (value == -1 && showFloatingButtonValue == 0) {
      showFloatingButtonValue = -1;
      update();
    }
  }

  _DragListener? _imageFavoriteDragListener;

  void addDragListener() async {
    if (!mounted) return;
    var readerMode = context.reader.mode;

    // 横向阅读的时候, 如果纵向滑就触发收藏, 纵向阅读的时候, 如果横向滑动就触发收藏
    if (appdata.settings.getEffectiveReaderSetting(
          context.reader.cid,
          context.reader.type.sourceKey,
          'quickCollectImage',
        ) ==
        'Swipe') {
      if (_imageFavoriteDragListener == null) {
        double distance = 0;
        _imageFavoriteDragListener = _DragListener(
          onMove: (offset) {
            switch (readerMode) {
              case ReaderMode.continuousTopToBottom:
              case ReaderMode.galleryTopToBottom:
                distance += offset.dx;
              case ReaderMode.continuousLeftToRight:
              case ReaderMode.galleryLeftToRight:
              case ReaderMode.galleryRightToLeft:
              case ReaderMode.continuousRightToLeft:
                distance += offset.dy;
            }
          },
          onEnd: () {
            if (distance.abs() > 150) {
              addImageFavorite();
            }
            distance = 0;
          },
        );
      }
      _gestureDetectorState!.addDragListener(_imageFavoriteDragListener!);
    } else if (_imageFavoriteDragListener != null) {
      _gestureDetectorState!.removeDragListener(_imageFavoriteDragListener!);
    }
  }

  @override
  void initState() {
    sliderFocus.canRequestFocus = false;
    sliderFocus.addListener(() {
      if (sliderFocus.hasFocus) {
        sliderFocus.nextFocus();
      }
    });
    if (rotation != null) {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }
    super.initState();
    Future.delayed(const Duration(milliseconds: 200), addDragListener);
  }

  // G-3: per-token release record; fullscreen tokens release via the
  // fullscreen set, pane tokens via their exact (desktopId, pane) scope.
  final Map<Object, ({String? desktopId, String pane, bool fullscreen})>
  _readerSettingsTokens = {};

  void _releaseReaderSettingsToken(Object token) {
    final rec = _readerSettingsTokens.remove(token);
    if (rec == null) return;
    if (rec.fullscreen) {
      GestureButtonsController.instance.releaseFullscreenReaderSettings(token);
    } else {
      GestureButtonsController.instance.releaseReaderSettings(
        rec.desktopId,
        rec.pane,
        token,
      );
    }
  }

  @override
  void dispose() {
    for (final token in _readerSettingsTokens.keys.toList()) {
      _releaseReaderSettingsToken(token);
    }
    sliderFocus.dispose();
    super.dispose();
  }

  void openOrClose() {
    final readerState = context.reader;
    readerState._immersivePausedWhileInactive = false;
    if (!_isOpen) {
      SystemUiController.setReaderImmersive(readerState, false);
    } else {
      final showStatusBar = appdata.settings.getReaderSetting(
        readerState.cid,
        readerState.type.sourceKey,
        'showSystemStatusBar',
      );
      SystemUiController.setReaderImmersive(readerState, !showStatusBar);
    }
    setState(() {
      _isOpen = !_isOpen;
    });
    ReaderToolbarNotification(_isOpen).dispatch(context);
  }

  bool? rotation;

  void update() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final isOnChapterCommentsPage = context.reader.isOnChapterCommentsPage;
    return Stack(
      children: [
        Positioned.fill(
          child: AbsorbPointer(
            absorbing: context.reader.isPageAnimating,
            child: widget.child,
          ),
        ),
        // Unified corner-info management: original page/clock/battery
        // and configurable badges share one overlay, same-slot items
        // wrapping within their region (no overlap/overflow).
        if (!isOnChapterCommentsPage)
          Positioned.fill(child: context.reader._buildBadgeOverlay()),
        if (!isOnChapterCommentsPage) buildTranslationStatusInfo(),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 180),
          top: (_isOpen ? kTopBarHeight : 0) + context.padding.top + 8,
          right: context.padding.right + 12,
          child: _OcrChapterBatchStatusBar(
            controller: context.reader.chapterBatchController,
            onOpenDetails: () =>
                unawaited(context.reader.openChapterBatchProgressSheet()),
          ),
        ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 180),
          right: 16,
          bottom: showFloatingButtonValue == 0 ? -58 : 36,
          child: buildEpChangeButton(),
        ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 180),
          top: _isOpen ? 0 : -(kTopBarHeight + context.padding.top),
          left: 0,
          right: 0,
          height: kTopBarHeight + context.padding.top,
          child: buildTop(),
        ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 180),
          bottom: _isOpen
              ? 0
              : -(kBottomBarHeight + MediaQuery.of(context).padding.bottom),
          left: 0,
          right: 0,
          child: buildBottom(),
        ),
      ],
    );
  }

  Widget buildTop() {
    final epName = context.reader.widget.chapters?.titles.elementAtOrNull(
      context.reader.chapter - 1,
    );

    return BlurEffect(
      child: Container(
        padding: EdgeInsets.only(top: context.padding.top),
        decoration: BoxDecoration(
          color: readerToolbarBackground(context),
          border: Border(
            bottom: BorderSide(color: Colors.grey.toOpacity(0.5), width: 0.5),
          ),
        ),
        child: Padding(
          padding: EdgeInsets.only(
            left: context.padding.left,
            right: context.padding.right,
          ),
          child: Row(
            children: [
              const SizedBox(width: 8),
              const BackButton(),
              const SizedBox(width: 8),
              Expanded(
                child: epName == null
                    ? Text(
                        context.reader.widget.name,
                        style: ts.s18,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            context.reader.widget.name,
                            style: ts.s16,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            epName,
                            style: ts.s12,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
              ),
              const SizedBox(width: 8),
              if (shouldShowChapterComments())
                Tooltip(
                  message: "Chapter Comments".tl,
                  child: IconButton(
                    icon: const CustomSlotIcon(
                      slot: 'reader_comment',
                      fallback: Icons.comment,
                    ),
                    onPressed: openChapterComments,
                  ),
                ),
              Tooltip(
                message: "评价与阅读记录".tl,
                child: IconButton(
                  key: const ValueKey('reader_top_timeline_button'),
                  icon: const Icon(Icons.rate_review_outlined),
                  onPressed: _openComicTimelineFromReader,
                ),
              ),
              Tooltip(
                message: "Image Processing & Preview".tl,
                child: IconButton(
                  key: const ValueKey('reader_top_image_processing_button'),
                  icon: Icon(
                    context.reader.isImageProcessingActive
                        ? Icons.auto_fix_high
                        : Icons.tune,
                  ),
                  onPressed: context.reader.openImageProcessingPreview,
                ),
              ),
              Tooltip(
                message: "Settings".tl,
                child: IconButton(
                  icon: const CustomSlotIcon(
                    slot: 'reader_settings',
                    fallback: Icons.settings,
                  ),
                  onPressed: openSetting,
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
        ),
      ),
    );
  }

  bool isLiked() {
    try {
      return ImageFavoriteManager().has(
        context.reader.cid,
        context.reader.type.sourceKey,
        context.reader.eid,
        context.reader.page,
        context.reader.chapter,
      );
    } catch (_) {
      return false;
    }
  }

  void addImageFavorite() async {
    try {
      if (context.reader.images![0].contains('file://')) {
        showToast(
          message: "Local comic collection is not supported at present".tl,
          context: context,
        );
        return;
      }
      String id = context.reader.cid;
      int ep = context.reader.chapter;
      String eid = context.reader.eid;
      String title = context.reader.history!.title;
      String subTitle = context.reader.history!.subtitle;
      int maxPage = context.reader.images!.length;
      int? page = await selectImage();
      if (page == null) return;
      page += 1;
      String sourceKey = context.reader.type.sourceKey;
      String imageKey = context.reader.images![page - 1];
      List<String> tags = context.reader.widget.tags;
      String author = context.reader.widget.author;

      var epName =
          context.reader.widget.chapters?.titles.elementAtOrNull(
            context.reader.chapter - 1,
          ) ??
          "E${context.reader.chapter}";
      var translatedTags = tags.map((e) => e.translateTagsToCN).toList();

      if (isLiked()) {
        if (page == firstPage) {
          showToast(
            message: "The cover cannot be uncollected here".tl,
            context: context,
          );
          return;
        }
        ImageFavoriteManager().deleteImageFavorite([
          ImageFavorite(page, imageKey, null, eid, id, ep, sourceKey, epName),
        ]);
        showToast(
          message: "Uncollected the image".tl,
          context: context,
          seconds: 1,
        );
      } else {
        var imageFavoritesComic =
            ImageFavoriteManager().find(id, sourceKey) ??
            ImageFavoritesComic(
              id,
              [],
              title,
              sourceKey,
              tags,
              translatedTags,
              DateTime.now(),
              author,
              {},
              subTitle,
              maxPage,
            );
        ImageFavorite imageFavorite = ImageFavorite(
          page,
          imageKey,
          null,
          eid,
          id,
          ep,
          sourceKey,
          epName,
        );
        ImageFavoritesEp? imageFavoritesEp = imageFavoritesComic
            .imageFavoritesEp
            .firstWhereOrNull((e) {
              return e.ep == ep;
            });
        if (imageFavoritesEp == null) {
          if (page != firstPage) {
            var copy = imageFavorite.copyWith(
              page: firstPage,
              isAutoFavorite: true,
              imageKey: context.reader.images![0],
            );
            // 不是第一页的话, 自动塞一个封面进去
            imageFavoritesEp = ImageFavoritesEp(
              eid,
              ep,
              [copy, imageFavorite],
              epName,
              maxPage,
            );
          } else {
            imageFavoritesEp = ImageFavoritesEp(
              eid,
              ep,
              [imageFavorite],
              epName,
              maxPage,
            );
          }
          imageFavoritesComic.imageFavoritesEp.add(imageFavoritesEp);
        } else {
          if (imageFavoritesEp.eid != eid) {
            // 空字符串说明是从pica导入的, 那我们就手动刷一遍保证一致
            if (imageFavoritesEp.eid == "") {
              imageFavoritesEp.eid == eid;
            } else {
              // 避免多章节漫画源的章节顺序发生变化, 如果情况比较多, 做一个以eid为准更新ep的功能
              showToast(
                message:
                    "The chapter order of the comic may have changed, temporarily not supported for collection"
                        .tl,
                context: context,
              );
              return;
            }
          }
          imageFavoritesEp.imageFavorites.add(imageFavorite);
        }

        ImageFavoriteManager().addOrUpdateOrDelete(imageFavoritesComic);
        showToast(
          message: "Successfully collected".tl,
          context: context,
          seconds: 1,
        );
      }
      update();
    } catch (e, stackTrace) {
      Log.error("Image Favorite", e, stackTrace);
      showToast(message: e.toString(), context: context, seconds: 1);
    }
  }

  Future<void> _openTimelineRecordFromReader() async {
    final rtContext = context.reader.buildReadingTimelineContext();
    await ReadingEntryEditorPage.show(
      context,
      initialRecordType: ReadingRecordType.moment,
      readerContext: rtContext,
    );
  }

  void _openComicTimelineFromReader() {
    final reader = context.reader;
    final source = ComicSource.find(reader.type.sourceKey);
    final data = ComicDetails.fromJson({
      'title': reader.widget.name,
      'subtitle': reader.widget.history.subtitle,
      'cover': reader.widget.history.cover,
      'tags': <String, List<String>>{},
      'chapters': reader.widget.chapters?.toJson(),
      'sourceKey': reader.type.sourceKey,
      'comicId': reader.cid,
    });
    _openSideBar(
      ComicUnifiedCommentsPage(
        data: data,
        source: source,
        initialTab: source?.commentsLoader != null ? 'source' : 'mine',
      ),
      width: 400,
    );
  }

  Widget buildBottom() {
    final reader = context.reader;
    final maxScreen = reader.visibleScreenCount > 0
        ? reader.visibleScreenCount
        : 1;
    final displayPage = reader.page.clamp(1, maxScreen);
    String pageStr;
    if (reader.isAllPagesFiltered) {
      pageStr = "0";
    } else if (reader.isOnChapterCommentsPage) {
      pageStr = "Comments".tl;
    } else {
      pageStr = "P$displayPage";
    }
    var text = reader.widget.chapters != null
        ? "E${reader.chapter} : $pageStr"
        : pageStr;

    final buttons = [
      Tooltip(
        message: "Collect the image".tl,
        child: IconButton(
          icon: Icon(isLiked() ? Icons.favorite : Icons.favorite_border),
          onPressed: addImageFavorite,
        ),
      ),
      if (App.isDesktop)
        Tooltip(
          message: "${"Full Screen".tl}(F12)",
          child: IconButton(
            icon: const CustomSlotIcon(
              slot: 'reader_fullscreen',
              fallback: Icons.fullscreen,
            ),
            onPressed: () {
              context.reader.fullscreen();
            },
          ),
        ),
      if (App.isAndroid)
        Tooltip(
          message: "Screen Rotation".tl,
          child: IconButton(
            icon: () {
              if (rotation == null) {
                return const Icon(Icons.screen_rotation);
              } else if (rotation == false) {
                return const Icon(Icons.screen_lock_portrait);
              } else {
                return const Icon(Icons.screen_lock_landscape);
              }
            }.call(),
            onPressed: () {
              if (rotation == null) {
                setState(() {
                  rotation = false;
                });
                SystemChrome.setPreferredOrientations([
                  DeviceOrientation.portraitUp,
                  DeviceOrientation.portraitDown,
                ]);
              } else if (rotation == false) {
                setState(() {
                  rotation = true;
                });
                SystemChrome.setPreferredOrientations([
                  DeviceOrientation.landscapeLeft,
                  DeviceOrientation.landscapeRight,
                ]);
              } else {
                setState(() {
                  rotation = null;
                });
                SystemChrome.setPreferredOrientations(DeviceOrientation.values);
              }
            },
          ),
        ),
      Tooltip(
        message: "Auto Page Turning".tl,
        child: IconButton(
          icon: context.reader.autoPageTurningTimer != null
              ? const Icon(Icons.timer)
              : const Icon(Icons.timer_sharp),
          onPressed: () {
            context.reader.autoPageTurning(
              context.reader.cid,
              context.reader.type,
            );
            update();
          },
        ),
      ),
      if (context.reader.widget.chapters != null)
        Tooltip(
          message: "Chapters".tl,
          child: IconButton(
            icon: const Icon(Icons.library_books),
            onPressed: openChapterDrawer,
          ),
        ),
      Tooltip(
        message: "Set as background".tl,
        child: GestureDetector(
          onTap: () async {
            final data = await _captureCurrentViewBytes();
            if (data == null) return;
            if (!mounted) return;
            await showDialog(
              context: context,
              builder: (dialogContext) => CaptureBackgroundDialog(
                imageBytes: data,
                comicId: context.reader.cid,
                sourceKey: context.reader.type.sourceKey,
                title: context.reader.widget.name,
                cover: context.reader.widget.history.cover,
              ),
            );
          },
          onLongPress: () async {
            await _saveCurrentPageToBackground();
          },
          child: IconButton(
            icon: const Icon(Icons.wallpaper),
            onPressed: () async {
              final data = await _captureCurrentViewBytes();
              if (data == null) return;
              if (!mounted) return;
              await showDialog(
                context: context,
                builder: (dialogContext) => CaptureBackgroundDialog(
                  imageBytes: data,
                  comicId: context.reader.cid,
                  sourceKey: context.reader.type.sourceKey,
                  title: context.reader.widget.name,
                  cover: context.reader.widget.history.cover,
                ),
              );
            },
          ),
        ),
      ),
      Tooltip(
        message: "Page Filter".tl,
        child: IconButton(
          icon: const Icon(Icons.filter_alt_outlined),
          onPressed: () async {
            final reader = context.reader;
            final comicId = reader.cid;
            final sourceKey = reader.type.sourceKey;
            final initialFront = appdata.settings.getSkipFrontPages(
              comicId,
              sourceKey,
            );
            final initialEnd = appdata.settings.getSkipEndPages(
              comicId,
              sourceKey,
            );
            final initialMulti = appdata.settings.getHideFilteredInMultiPage(
              comicId,
              sourceKey,
            );
            final initialMode = appdata.settings.getCombinationFilterMode(
              comicId,
              sourceKey,
            );

            int f = initialFront;
            int e = initialEnd;
            bool multiFilter = initialMulti;
            String mode = initialMode;

            final frontController = TextEditingController(
              text: initialFront.toString(),
            );
            final endController = TextEditingController(
              text: initialEnd.toString(),
            );

            final res = await showDialog<bool?>(
              context: context,
              builder: (dialogContext) {
                return StatefulBuilder(
                  builder: (context, setDialogState) {
                    final isMultiLayout = reader.imagesPerPage >= 2;
                    final showWarning =
                        (f > 0 || e > 0) && isMultiLayout && !multiFilter;

                    return AlertDialog(
                      title: Text('Page Filter'.tl),
                      content: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TextField(
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: 'Skip Front Pages'.tl,
                              ),
                              controller: frontController,
                              onChanged: (v) {
                                setDialogState(() {
                                  f = int.tryParse(v) ?? 0;
                                });
                              },
                            ),
                            TextField(
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: 'Skip End Pages'.tl,
                              ),
                              controller: endController,
                              onChanged: (v) {
                                setDialogState(() {
                                  e = int.tryParse(v) ?? 0;
                                });
                              },
                            ),
                            const SizedBox(height: 12),
                            CheckboxListTile(
                              value: multiFilter,
                              title: Text('多页模式启用过滤（2页及以上）'.tl),
                              controlAffinity: ListTileControlAffinity.leading,
                              contentPadding: EdgeInsets.zero,
                              onChanged: (value) {
                                setDialogState(
                                  () => multiFilter = value ?? false,
                                );
                              },
                            ),
                            if (multiFilter) ...[
                              const Divider(height: 24),
                              Text(
                                '组合显示模式'.tl,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              // ignore: deprecated_member_use
                              RadioListTile<String>(
                                value: 'strict',
                                // ignore: deprecated_member_use
                                groupValue: mode,
                                title: Text('严格模式'.tl),
                                subtitle: Text('隐藏被过滤页面且不移位填补'.tl),
                                contentPadding: EdgeInsets.zero,
                                // ignore: deprecated_member_use
                                onChanged: (val) {
                                  if (val != null) {
                                    setDialogState(() => mode = val);
                                  }
                                },
                              ),
                              // ignore: deprecated_member_use
                              RadioListTile<String>(
                                value: 'loose',
                                // ignore: deprecated_member_use
                                groupValue: mode,
                                title: Text('宽松模式'.tl),
                                subtitle: Text('组内任意页有效则全组保留'.tl),
                                contentPadding: EdgeInsets.zero,
                                // ignore: deprecated_member_use
                                onChanged: (val) {
                                  if (val != null) {
                                    setDialogState(() => mode = val);
                                  }
                                },
                              ),
                            ],
                            if (showWarning) ...[
                              const SizedBox(height: 8),
                              Text(
                                '提示：当前为多页模式（2页及以上），未启用多页过滤开关，跳过页面不会在此模式下生效'.tl,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () =>
                              Navigator.of(dialogContext).pop(null),
                          child: Text('Cancel'.tl),
                        ),
                        TextButton(
                          onPressed: () async {
                            final clampedF = f.clamp(0, 1 << 20);
                            final clampedE = e.clamp(0, 1 << 20);
                            final isUnchanged =
                                clampedF == initialFront &&
                                clampedE == initialEnd &&
                                multiFilter == initialMulti &&
                                mode == initialMode;
                            if (isUnchanged) {
                              Navigator.of(dialogContext).pop(null);
                              return;
                            }
                            final success = await appdata.settings
                                .saveComicFilterConfig(
                                  comicId: comicId,
                                  sourceKey: sourceKey,
                                  skipFront: clampedF,
                                  skipEnd: clampedE,
                                  hideFilteredInMultiPage: multiFilter,
                                  combinationFilterMode: mode,
                                );
                            if (dialogContext.mounted) {
                              Navigator.of(dialogContext).pop(success);
                            }
                          },
                          child: Text('Save'.tl),
                        ),
                      ],
                    );
                  },
                );
              },
            );

            frontController.dispose();
            endController.dispose();

            if (res == true) {
              reader.recalculatePageFilter();
              reader.update();
              update();
            } else if (res == false) {
              if (context.mounted) {
                showToast(message: '保存过滤配置失败'.tl, context: context);
              }
            }
          },
        ),
      ),
      Tooltip(
        message: "Save Image".tl,
        child: IconButton(
          icon: const Icon(Icons.download),
          onPressed: saveCurrentImage,
        ),
      ),
      Tooltip(
        message: "Share".tl,
        child: IconButton(icon: const Icon(Icons.share), onPressed: share),
      ),
    ];

    Widget child = SizedBox(
      height: kBottomBarHeight,
      child: Column(
        children: [
          const SizedBox(height: 8),
          Row(
            children: [
              const SizedBox(width: 8),
              IconButton.filledTonal(
                onPressed: () => context.reader.performUserNavigation(() {
                  final maxScreen = context.reader.visibleScreenCount > 0
                      ? context.reader.visibleScreenCount
                      : 1;
                  if (!isReversed) {
                    if (context.reader.chapter > 1) {
                      context.reader.toPrevChapter();
                    } else {
                      context.reader.toPage(1);
                    }
                  } else {
                    if (context.reader.chapter < context.reader.maxChapter) {
                      context.reader.toNextChapter();
                    } else {
                      context.reader.toPage(maxScreen);
                    }
                  }
                }),
                icon: const Icon(Icons.first_page),
              ),
              Expanded(child: buildSlider()),
              IconButton.filledTonal(
                onPressed: () => context.reader.performUserNavigation(() {
                  final maxScreen = context.reader.visibleScreenCount > 0
                      ? context.reader.visibleScreenCount
                      : 1;
                  if (!isReversed) {
                    if (context.reader.chapter < context.reader.maxChapter) {
                      context.reader.toNextChapter();
                    } else {
                      context.reader.toPage(maxScreen);
                    }
                  } else {
                    if (context.reader.chapter > 1) {
                      context.reader.toPrevChapter();
                    } else {
                      context.reader.toPage(1);
                    }
                  }
                }),
                icon: const Icon(Icons.last_page),
              ),
              const SizedBox(width: 8),
            ],
          ),
          LayoutBuilder(
            builder: (context, constrains) {
              final effectiveButtons = [
                ...buttons,
                Tooltip(
                  message: "写记录".tl,
                  child: IconButton(
                    key: const ValueKey('reader_bottom_record_button'),
                    icon: const Icon(Icons.edit_note),
                    onPressed: _openTimelineRecordFromReader,
                  ),
                ),
              ];
              final small =
                  (constrains.maxWidth - effectiveButtons.length * 56) < 140;
              if (!small) {
                return Row(
                  children: [
                    Container(
                      height: 24,
                      padding: const EdgeInsets.fromLTRB(6, 2, 6, 0),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.tertiaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Center(child: Text(text)),
                    ).paddingLeft(16),
                    const Spacer(),
                    for (var button in effectiveButtons)
                      button.paddingHorizontal(4),
                    const SizedBox(width: 4),
                  ],
                );
              }
              final slotWidth = effectiveButtons.isEmpty
                  ? 48.0
                  : (constrains.maxWidth / effectiveButtons.length)
                        .floorToDouble()
                        .clamp(36.0, 48.0);
              final needsCompactStyle = slotWidth < 48.0;
              Widget compactRow = Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: effectiveButtons,
              );
              if (needsCompactStyle) {
                compactRow = IconButtonTheme(
                  data: IconButtonThemeData(
                    style: IconButton.styleFrom(
                      minimumSize: Size(slotWidth, 40),
                      fixedSize: Size(slotWidth, 48),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                  child: compactRow,
                );
              }
              if (effectiveButtons.length * slotWidth > constrains.maxWidth) {
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: constrains.maxWidth),
                    child: compactRow,
                  ),
                );
              }
              return compactRow;
            },
          ),
        ],
      ),
    );

    return BlurEffect(
      child: Container(
        decoration: BoxDecoration(
          color: readerToolbarBackground(context),
          border: isOpen
              ? Border(
                  top: BorderSide(
                    color: Colors.grey.toOpacity(0.5),
                    width: 0.5,
                  ),
                )
              : null,
        ),
        padding: EdgeInsets.only(bottom: context.padding.bottom),
        child: Padding(
          padding: EdgeInsets.only(
            left: context.padding.left,
            right: context.padding.right,
          ),
          child: child,
        ),
      ),
    );
  }

  var sliderFocus = FocusNode();

  Widget buildSlider() {
    final reader = context.reader;
    final maxScreen = reader.visibleScreenCount > 0
        ? reader.visibleScreenCount
        : 1;
    final displayPage = reader.page.clamp(1, maxScreen);
    return CustomSlider(
      focusNode: sliderFocus,
      value: displayPage.toDouble(),
      min: 1,
      max: maxScreen.clamp(displayPage, 1 << 16).toDouble(),
      reversed: isReversed,
      divisions: (maxScreen - 1).clamp(1, 1 << 16),
      skipFrontPages: 0,
      skipEndPages: 0,
      onChanged: (i) {
        if (reader.images == null ||
            reader.images!.isEmpty ||
            reader.isLoading ||
            reader.isAllPagesFiltered) {
          return;
        }
        reader.performUserNavigation(() => reader.toPage(i.toInt()));
      },
    );
  }

  Widget buildTranslationStatusInfo() {
    final statusListenable =
        context.reader._translationCoordinator?.statusListenable;
    if (statusListenable == null) {
      return const SizedBox.shrink();
    }

    return ValueListenableBuilder<TranslationCoordinatorStatus>(
      valueListenable: statusListenable,
      builder: (context, status, _) {
        final message = _translationStatusMessage(status);
        if (message == null) {
          return const SizedBox.shrink();
        }

        final failed = status.phase == TranslationCoordinatorPhase.failed;
        final color = failed
            ? context.colorScheme.errorContainer
            : context.colorScheme.surfaceContainerHighest;
        final icon = status.isRunning
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(Icons.error_outline, size: 18);

        return Positioned(
          left: context.padding.left + 12,
          right: context.padding.right + 12,
          bottom: 40 + context.padding.bottom,
          child: IgnorePointer(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Material(
                  key: const ValueKey('reader_translation_status'),
                  color: color,
                  borderRadius: BorderRadius.circular(20),
                  elevation: 2,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    child: Semantics(
                      liveRegion: true,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          icon,
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              message.tl,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  String? _translationStatusMessage(TranslationCoordinatorStatus status) {
    switch (status.phase) {
      case TranslationCoordinatorPhase.idle:
        return null;
      case TranslationCoordinatorPhase.running:
        final rawIndex = status.activeRawIndex;
        return rawIndex == null ? '正在翻译…'.tl : '正在翻译第 ${rawIndex + 1} 页…';
      case TranslationCoordinatorPhase.succeeded:
        return null;
      case TranslationCoordinatorPhase.failed:
        return _translationFailureMessage(status.errorCode);
    }
  }

  String _translationFailureMessage(String? errorCode) {
    switch (errorCode) {
      case 'no_ocr_document':
      case 'ocr_param_hash_failed':
      case 'ocr_read_failed':
        return '缺少 OCR，请先识别当前页'.tl;
      case 'no_ocr_lines':
      case 'empty_pages':
        return '当前页没有可翻译的 OCR 文本'.tl;
      case 'no_visible_pages':
        return '当前没有可翻译的可见页面'.tl;
      case 'coordinator_unavailable':
        return '翻译协调器未就绪，请稍后重试'.tl;
      case 'no_active_provider':
      case 'provider_resolve_failed':
      case 'preferences_load_failed':
      case 'engine_create_failed':
      case 'engine_not_configured':
      case 'missing_languages':
        return '翻译 Provider 未配置或配置无效'.tl;
      case 'missing_credentials':
        return '翻译 Provider 凭据缺失'.tl;
      case 'keyring_unavailable':
        return '凭据存储异常，请检查系统钥匙串'.tl;
      default:
        return '翻译失败，请检查 Provider 设置或重试'.tl;
    }
  }

  void openChapterDrawer() {
    _openSideBar(
      context.reader.widget.chapters!.isGrouped
          ? _GroupedChaptersView(context.reader)
          : _ChaptersView(context.reader),
      width: 400,
    );
  }

  void saveCurrentImage() async {
    var result = await selectImageToData();
    if (result == null) {
      return;
    }
    var (imageIndex, data) = result;
    var fileType = detectFileType(data);
    // Save file name: ComicName_EP{chapter}_P{page}.{ext} to avoid conflict.
    // The chapter index of different group is continuous, so we use chapter number is enough.
    var filename =
        "${context.reader.widget.name}_EP${context.reader.chapter}_P${imageIndex + 1}${fileType.ext}";
    saveFile(data: data, filename: filename);
  }

  Future<void> _openCaptureDialog(Uint8List imageBytes) async {
    if (!mounted || imageBytes.isEmpty) {
      return;
    }

    await showDialog(
      context: context,
      builder: (dialogContext) => CaptureBackgroundDialog(
        imageBytes: imageBytes,
        comicId: context.reader.cid,
        sourceKey: context.reader.type.sourceKey,
        title: context.reader.widget.name,
        cover: context.reader.widget.history.cover,
      ),
    );
  }

  Future<Uint8List?> _readBackgroundPageBytes(
    String imageKey, {
    Map<String, Uint8List>? cache,
  }) async {
    if (cache != null && cache.containsKey(imageKey)) {
      return cache[imageKey];
    }

    try {
      Uint8List bytes;
      if (imageKey.startsWith('file://')) {
        bytes = await File(imageKey.substring(7)).readAsBytes();
      } else {
        final resolvedCache = await CacheManager().findCache(
          '$imageKey@${context.reader.type.sourceKey}@${context.reader.cid}@${context.reader.eid}',
        );
        if (resolvedCache == null) {
          return null;
        }
        bytes = await resolvedCache.readAsBytes();
      }

      if (cache != null && bytes.isNotEmpty) {
        cache[imageKey] = bytes;
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List> _stitchImages(
    List<Uint8List> imageBytesList, {
    required bool isVertical,
    bool isRTL = false,
  }) async {
    if (imageBytesList.isEmpty) {
      throw StateError('Cannot stitch an empty image list');
    }

    final orderedImages = isRTL && !isVertical
        ? [...imageBytesList].reversed.toList()
        : imageBytesList;
    final decoded = <({ui.Image image, int width, int height})>[];
    try {
      for (final bytes in orderedImages) {
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        decoded.add((
          image: frame.image,
          width: frame.image.width,
          height: frame.image.height,
        ));
      }

      if (isVertical) {
        final maxWidth = decoded
            .map((entry) => entry.width)
            .reduce((a, b) => math.max(a, b));
        final totalHeight = decoded.fold<double>(
          0,
          (sum, entry) =>
              sum + entry.height * (maxWidth / entry.width).toDouble(),
        );

        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        double cursorY = 0.0;
        for (final entry in decoded) {
          final scale = maxWidth / entry.width;
          final targetWidth = maxWidth.toDouble();
          final targetHeight = entry.height * scale;
          final dstRect = Rect.fromLTWH(0, cursorY, targetWidth, targetHeight);
          canvas.drawImageRect(
            entry.image,
            Rect.fromLTWH(
              0,
              0,
              entry.width.toDouble(),
              entry.height.toDouble(),
            ),
            dstRect,
            Paint(),
          );
          cursorY += targetHeight;
        }

        final picture = recorder.endRecording();
        final stitched = await picture.toImage(maxWidth, totalHeight.round());
        final byteData = await stitched.toByteData(
          format: ui.ImageByteFormat.png,
        );
        final result = byteData?.buffer.asUint8List() ?? Uint8List(0);
        stitched.dispose();
        return result;
      }

      final maxHeight = decoded
          .map((entry) => entry.height)
          .reduce((a, b) => math.max(a, b));
      final totalWidth = decoded.fold<double>(
        0,
        (sum, entry) =>
            sum + entry.width * (maxHeight / entry.height).toDouble(),
      );

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      double cursorX = 0.0;
      for (final entry in decoded) {
        final scale = maxHeight / entry.height;
        final targetWidth = entry.width * scale;
        final targetHeight = maxHeight.toDouble();
        final dstRect = Rect.fromLTWH(cursorX, 0, targetWidth, targetHeight);
        canvas.drawImageRect(
          entry.image,
          Rect.fromLTWH(0, 0, entry.width.toDouble(), entry.height.toDouble()),
          dstRect,
          Paint(),
        );
        cursorX += targetWidth;
      }

      final picture = recorder.endRecording();
      final stitched = await picture.toImage(totalWidth.round(), maxHeight);
      final byteData = await stitched.toByteData(
        format: ui.ImageByteFormat.png,
      );
      final result = byteData?.buffer.asUint8List() ?? Uint8List(0);
      stitched.dispose();
      return result;
    } finally {
      for (final entry in decoded) {
        entry.image.dispose();
      }
    }
  }

  Future<Uint8List?> _captureCurrentViewBytes() async {
    final reader = context.reader;
    if (!reader.mode.isContinuous) {
      final result = await selectImageToData();
      if (result == null) return null;
      return result.$2;
    }

    final imageViewController = reader._imageViewController;
    if (imageViewController is! _ContinuousModeState) {
      final result = await selectImageToData();
      if (result == null) return null;
      return result.$2;
    }

    final maxScreen = reader.visibleScreenCount > 0
        ? reader.visibleScreenCount
        : 1;
    final anchorPage = reader.page.clamp(1, maxScreen);
    final visiblePages =
        imageViewController.itemPositionsListener.itemPositions.value
            .where(
              (pos) => pos.itemLeadingEdge < 1.0 && pos.itemTrailingEdge > 0.0,
            )
            .map((pos) => pos.index)
            .where((index) => index >= 1 && index <= maxScreen)
            .where((page) => page >= anchorPage - 1 && page <= anchorPage + 1)
            .toSet()
            .toList()
          ..sort();

    final sortedPages =
        visiblePages.isNotEmpty && visiblePages.contains(anchorPage)
        ? visiblePages
        : [anchorPage];

    final targetPages = reader.mode == ReaderMode.continuousTopToBottom
        ? sortedPages.take(2).toList()
        : sortedPages.take(3).toList();

    if (targetPages.isEmpty) {
      final result = await selectImageToData();
      if (result == null) return null;
      return result.$2;
    }

    if (targetPages.length == 1) {
      final screen = reader.getVisibleScreen(targetPages.first);
      final rawIdx =
          screen?.rawImageIndices.firstOrNull ?? (targetPages.first - 1);
      return _readBackgroundPageBytes(reader.images![rawIdx]);
    }

    final pageBytes = <Uint8List>[];
    for (final page in targetPages) {
      final screen = reader.getVisibleScreen(page);
      final rawIdx = screen?.rawImageIndices.firstOrNull ?? (page - 1);
      final imageKey = reader.images![rawIdx];
      final bytes = await _readBackgroundPageBytes(imageKey);
      if (bytes != null && bytes.isNotEmpty) {
        pageBytes.add(bytes);
      }
    }

    if (pageBytes.length < 2) {
      return pageBytes.isNotEmpty ? pageBytes.first : null;
    }

    return _stitchImages(
      pageBytes,
      isVertical: reader.mode == ReaderMode.continuousTopToBottom,
      isRTL: reader.mode == ReaderMode.continuousRightToLeft,
    );
  }

  Future<List<_ReaderBackgroundPage>> _collectVisibleBackgroundPages() async {
    final reader = context.reader;
    final imageViewController = reader._imageViewController;
    final pages = <_ReaderBackgroundPage>[];
    final cache = <String, Uint8List>{};

    if (imageViewController is _GalleryModeState) {
      final range = imageViewController.getCurrentPageImageRange();
      if (range == null) {
        return pages;
      }

      final (startIndex, endIndex) = range;
      final visibleIndices = List<int>.generate(
        endIndex - startIndex,
        (i) => startIndex + i,
      );
      for (final i in visibleIndices) {
        if (i < 0 || i >= reader.images!.length) {
          continue;
        }
        final imageKey = reader.images![i];
        final data = await _readBackgroundPageBytes(imageKey, cache: cache);
        if (data == null || data.isEmpty) {
          continue;
        }

        final label = visibleIndices.length == 2 && visibleIndices.first == i
            ? '左页'.tl
            : visibleIndices.length == 2 && visibleIndices.last == i
            ? '右页'.tl
            : 'Page @page'.tlParams({'page': i + 1});

        pages.add(_ReaderBackgroundPage(index: i, label: label, bytes: data));
      }
      return pages;
    }

    if (imageViewController is _ContinuousModeState) {
      final maxScreen = reader.visibleScreenCount;
      final visibleScreens =
          imageViewController.itemPositionsListener.itemPositions.value
              .where(
                (pos) =>
                    pos.itemLeadingEdge < 1.0 && pos.itemTrailingEdge > 0.0,
              )
              .map((pos) => pos.index)
              .where((index) => index >= 1 && index <= maxScreen)
              .toSet()
              .toList()
            ..sort();

      if (visibleScreens.isEmpty) {
        return pages;
      }

      final maxPages = reader.mode == ReaderMode.continuousTopToBottom ? 2 : 3;
      final limitedScreens = visibleScreens.take(maxPages).toList();
      for (final screenIdx in limitedScreens) {
        final screen = reader.getVisibleScreen(screenIdx);
        final rawIdx = screen?.rawImageIndices.firstOrNull;
        if (rawIdx == null ||
            rawIdx < 0 ||
            rawIdx >= (reader.images?.length ?? 0)) {
          continue;
        }
        final data = await _readBackgroundPageBytes(
          reader.images![rawIdx],
          cache: cache,
        );
        if (data != null && data.isNotEmpty) {
          pages.add(
            _ReaderBackgroundPage(
              index: rawIdx,
              label: 'Page @page'.tlParams({'page': rawIdx + 1}),
              bytes: data,
            ),
          );
        }
      }
      return pages;
    }

    final index = reader.page - 1;
    if (index < 0 || index >= reader.images!.length) {
      return pages;
    }
    final data = await _readBackgroundPageBytes(
      reader.images![index],
      cache: cache,
    );
    if (data != null && data.isNotEmpty) {
      pages.add(
        _ReaderBackgroundPage(
          index: index,
          label: 'Page @page'.tlParams({'page': index + 1}),
          bytes: data,
        ),
      );
    }
    return pages;
  }

  Future<void> _saveCurrentPageToBackground() async {
    final pages = await _collectVisibleBackgroundPages();
    if (pages.isEmpty || !mounted) {
      return;
    }

    if (pages.length == 1) {
      await _openCaptureDialog(pages.first.bytes);
      return;
    }

    final selected = await showModalBottomSheet<_ReaderBackgroundPage>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          child: Container(
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '选择要抓取的漫画页'.tl,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(sheetContext).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 220,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: pages.length,
                    itemBuilder: (itemContext, index) {
                      final page = pages[index];
                      return GestureDetector(
                        onTap: () => Navigator.of(sheetContext).pop(page),
                        child: SizedBox(
                          width: 148,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(16),
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: theme
                                          .colorScheme
                                          .surfaceContainerHighest,
                                    ),
                                    child: Image.memory(
                                      page.bytes,
                                      fit: BoxFit.contain,
                                      gaplessPlayback: true,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                page.label,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.labelLarge,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                    separatorBuilder: (_, __) => const SizedBox(width: 12),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (selected == null || !mounted) {
      return;
    }

    await _openCaptureDialog(selected.bytes);
  }

  void share() async {
    var result = await selectImageToData();
    if (result == null) {
      return;
    }
    var (imageIndex, data) = result;
    var fileType = detectFileType(data);
    var filename =
        "${context.reader.widget.name}_EP${context.reader.chapter}_P${imageIndex + 1}${fileType.ext}";
    Share.shareFile(data: data, filename: filename, mime: fileType.mime);
  }

  void openSetting() {
    final paneScope = PaneScope.maybeOf(context);
    final Object token;
    if (paneScope == null) {
      // Root-Navigator fullscreen reader: no pane scope, covers whole window.
      token = GestureButtonsController.instance
          .acquireFullscreenReaderSettings();
      _readerSettingsTokens[token] = (
        desktopId: null,
        pane: 'single',
        fullscreen: true,
      );
    } else {
      final desktopId =
          DesktopScope.maybeOf(context) ??
          context.reader._desktopId ??
          QuickNavController.instance.activeDesktopId;
      final pane = paneScope.name;
      token = GestureButtonsController.instance.acquireReaderSettings(
        desktopId,
        pane,
      );
      _readerSettingsTokens[token] = (
        desktopId: desktopId,
        pane: pane,
        fullscreen: false,
      );
    }
    _openSideBar(
      ReaderSettings(
        comicId: context.reader.cid,
        comicSource: context.reader.type.sourceKey,
        useSectionNavigation: true,
        chainIndex: true,
        onChanged: (key) {
          if (key == "readerMode") {
            context.reader.mode = ReaderMode.fromKey(
              appdata.settings.getReaderSetting(
                context.reader.cid,
                context.reader.type.sourceKey,
                key,
              ),
            );
            QuickNavController.instance.notifyReaderModeChanged();
          }
          if (key == "enableTurnPageByVolumeKey") {
            if (appdata.settings.getReaderSetting(
              context.reader.cid,
              context.reader.type.sourceKey,
              key,
            )) {
              context.reader.handleVolumeEvent();
            } else {
              context.reader.stopVolumeEvent();
            }
          }
          if (key == "quickCollectImage") {
            addDragListener();
          }
          if (key == "showChapterComments" ||
              key == "showChapterCommentsAtEnd") {
            update();
          }
          if (key == "continuousChapterTransition") {
            context.reader.update();
          }
          if (key == "preloadImageCount" ||
              key == "comicSpecificSettings" ||
              key == "readerMode" ||
              key == "readerScreenPicNumberForLandscape" ||
              key == "readerScreenPicNumberForPortrait" ||
              key == "showSingleImageOnFirstPage") {
            context.reader.schedulePreload();
          }
          if (key == "spreadSplitLeftInset" || key == "spreadSplitRightInset") {
            context.reader.onSpreadInsetChanged();
          } else if (key == "spreadSplitStrategy" ||
              key == "spreadSplitOrder" ||
              key == "spreadSplitOffset" ||
              key == "spreadSplitAspectRatioThreshold" ||
              key == "comicSpecificSettings" ||
              key == "readerMode" ||
              key == "readerScreenPicNumberForLandscape" ||
              key == "readerScreenPicNumberForPortrait") {
            context.reader.onSpreadSplitConfigChanged();
          }
          if (key == "readerBackgroundMode" ||
              key == "comicSpecificSettings" ||
              key == "readerMode") {
            context.reader.onReaderBackgroundModeChanged();
          }
          if (key == "imageProcessingRecipe" ||
              key == "processingExecutionMode" ||
              key == "processingCapabilityTier" ||
              key == "comicSpecificSettings") {
            context.reader.onImageProcessingConfigChanged();
          }
          if (key == "ocrAutoRecognize" ||
              key == "ocrAutoRecognizeMode" ||
              key == "ocrSourceLanguage" ||
              key == "ocrUsesLanguageCorrection" ||
              key == "ocrRecognitionLanguages" ||
              key == "ocrRecognitionLevel" ||
              key == "ocrAutomaticallyDetectsLanguage" ||
              key == "ocrMinimumTextHeight" ||
              key == "ocrRegionOfInterest" ||
              key == "ocrRevision" ||
              key == "ocrOrientationOverride" ||
              key == "ocrCustomWords" ||
              key == "comicSpecificSettings") {
            context.reader.onOcrSettingChangedFromUi(key);
          }
          if (key == "translationSettings") {
            context.reader.onTranslationSettingsChangedFromUi();
          }
          context.reader.update();
        },
      ),
      width: 400,
      onComplete: () => _releaseReaderSettingsToken(token),
    );
  }

  void _openSideBar(
    Widget widget, {
    double width = 400,
    void Function()? onComplete,
  }) {
    _gestureDetectorState?.ignoreNextTap();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showSideBar(
        context,
        widget,
        width: width,
        dismissible: true,
      ).whenComplete(() {
        _gestureDetectorState?.clearIgnoreNextTap();
        onComplete?.call();
      });
    });
  }

  bool shouldShowChapterComments() {
    // Check if chapters exist
    if (context.reader.widget.chapters == null) return false;

    // Check if setting is enabled
    var showChapterComments = appdata.settings.getReaderSetting(
      context.reader.cid,
      context.reader.type.sourceKey,
      'showChapterComments',
    );
    if (showChapterComments != true) return false;

    // Check if comic source supports chapter comments
    var source = ComicSource.find(context.reader.type.sourceKey);
    if (source == null || source.chapterCommentsLoader == null) return false;

    return true;
  }

  void openChapterComments() {
    var source = ComicSource.find(context.reader.type.sourceKey);
    if (source == null) return;

    var chapters = context.reader.widget.chapters;
    if (chapters == null) return;

    var chapterIndex = context.reader.chapter - 1;
    var epId = chapters.ids.elementAt(chapterIndex);
    var chapterTitle = chapters.titles.elementAt(chapterIndex);

    showSideBar(
      context,
      ChapterCommentsPage(
        comicId: context.reader.cid,
        epId: epId,
        source: source,
        comicTitle: context.reader.widget.name,
        chapterTitle: chapterTitle,
      ),
    );
  }

  Widget buildEpChangeButton() {
    final extraWidth = context.padding.left + context.padding.right;
    if (context.reader.widget.chapters == null) return const SizedBox();
    switch (showFloatingButtonValue) {
      case 0:
        return Container(
          width: 58 + extraWidth,
          height: 58,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(
            lastValue == 1
                ? Icons.arrow_forward_ios
                : Icons.arrow_back_ios_outlined,
            size: 24,
            color: Theme.of(context).colorScheme.onPrimaryContainer,
          ),
        );
      case -1:
      case 1:
        return SizedBox(
          width: 58 + extraWidth,
          height: 58,
          child: Material(
            color: Theme.of(context).colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(16),
            elevation: 2,
            child: InkWell(
              onTap: () {
                context.reader.performUserNavigation(() {
                  if (showFloatingButtonValue == 1) {
                    context.reader.toNextChapter();
                  } else if (showFloatingButtonValue == -1) {
                    context.reader.toPrevChapter();
                  }
                });
                setFloatingButton(0);
              },
              borderRadius: BorderRadius.circular(16),
              child: Center(
                child: Icon(
                  _getArrowIcon(isReversed, showFloatingButtonValue),
                  size: 24,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                ),
              ),
            ),
          ),
        );
    }
    return const SizedBox();
  }

  IconData _getArrowIcon(bool reversed, int value) {
    if (reversed) {
      return value == 1
          ? Icons.arrow_back_ios_outlined
          : Icons.arrow_forward_ios;
    } else {
      return value == 1
          ? Icons.arrow_forward_ios
          : Icons.arrow_back_ios_outlined;
    }
  }

  /// If there is only one image on screen, return it.
  ///
  /// If there are multiple images on screen,
  /// show an overlay to let the user select an image.
  ///
  /// The return value is the index of the selected image.
  Future<int?> selectImage() async {
    var reader = context.reader;
    var imageViewController = context.reader._imageViewController;

    bool needsSelection = false;
    int? singleImageIndex;

    if (imageViewController is _GalleryModeState) {
      var range = imageViewController.getCurrentPageImageRange();
      if (range != null) {
        var (startIndex, endIndex) = range;
        int actualImageCount = endIndex - startIndex;
        if (actualImageCount == 1) {
          needsSelection = false;
          singleImageIndex = startIndex;
        } else {
          needsSelection = true;
        }
      }
    } else if (imageViewController is _ContinuousModeState) {
      needsSelection = false;
      singleImageIndex = reader.page - 1;
    }

    if (!needsSelection && singleImageIndex != null) {
      return singleImageIndex;
    } else {
      var location = await _showSelectImageOverlay();
      if (location == null) {
        return null;
      }
      var imageKey = imageViewController!.getImageKeyByOffset(location);
      if (imageKey == null) {
        return null;
      }
      return reader.images!.indexOf(imageKey);
    }
  }

  /// Same as [selectImage], but return the image data with its index.
  /// Returns (imageIndex, imageData) or null if cancelled.
  Future<(int, Uint8List)?> selectImageToData() async {
    var i = await selectImage();
    if (i == null) {
      return null;
    }
    var imageKey = context.reader.images![i];
    Uint8List data;
    if (imageKey.startsWith("file://")) {
      data = await File(imageKey.substring(7)).readAsBytes();
    } else {
      data = await (await CacheManager().findCache(
        "$imageKey@${context.reader.type.sourceKey}@${context.reader.cid}@${context.reader.eid}",
      ))!.readAsBytes();
    }
    return (i, data);
  }

  Future<Offset?> _showSelectImageOverlay() {
    if (_isOpen) {
      openOrClose();
    }

    var completer = Completer<Offset?>();

    var overlay = Overlay.of(context);
    OverlayEntry? entry;
    entry = OverlayEntry(
      builder: (context) {
        return Positioned.fill(
          child: _SelectImageOverlayContent(
            onTap: (offset) {
              completer.complete(offset);
              entry!.remove();
            },
            onDispose: () {
              if (!completer.isCompleted) {
                completer.complete(null);
              }
            },
          ),
        );
      },
    );
    overlay.insert(entry);

    return completer.future;
  }
}

class _ReaderBackgroundPage {
  const _ReaderBackgroundPage({
    required this.index,
    required this.label,
    required this.bytes,
  });

  final int index;
  final String label;
  final Uint8List bytes;
}

class _BatteryWidget extends StatefulWidget {
  @override
  _BatteryWidgetState createState() => _BatteryWidgetState();
}

class _BatteryWidgetState extends State<_BatteryWidget> {
  late Battery _battery;
  late int _batteryLevel = 100;
  Timer? _timer;
  bool _hasBattery = false;
  BatteryState state = BatteryState.unknown;

  @override
  void initState() {
    super.initState();
    _battery = Battery();
    _checkBatteryAvailability();
  }

  void _checkBatteryAvailability() async {
    try {
      _batteryLevel = await _battery.batteryLevel;
      state = await _battery.batteryState;
      if (_batteryLevel > 0 && state != BatteryState.unknown) {
        if (!mounted) return;
        setState(() {
          _hasBattery = true;
        });
        _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
          _battery.batteryLevel.then((level) {
            if (mounted && _batteryLevel != level) {
              setState(() {
                _batteryLevel = level;
              });
            }
          });
        });
      }
    } catch (_) {
      // ignore
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasBattery) {
      return const SizedBox.shrink(); //Empty Widget
    }
    return _batteryInfo(_batteryLevel);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Widget _batteryInfo(int batteryLevel) {
    IconData batteryIcon;
    Color batteryColor = context.colorScheme.onSurface;

    if (state == BatteryState.charging) {
      batteryIcon = Icons.battery_charging_full;
    } else if (batteryLevel >= 96) {
      batteryIcon = Icons.battery_full_sharp;
    } else if (batteryLevel >= 84) {
      batteryIcon = Icons.battery_6_bar_sharp;
    } else if (batteryLevel >= 72) {
      batteryIcon = Icons.battery_5_bar_sharp;
    } else if (batteryLevel >= 60) {
      batteryIcon = Icons.battery_4_bar_sharp;
    } else if (batteryLevel >= 48) {
      batteryIcon = Icons.battery_3_bar_sharp;
    } else if (batteryLevel >= 36) {
      batteryIcon = Icons.battery_2_bar_sharp;
    } else if (batteryLevel >= 24) {
      batteryIcon = Icons.battery_1_bar_sharp;
    } else if (batteryLevel >= 12) {
      batteryIcon = Icons.battery_0_bar_sharp;
    } else {
      batteryIcon = Icons.battery_alert_sharp;
      batteryColor = Colors.red;
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          batteryIcon,
          size: 16,
          color: batteryColor,
          // Stroke
          shadows: List.generate(9, (index) {
            if (index == 4) {
              return null;
            }
            double offsetX = (index % 3 - 1) * 0.8;
            double offsetY = ((index / 3).floor() - 1) * 0.8;
            return Shadow(
              color: context.colorScheme.onInverseSurface,
              offset: Offset(offsetX, offsetY),
            );
          }).whereType<Shadow>().toList(),
        ),
        Flexible(child: ReaderCornerInfoText('$batteryLevel%')),
      ],
    );
  }
}

class _ClockWidget extends StatefulWidget {
  @override
  _ClockWidgetState createState() => _ClockWidgetState();
}

class _ClockWidgetState extends State<_ClockWidget> {
  late String _currentTime;
  late Timer _timer;

  @override
  void initState() {
    super.initState();
    _currentTime = _getCurrentTime();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final time = _getCurrentTime();
      if (_currentTime != time) {
        setState(() {
          _currentTime = time;
        });
      }
    });
  }

  String _getCurrentTime() {
    final now = DateTime.now();
    return "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}";
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ReaderCornerInfoText(_currentTime);
  }
}

class _SelectImageOverlayContent extends StatefulWidget {
  const _SelectImageOverlayContent({
    required this.onTap,
    required this.onDispose,
  });

  final void Function(Offset) onTap;

  final void Function() onDispose;

  @override
  State<_SelectImageOverlayContent> createState() =>
      _SelectImageOverlayContentState();
}

class _SelectImageOverlayContentState
    extends State<_SelectImageOverlayContent> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (details) {
        widget.onTap(details.globalPosition);
      },
      child: Container(
        color: Colors.black.withAlpha(50),
        child: Align(
          alignment: Alignment(0, -0.8),
          child: Container(
            width: 232,
            height: 42,
            decoration: BoxDecoration(
              color: context.colorScheme.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: context.colorScheme.outlineVariant),
            ),
            child: Row(
              children: [
                const SizedBox(width: 8),
                const Icon(Icons.info_outline),
                const SizedBox(width: 16),
                Text(
                  "Click to select an image".tl,
                  style: TextStyle(
                    fontSize: 16,
                    color: context.colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OcrChapterBatchStatusBar extends StatefulWidget {
  const _OcrChapterBatchStatusBar({
    required this.controller,
    required this.onOpenDetails,
  });

  final OcrChapterBatchController controller;
  final VoidCallback onOpenDetails;

  @override
  State<_OcrChapterBatchStatusBar> createState() =>
      _OcrChapterBatchStatusBarState();
}

class _OcrChapterBatchStatusBarState extends State<_OcrChapterBatchStatusBar> {
  void _handleChanged() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    if (!widget.controller.isDisposed) {
      widget.controller.addListener(_handleChanged);
    }
  }

  @override
  void didUpdateWidget(covariant _OcrChapterBatchStatusBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      if (!oldWidget.controller.isDisposed) {
        oldWidget.controller.removeListener(_handleChanged);
      }
      if (!widget.controller.isDisposed) {
        widget.controller.addListener(_handleChanged);
      }
    }
  }

  @override
  void dispose() {
    if (!widget.controller.isDisposed) {
      widget.controller.removeListener(_handleChanged);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    if (c.isDisposed || !c.shouldShowStatusBanner) {
      return const SizedBox.shrink();
    }
    final status = c.status;
    final theme = Theme.of(context);
    final maxWidth = math.min(
      340.0,
      math.max(180.0, MediaQuery.of(context).size.width - 24.0),
    );

    final String label = switch (status) {
      OcrChapterBatchStatus.scanning => '批量 OCR 扫描中...'.tl,
      OcrChapterBatchStatus.running => 'Batch OCR @done/@total'.tlParams({
        'done': c.settledCount,
        'total': c.totalCount,
      }),
      OcrChapterBatchStatus.paused => 'Batch OCR paused @done/@total'.tlParams({
        'done': c.settledCount,
        'total': c.totalCount,
      }),
      OcrChapterBatchStatus.completed =>
        'Batch OCR done: @ok succeeded, @skipped skipped'.tlParams({
          'ok': c.succeededCount,
          'skipped': c.cachedSkippedCount,
        }),
      OcrChapterBatchStatus.completedWithErrors =>
        'Batch OCR done: @ok succeeded, @skipped skipped, @failed failed'
            .tlParams({
              'ok': c.succeededCount,
              'skipped': c.cachedSkippedCount,
              'failed': c.failedCount,
            }),
      OcrChapterBatchStatus.cancelled =>
        'Batch OCR cancelled @done/@total'.tlParams({
          'done': c.settledCount,
          'total': c.totalCount,
        }),
      OcrChapterBatchStatus.idle => '',
    };

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Material(
        key: const ValueKey('ocr_batch_status_bar'),
        elevation: 3,
        color: theme.colorScheme.surfaceContainerHighest.withAlpha(235),
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: widget.onOpenDetails,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (c.canPause)
                      IconButton(
                        key: const ValueKey('ocr_batch_pause_button'),
                        tooltip: '暂停'.tl,
                        icon: const Icon(Icons.pause, size: 18),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 28,
                          minHeight: 28,
                        ),
                        onPressed: c.pause,
                      ),
                    if (c.canResume)
                      IconButton(
                        key: const ValueKey('ocr_batch_resume_button'),
                        tooltip: '恢复'.tl,
                        icon: const Icon(Icons.play_arrow, size: 18),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 28,
                          minHeight: 28,
                        ),
                        onPressed: c.resume,
                      ),
                    if (c.canCancel)
                      IconButton(
                        key: const ValueKey('ocr_batch_cancel_button'),
                        tooltip: '取消'.tl,
                        icon: const Icon(Icons.close, size: 18),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 28,
                          minHeight: 28,
                        ),
                        onPressed: c.cancel,
                      ),
                    if (c.canRetryFailedPages)
                      IconButton(
                        key: const ValueKey('ocr_batch_retry_button'),
                        tooltip: '仅重试失败页面'.tl,
                        icon: const Icon(Icons.refresh, size: 18),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 28,
                          minHeight: 28,
                        ),
                        onPressed: () => unawaited(c.retryFailedPages()),
                      ),
                    if (!c.isActive)
                      IconButton(
                        key: const ValueKey('ocr_batch_dismiss_button'),
                        tooltip: '关闭提示'.tl,
                        icon: const Icon(Icons.close, size: 16),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 26,
                          minHeight: 26,
                        ),
                        onPressed: c.dismissBanner,
                      ),
                  ],
                ),
                if (c.isActive && c.totalCount > 0) ...[
                  const SizedBox(height: 4),
                  SizedBox(
                    width: 180,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: c.progress,
                        minHeight: 3,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
