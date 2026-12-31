part of 'reader.dart';

class _ReaderImages extends StatefulWidget {
  const _ReaderImages({super.key});

  @override
  State<_ReaderImages> createState() => _ReaderImagesState();
}

class _ReaderImagesState extends State<_ReaderImages> {
  String? error;

  bool inProgress = false;
  bool _loadScheduled = false;
  bool _forceRefresh = false;

  late _ReaderState reader;

  void _scheduleLoad() {
    if (_loadScheduled || inProgress) return;
    _loadScheduled = true;
    Future.microtask(load);
  }

  @override
  void initState() {
    reader = context.reader;
    reader.isLoading = true;
    super.initState();
    _scheduleLoad();
  }

  /// Handle jumping to the last valid display page when _jumpToLastPageOnLoad is true.
  /// We must never pass a physical image index here; the reader page is always a display page.
  void _handleJumpToLastPage() {
    if (reader._jumpToLastPageOnLoad) {
      reader.toPage(reader.lastValidDisplayPage);
      reader._jumpToLastPageOnLoad = false;
    }
  }

  void load() async {
    if (inProgress) return;
    inProgress = true;
    _loadScheduled = false;
    await Future.microtask(() {});
    if (!mounted) {
      inProgress = false;
      return;
    }

    final targetSourceKey = reader.type.sourceKey;
    final targetCid = reader.cid;
    final targetEid = reader.eid;
    final targetChapter = reader.chapter;
    final forceRefresh = _forceRefresh;
    _forceRefresh = false;

    try {
      final res = await reader.loadChapterImages(
        targetChapter,
        forceRefresh: forceRefresh,
      );
      if (!mounted ||
          reader.type.sourceKey != targetSourceKey ||
          reader.cid != targetCid ||
          reader.eid != targetEid ||
          reader.chapter != targetChapter) {
        return;
      }
      if (res.error) {
        reader._clearLoadedImagesIdentity();
        setState(() {
          error = res.errorMessage;
          reader.isLoading = false;
        });
        reader._preloadController.onChapterLoadFailed();
      } else {
        setState(() {
          reader.setChapterImagesIfCurrent(
            sourceKey: targetSourceKey,
            cid: targetCid,
            eid: targetEid,
            chapter: targetChapter,
            data: res.data,
          );
          reader.isLoading = false;
          _handleJumpToLastPage();
          Future.microtask(() {
            reader.updateHistory();
          });
        });
        reader._preloadController.onChapterLoaded(targetChapter);
      }
    } catch (e) {
      if (mounted &&
          reader.type.sourceKey == targetSourceKey &&
          reader.cid == targetCid &&
          reader.eid == targetEid &&
          reader.chapter == targetChapter) {
        reader._clearLoadedImagesIdentity();
        setState(() {
          error = e.toString();
          reader.isLoading = false;
        });
        reader._preloadController.onChapterLoadFailed();
      }
    } finally {
      inProgress = false;
      _loadScheduled = false;
    }

    if (mounted) {
      context.readerScaffold.update();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (reader.isLoading) {
      if (!inProgress && !_loadScheduled) {
        _scheduleLoad();
      }
      return const Center(child: CircularProgressIndicator());
    } else if (error != null) {
      return GestureDetector(
        onTap: () {
          context.readerScaffold.openOrClose();
        },
        child: SizedBox.expand(
          child: NetworkError(
            message: error!,
            retry: () {
              setState(() {
                _forceRefresh = true;
                reader.isLoading = true;
                error = null;
              });
              _scheduleLoad();
            },
          ),
        ),
      );
    } else if (reader.isAllPagesFiltered) {
      return _buildAllPagesFilteredView(context);
    } else {
      if (reader.mode.isGallery) {
        var showComments =
            appdata.settings.getReaderSetting(
              reader.cid,
              reader.type.sourceKey,
              'showChapterComments',
            ) ==
            true;
        var showCommentsAtEnd =
            appdata.settings.getReaderSetting(
              reader.cid,
              reader.type.sourceKey,
              'showChapterCommentsAtEnd',
            ) ==
            true;
        return _GalleryMode(
          key: Key(
            '${reader.mode.key}_${reader.imagesPerPage}_${showComments}_$showCommentsAtEnd',
          ),
        );
      } else {
        return _ContinuousMode(
          key: ValueKey('continuous_${reader.continuousSessionId}'),
        );
      }
    }
  }

  Widget _buildAllPagesFilteredView(BuildContext context) {
    return GestureDetector(
      onTap: () {
        context.readerScaffold.openOrClose();
      },
      child: Container(
        color: context.colorScheme.surface,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.visibility_off_outlined,
              size: 64,
              color: context.colorScheme.secondary,
            ),
            const SizedBox(height: 16),
            Text(
              '本章节的所有页面都被过滤规则隐藏'.tl,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () {
                reader.tempShowAllPages = true;
                reader.recalculatePageFilter(preserveTempShowAll: true);
                context.readerScaffold.update();
              },
              icon: const Icon(Icons.visibility),
              label: Text('临时显示全部页面'.tl),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (reader.chapter > 1)
                  OutlinedButton(
                    onPressed: () => reader.toPrevChapter(),
                    child: Text('Previous Chapter'.tl),
                  ),
                if (reader.chapter > 1 && reader.chapter < reader.maxChapter)
                  const SizedBox(width: 16),
                if (reader.chapter < reader.maxChapter)
                  OutlinedButton(
                    onPressed: () => reader.toNextChapter(),
                    child: Text('Next Chapter'.tl),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _GalleryMode extends StatefulWidget {
  const _GalleryMode({super.key});

  @override
  State<_GalleryMode> createState() => _GalleryModeState();
}

class _GalleryModeState extends State<_GalleryMode>
    implements _ImageViewController {
  late PageController controller;

  bool _isUserDragging = false;
  int? _dragStartChapter;
  int? _dragStartPage;

  @override
  bool get isUserInteracting => _isUserDragging;

  int get preCacheCount => reader.preloadImageCount;

  final Map<String, PhotoViewController> photoViewControllers = {};
  bool _controllerCleanupScheduled = false;

  void _scheduleControllerCleanup() {
    if (_controllerCleanupScheduled) return;
    _controllerCleanupScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _controllerCleanupScheduled = false;
      if (!mounted) return;
      final maxPage = totalPages > 0 ? totalPages : 1;
      final safePage = reader.page.clamp(1, maxPage);
      final keepKeys = <String>{
        _controllerKeyForPage(safePage),
        if (safePage - 1 >= 1) _controllerKeyForPage(safePage - 1),
        if (safePage + 1 <= totalPages) _controllerKeyForPage(safePage + 1),
      };
      _disposeUnusedControllers(keepKeys);
    });
  }

  String _controllerKeyForPage(int displayPage) {
    if (displayPage <= 0 || displayPage >= totalPages + 1) {
      return 'boundary_$displayPage';
    }
    if (isChapterCommentsPage(displayPage)) {
      return 'comments_${reader.chapter}';
    }
    final screen = reader.getVisibleScreen(displayPage);
    if (screen == null || screen.fragments.isEmpty) {
      return 'page_${reader.chapter}_$displayPage';
    }
    if (screen.fragments.length == 1) {
      final f = screen.fragments.first;
      return '${reader.chapter}_${f.rawImageIndex}_${f.subPageIndex}_${f.cropRect != null ? 1 : 0}';
    }
    return '${reader.chapter}_multi_${screen.rawImageIndices.join(',')}';
  }

  void _disposeUnusedControllers(Set<String> keepKeys) {
    final keys = photoViewControllers.keys.toList();
    for (final key in keys) {
      if (!keepKeys.contains(key)) {
        photoViewControllers.remove(key)?.dispose();
      }
    }
  }

  late _ReaderState reader;

  bool get showChapterCommentsAtEnd {
    if (reader.mode != ReaderMode.galleryLeftToRight &&
        reader.mode != ReaderMode.galleryRightToLeft) {
      return false;
    }
    if (reader.widget.chapters == null) return false;
    var source = ComicSource.find(reader.type.sourceKey);
    if (source?.chapterCommentsLoader == null) return false;
    return appdata.settings.getReaderSetting(
              reader.cid,
              reader.type.sourceKey,
              'showChapterComments',
            ) ==
            true &&
        appdata.settings.getReaderSetting(
              reader.cid,
              reader.type.sourceKey,
              'showChapterCommentsAtEnd',
            ) ==
            true;
  }

  int get totalImagePages => reader.visibleScreenCount;

  int get totalPages => reader.totalPages;

  bool isChapterCommentsPage(int pageIndex) {
    return showChapterCommentsAtEnd && pageIndex == totalImagePages + 1;
  }

  var imageStates = <State<ComicImage>>{};

  final Map<String, ({bool isDithered, int width, int height})>
  _resolvedLogicalImageMeta = {};
  final Map<String, ({ImageStream stream, ImageStreamListener listener})>
  _observedLogicalStreams = {};
  bool _postFrameOriginAlignScheduled = false;

  ({bool isDithered, int width, int height})? _observeLogicalProviderMeta(
    LogicalPageImageProvider provider,
  ) {
    final key = provider.identityKey;
    final cached = _resolvedLogicalImageMeta[key];
    if (cached != null) {
      return cached;
    }
    if (_observedLogicalStreams.containsKey(key)) {
      return null;
    }
    final stream = provider.resolve(ImageConfiguration.empty);
    var syncCallback = true;
    var resolvedSync = false;
    late final ImageStreamListener listener;
    void recordMeta(({bool isDithered, int width, int height}) meta) {
      if (_resolvedLogicalImageMeta.length > 256) {
        _resolvedLogicalImageMeta.clear();
      }
      _resolvedLogicalImageMeta[key] = meta;
    }

    listener = ImageStreamListener(
      (ImageInfo info, bool synchronousCall) {
        final meta = (
          isDithered: info is LogicalPageImageInfo && info.isEffectiveDithered,
          width: info.image.width,
          height: info.image.height,
        );
        recordMeta(meta);
        if (syncCallback) {
          resolvedSync = true;
        } else {
          _observedLogicalStreams.remove(key);
          stream.removeListener(listener);
          if (mounted) {
            setState(() {});
          }
        }
      },
      onError: (_, __) {
        const meta = (isDithered: false, width: 0, height: 0);
        recordMeta(meta);
        if (syncCallback) {
          resolvedSync = true;
        } else {
          _observedLogicalStreams.remove(key);
          stream.removeListener(listener);
          if (mounted) {
            setState(() {});
          }
        }
      },
    );
    stream.addListener(listener);
    syncCallback = false;
    if (resolvedSync) {
      stream.removeListener(listener);
    } else {
      _observedLogicalStreams[key] = (stream: stream, listener: listener);
    }
    return _resolvedLogicalImageMeta[key];
  }

  Offset? _readerGlobalOriginIfReady() {
    final ro = reader.context.findRenderObject();
    if (ro is RenderBox && ro.hasSize) {
      return ro.localToGlobal(Offset.zero);
    }
    return null;
  }

  Alignment? _computeGalleryPixelAlignedBasePosition({
    required double dpr,
    required double naturalWidth,
    required double naturalHeight,
    required bool enabled,
    required bool isPreScaledLogicalSize,
  }) {
    if (!enabled || naturalWidth <= 0 || naturalHeight <= 0 || dpr <= 0) {
      return null;
    }
    final outerSize = reader.currentLayoutSize;
    if (outerSize == null || outerSize.width <= 0 || outerSize.height <= 0) {
      return null;
    }
    var origin = _readerGlobalOriginIfReady();
    if (origin == null) {
      origin = Offset.zero;
      if (!_postFrameOriginAlignScheduled) {
        _postFrameOriginAlignScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _postFrameOriginAlignScheduled = false;
          if (mounted) {
            setState(() {});
          }
        });
      }
    }
    final logicalInputSize = isPreScaledLogicalSize
        ? Size(naturalWidth, naturalHeight)
        : Size(naturalWidth / dpr, naturalHeight / dpr);
    final fitted = applyBoxFit(BoxFit.contain, logicalInputSize, outerSize);
    final factors = computePixelAlignedCenterFactors(
      outerOriginPhysicalX: origin.dx * dpr,
      outerOriginPhysicalY: origin.dy * dpr,
      outerPhysicalWidth: outerSize.width * dpr,
      outerPhysicalHeight: outerSize.height * dpr,
      childPhysicalWidth: fitted.destination.width * dpr,
      childPhysicalHeight: fitted.destination.height * dpr,
    );
    return Alignment(factors.x, factors.y);
  }

  bool isLongPressing = false;

  int fingers = 0;

  bool _firstLayoutReady = false;
  bool get hasCompletedFirstLayout => _firstLayoutReady;

  void _handleOcrOverlayModeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    reader = context.reader;
    controller = PageController(initialPage: reader.page);
    reader._imageViewController = this;
    Future.microtask(() {
      if (!mounted) return;
      context.readerScaffold.setFloatingButton(0);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _firstLayoutReady = true;
      reader.onReaderViewportReady();
    });
    reader.schedulePreload();
    ocrOverlayChangedNotifier.addListener(_handleOcrOverlayModeChanged);
    super.initState();
  }

  @override
  void dispose() {
    for (final entry in _observedLogicalStreams.values) {
      entry.stream.removeListener(entry.listener);
    }
    _observedLogicalStreams.clear();
    _resolvedLogicalImageMeta.clear();
    for (final controller in photoViewControllers.values) {
      controller.dispose();
    }
    photoViewControllers.clear();
    ocrOverlayChangedNotifier.removeListener(_handleOcrOverlayModeChanged);
    super.dispose();
  }

  /// Get the range of images for the given page. [page] is 1-based.
  (int start, int end) getPageImagesRange(int page) {
    final screen = reader.getVisibleScreen(page);
    if (screen == null || screen.rawImageIndices.isEmpty) {
      return (0, 0);
    }
    return (screen.rawImageIndices.first, screen.rawImageIndices.last + 1);
  }

  /// Get the image indices for current page. Returns null if no images.
  /// Returns a single index if only one image, or a range if multiple images.
  (int, int)? getCurrentPageImageRange() {
    if (reader.images == null || reader.images!.isEmpty) {
      return null;
    }
    final screen = reader.getVisibleScreen(reader.page);
    if (screen == null || screen.rawImageIndices.isEmpty) {
      return null;
    }
    return (screen.rawImageIndices.first, screen.rawImageIndices.last + 1);
  }

  Widget _buildChapterCommentsPage() {
    var source = ComicSource.find(reader.type.sourceKey);
    var chapters = reader.widget.chapters;
    if (source == null || chapters == null) return const SizedBox();
    var chapterIndex = reader.chapter - 1;
    return _EmbeddedChapterCommentsPage(
      comicId: reader.cid,
      epId: chapters.ids.elementAt(chapterIndex),
      source: source,
      comicTitle: reader.widget.name,
      chapterTitle: chapters.titles.elementAt(chapterIndex),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (event) {
        fingers++;
      },
      onPointerUp: (event) {
        fingers--;
      },
      onPointerCancel: (event) {
        fingers--;
      },
      onPointerMove: (event) {
        if (isLongPressing) {
          var controller =
              photoViewControllers[_controllerKeyForPage(reader.page)];
          Offset value = event.delta;
          if (controller != null && isLongPressing) {
            controller.updateMultiple(position: controller.position + value);
          }
        }
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification is ScrollStartNotification &&
              notification.dragDetails != null) {
            _isUserDragging = true;
            _dragStartChapter = reader.chapter;
            _dragStartPage = reader.page;
          } else if (notification is ScrollEndNotification) {
            _isUserDragging = false;
            reader.flushPendingSpreadSplitRecompute();
          }
          return false;
        },
        child: _wrapReaderAnimatedBackground(
          context,
          reader,
          PhotoViewGallery.builder(
            backgroundDecoration:
                reader.readerBackgroundMode == ReaderBackgroundMode.off
                ? BoxDecoration(color: context.colorScheme.surface)
                : const BoxDecoration(color: Colors.transparent),
            reverse: reader.mode == ReaderMode.galleryRightToLeft,
            scrollDirection: reader.mode == ReaderMode.galleryTopToBottom
                ? Axis.vertical
                : Axis.horizontal,
            itemCount: totalPages + 2,
            builder: (BuildContext context, int index) {
              if (index == 0 || index == totalPages + 1) {
                return PhotoViewGalleryPageOptions.customChild(
                  child: const SizedBox(),
                );
              } else if (isChapterCommentsPage(index)) {
                return PhotoViewGalleryPageOptions.customChild(
                  child: _buildChapterCommentsPage(),
                );
              } else {
                final screen = reader.getVisibleScreen(index);
                final physicalIndices = reader.getPhysicalIndicesForDisplayPage(
                  index,
                );
                final pageImages = physicalIndices
                    .map((physicalIndex) => reader.images![physicalIndex - 1])
                    .toList();

                final controllerKey = _controllerKeyForPage(index);
                final pageController = photoViewControllers[controllerKey] ??=
                    PhotoViewController();

                if (pageImages.isEmpty) {
                  return PhotoViewGalleryPageOptions.customChild(
                    child: const SizedBox(),
                  );
                }

                if (screen != null &&
                    screen.hasCrop &&
                    screen.fragments.length == 1) {
                  final fragment = screen.fragments.first;
                  final cropRect = fragment.cropRect!;
                  final rawSize = reader.spreadSplitController
                      .getCachedImageSize(fragment.rawImageIndex);
                  final viewportSize = MediaQuery.of(context).size;
                  final dpr = MediaQuery.devicePixelRatioOf(context);
                  final provider = reader.createLogicalImageProvider(
                    imageKey: pageImages[0],
                    rawImageIndex: fragment.rawImageIndex,
                    subPageIndex: fragment.subPageIndex,
                    cropRect: cropRect,
                    displayPage1Based: index,
                    enableResize: reader.mode.isContinuous,
                    targetWidth: reader.resolveTargetWidthForDisplay(
                      context,
                      screenImageCount: pageImages.length,
                    ),
                    targetBox: reader.resolveTargetBoxForDisplay(
                      context,
                      screenImageCount: pageImages.length,
                    ),
                  );
                  final meta = provider is LogicalPageImageProvider
                      ? _observeLogicalProviderMeta(provider)
                      : null;
                  final isEffectiveDithered = meta?.isDithered ?? false;
                  final hasMetaSize =
                      meta != null &&
                      meta.width > 0 &&
                      meta.height > 0 &&
                      dpr > 0;
                  final childSize = (isEffectiveDithered && hasMetaSize)
                      ? Size(meta.width / dpr, meta.height / dpr)
                      : (rawSize != null
                            ? Size(
                                rawSize.width * cropRect.width,
                                rawSize.height * cropRect.height,
                              )
                            : viewportSize);
                  final basePosition = _computeGalleryPixelAlignedBasePosition(
                    dpr: dpr,
                    naturalWidth: childSize.width,
                    naturalHeight: childSize.height,
                    enabled: isEffectiveDithered && hasMetaSize,
                    isPreScaledLogicalSize: true,
                  );
                  return PhotoViewGalleryPageOptions.customChild(
                    childSize: childSize,
                    basePosition: basePosition,
                    controller: pageController,
                    initialScale: PhotoViewComputedScale.contained,
                    minScale: PhotoViewComputedScale.contained * 1.0,
                    maxScale: PhotoViewComputedScale.covered * 10.0,
                    child: ComicImage(
                      key: ValueKey(controllerKey),
                      image: provider,
                      width: childSize.width,
                      height: childSize.height,
                      fit: BoxFit.contain,
                      filterQuality: isEffectiveDithered
                          ? FilterQuality.none
                          : FilterQuality.medium,
                      preferCrispDither: true,
                      rawIndex: fragment.rawImageIndex,
                      cropRect: cropRect,
                      diagContext: kVeneraOcrDiag
                          ? OcrDiagContext(
                              imagesPerPage: reader.imagesPerPage,
                              isSplit: screen.hasCrop,
                              pageImagesLength: pageImages.length,
                              photoScale: pageController.scale,
                              photoPositionX: pageController.position.dx,
                              photoPositionY: pageController.position.dy,
                              childWidth: childSize.width,
                              childHeight: childSize.height,
                              basePositionX: basePosition?.x,
                              basePositionY: basePosition?.y,
                              viewportWidth: viewportSize.width,
                              viewportHeight: viewportSize.height,
                            )
                          : null,
                      onInit: (state) => imageStates.add(state),
                      onDispose: (state) => imageStates.remove(state),
                    ),
                  );
                }

                if (reader.imagesPerPage == 1 || pageImages.length == 1) {
                  final provider = reader.createLogicalImageProvider(
                    imageKey: pageImages[0],
                    rawImageIndex: physicalIndices.first - 1,
                    subPageIndex:
                        screen?.fragments.firstOrNull?.subPageIndex ?? 0,
                    cropRect: screen?.fragments.firstOrNull?.cropRect,
                    displayPage1Based: index,
                    enableResize: reader.mode.isContinuous,
                    targetWidth: reader.resolveTargetWidthForDisplay(
                      context,
                      screenImageCount: pageImages.length,
                    ),
                    targetBox: reader.resolveTargetBoxForDisplay(
                      context,
                      screenImageCount: pageImages.length,
                    ),
                  );
                  final isCoveredSingle = pageImages.length == 1;
                  final meta =
                      (isCoveredSingle && provider is LogicalPageImageProvider)
                      ? _observeLogicalProviderMeta(provider)
                      : null;
                  final isEffectiveDithered =
                      isCoveredSingle && (meta?.isDithered ?? false);
                  final dpr = MediaQuery.devicePixelRatioOf(context);
                  final basePosition = _computeGalleryPixelAlignedBasePosition(
                    dpr: dpr,
                    naturalWidth: (meta?.width ?? 0).toDouble(),
                    naturalHeight: (meta?.height ?? 0).toDouble(),
                    enabled:
                        isEffectiveDithered &&
                        meta != null &&
                        meta.width > 0 &&
                        meta.height > 0,
                    isPreScaledLogicalSize: false,
                  );
                  final ocrOverlayMode =
                      appdata.settings.getReaderSetting(
                            reader.cid,
                            reader.type.sourceKey,
                            'ocrOverlayMode',
                          )
                          is num
                      ? (appdata.settings.getReaderSetting(
                                  reader.cid,
                                  reader.type.sourceKey,
                                  'ocrOverlayMode',
                                )
                                as num)
                            .toInt()
                      : 0;
                  final translationOverlayEnabled =
                      readTranslationOverlayEnabled(
                        reader.cid,
                        reader.type.sourceKey,
                      );
                  if (ocrOverlayMode == 0 && !translationOverlayEnabled) {
                    return PhotoViewGalleryPageOptions(
                      filterQuality: isEffectiveDithered
                          ? FilterQuality.none
                          : FilterQuality.medium,
                      basePosition: basePosition,
                      controller: pageController,
                      imageProvider: provider,
                      fit: BoxFit.contain,
                      errorBuilder: (_, error, s, retry) {
                        return NetworkError(
                          message: error.toString(),
                          retry: retry,
                        );
                      },
                    );
                  }
                  return PhotoViewGalleryPageOptions.customChild(
                    basePosition: basePosition,
                    controller: pageController,
                    childSize: MediaQuery.of(context).size,
                    initialScale: PhotoViewComputedScale.contained,
                    minScale: PhotoViewComputedScale.contained * 1.0,
                    maxScale: PhotoViewComputedScale.covered * 10.0,
                    child: ComicImage(
                      key: ValueKey(controllerKey),
                      image: provider,
                      fit: BoxFit.contain,
                      filterQuality: isEffectiveDithered
                          ? FilterQuality.none
                          : FilterQuality.medium,
                      preferCrispDither: true,
                      rawIndex: physicalIndices.first - 1,
                      cropRect: screen?.fragments.firstOrNull?.cropRect,
                      diagContext: kVeneraOcrDiag
                          ? OcrDiagContext(
                              imagesPerPage: reader.imagesPerPage,
                              isSplit: screen?.hasCrop ?? false,
                              pageImagesLength: pageImages.length,
                              photoScale: pageController.scale,
                              photoPositionX: pageController.position.dx,
                              photoPositionY: pageController.position.dy,
                              childWidth: MediaQuery.of(context).size.width,
                              childHeight: MediaQuery.of(context).size.height,
                              basePositionX: basePosition?.x,
                              basePositionY: basePosition?.y,
                              viewportWidth: MediaQuery.of(context).size.width,
                              viewportHeight: MediaQuery.of(
                                context,
                              ).size.height,
                            )
                          : null,
                      onInit: (state) => imageStates.add(state),
                      onDispose: (state) => imageStates.remove(state),
                    ),
                  );
                }

                final viewportSize = MediaQuery.of(context).size;
                return PhotoViewGalleryPageOptions.customChild(
                  childSize: viewportSize,
                  controller: pageController,
                  minScale: PhotoViewComputedScale.contained * 1.0,
                  maxScale: PhotoViewComputedScale.covered * 10.0,
                  child: buildPageImages(
                    pageImages,
                    physicalIndices,
                    displayPage1Based: index,
                  ),
                );
              }
            },
            pageController: controller,
            loadingBuilder: (context, event) {
              return PhotoView.customChild(
                childSize: MediaQuery.of(context).size,
                initialScale: PhotoViewComputedScale.contained,
                minScale: PhotoViewComputedScale.contained * 1.0,
                maxScale: PhotoViewComputedScale.covered * 10.0,
                backgroundDecoration:
                    reader.readerBackgroundMode == ReaderBackgroundMode.off
                    ? BoxDecoration(color: context.colorScheme.surface)
                    : const BoxDecoration(color: Colors.transparent),
                child: Center(
                  child: SizedBox(
                    width: 20.0,
                    height: 20.0,
                    child: CircularProgressIndicator(
                      backgroundColor: context.colorScheme.surfaceContainerHigh,
                      value: event == null || event.expectedTotalBytes == null
                          ? null
                          : event.cumulativeBytesLoaded /
                                event.expectedTotalBytes!,
                    ),
                  ),
                ),
              );
            },
            onPageChanged: (i) {
              if (i == 0) {
                final oldChap = reader.chapter;
                if (reader.isFirstChapterOfGroup ||
                    !reader.toPrevChapter(toLastPage: true)) {
                  controller.jumpToPage(1);
                } else if (_isUserDragging && reader.chapter != oldChap) {
                  reader.unlockHistorySync();
                }
              } else if (i == totalPages + 1) {
                final oldChap = reader.chapter;
                if (reader.isLastChapterOfGroup || !reader.toNextChapter()) {
                  // Overswipe at the comic end counts toward the shared
                  // triple-next exit (no-op when a next chapter exists).
                  reader.handleUserNextAttemptAtEnd();
                  controller.jumpToPage(totalPages);
                } else if (_isUserDragging && reader.chapter != oldChap) {
                  reader.unlockHistorySync();
                }
              } else {
                if (_isUserDragging &&
                    (reader.chapter != _dragStartChapter ||
                        i != _dragStartPage)) {
                  reader.unlockHistorySync();
                }
                reader.setPage(i);
                context.readerScaffold.update();
                // Auto close toolbar when entering chapter comments page
                if (isChapterCommentsPage(i) && context.readerScaffold.isOpen) {
                  context.readerScaffold.openOrClose();
                }
              }
              // Defer disposing stale controllers until after PageView finishes its transition.
              _scheduleControllerCleanup();
            },
          ),
        ),
      ),
    );
  }

  Widget buildPageImages(
    List<String> images,
    List<int> physicalIndices, {
    int? displayPage1Based,
  }) {
    if (images.isEmpty) {
      return const SizedBox();
    }

    Axis axis = (reader.mode == ReaderMode.galleryTopToBottom)
        ? Axis.vertical
        : Axis.horizontal;

    bool reverse = reader.mode == ReaderMode.galleryRightToLeft;
    if (reverse) {
      final reversedImages = images.reversed.toList();
      final reversedIndices = physicalIndices.reversed.toList();
      images = reversedImages;
      physicalIndices = reversedIndices;
    }

    List<Widget> imageWidgets;

    if (images.length == 2) {
      imageWidgets = [
        Expanded(
          child: ComicImage(
            width: double.infinity,
            height: double.infinity,
            image: reader.createLogicalImageProvider(
              imageKey: images[0],
              rawImageIndex: physicalIndices[0] - 1,
              displayPage1Based: displayPage1Based,
              enableResize: reader.mode.isContinuous,
            ),
            fit: BoxFit.contain,
            alignment: axis == Axis.vertical
                ? Alignment.bottomCenter
                : Alignment.centerRight,
            rawIndex: physicalIndices[0] - 1,
            diagContext: kVeneraOcrDiag
                ? OcrDiagContext(
                    imagesPerPage: reader.imagesPerPage,
                    isSplit: false,
                    pageImagesLength: images.length,
                    viewportWidth: MediaQuery.of(context).size.width,
                    viewportHeight: MediaQuery.of(context).size.height,
                  )
                : null,
            onInit: (state) => imageStates.add(state),
            onDispose: (state) => imageStates.remove(state),
          ),
        ),
        Expanded(
          child: ComicImage(
            width: double.infinity,
            height: double.infinity,
            image: reader.createLogicalImageProvider(
              imageKey: images[1],
              rawImageIndex: physicalIndices[1] - 1,
              displayPage1Based: displayPage1Based,
              enableResize: reader.mode.isContinuous,
            ),
            fit: BoxFit.contain,
            alignment: axis == Axis.vertical
                ? Alignment.topCenter
                : Alignment.centerLeft,
            rawIndex: physicalIndices[1] - 1,
            diagContext: kVeneraOcrDiag
                ? OcrDiagContext(
                    imagesPerPage: reader.imagesPerPage,
                    isSplit: false,
                    pageImagesLength: images.length,
                    viewportWidth: MediaQuery.of(context).size.width,
                    viewportHeight: MediaQuery.of(context).size.height,
                  )
                : null,
            onInit: (state) => imageStates.add(state),
            onDispose: (state) => imageStates.remove(state),
          ),
        ),
      ];
    } else {
      imageWidgets = List.generate(images.length, (index) {
        return Expanded(
          child: ComicImage(
            image: reader.createLogicalImageProvider(
              imageKey: images[index],
              rawImageIndex: physicalIndices[index] - 1,
              displayPage1Based: displayPage1Based,
              enableResize: reader.mode.isContinuous,
            ),
            fit: BoxFit.contain,
            rawIndex: physicalIndices[index] - 1,
            diagContext: kVeneraOcrDiag
                ? OcrDiagContext(
                    imagesPerPage: reader.imagesPerPage,
                    isSplit: false,
                    pageImagesLength: images.length,
                    viewportWidth: MediaQuery.of(context).size.width,
                    viewportHeight: MediaQuery.of(context).size.height,
                  )
                : null,
            onInit: (state) => imageStates.add(state),
            onDispose: (state) => imageStates.remove(state),
          ),
        );
      });
    }

    return axis == Axis.vertical
        ? Column(children: imageWidgets)
        : Row(children: imageWidgets);
  }

  @override
  Future<void> animateToPage(int page) {
    if (!controller.hasClients) {
      return Future.value();
    }
    final currentPage = controller.page;
    if (currentPage != null && (page - currentPage.round()).abs() > 1) {
      controller.jumpToPage(page > currentPage ? page - 1 : page + 1);
    }
    return controller.animateToPage(
      page,
      duration: const Duration(milliseconds: 200),
      curve: Curves.ease,
    );
  }

  @override
  void toPage(int page) {
    if (!controller.hasClients) {
      return;
    }
    controller.jumpToPage(page);
  }

  @override
  void syncViewportToPage(int page) {
    if (!controller.hasClients) {
      return;
    }
    final safePage = page.clamp(1, totalPages);
    final currentPage = controller.page?.round() ?? controller.initialPage;
    if (currentPage != safePage) {
      controller.jumpToPage(safePage);
    }
  }

  @override
  void prepareForScreenRelayout() {}

  @override
  void syncViewportAfterRelayout(int page) {
    final safePage = page.clamp(1, totalPages);
    syncViewportToPage(safePage);
    _scheduleControllerCleanup();
  }

  @override
  void handleDoubleTap(Offset location) {
    if (appdata.settings.getEffectiveReaderSetting(
          reader.cid,
          reader.type.sourceKey,
          'quickCollectImage',
        ) ==
        'DoubleTap') {
      context.readerScaffold.addImageFavorite();
      return;
    }
    var controller = photoViewControllers[_controllerKeyForPage(reader.page)];
    controller?.onDoubleClick?.call();
  }

  @override
  void handleLongPressDown(Offset location) {
    if (appdata.settings.getEffectiveReaderSetting(
              reader.cid,
              reader.type.sourceKey,
              'enableLongPressToZoom',
            ) !=
            true ||
        fingers != 1) {
      return;
    }
    var photoViewController =
        photoViewControllers[_controllerKeyForPage(reader.page)];
    if (photoViewController == null) return;
    double target = photoViewController.getInitialScale!.call()! * 1.75;
    var size = reader.size;
    Offset zoomPosition;
    if (appdata.settings.getEffectiveReaderSetting(
          reader.cid,
          reader.type.sourceKey,
          'longPressZoomPosition',
        ) !=
        'center') {
      zoomPosition = Offset(
        size.width / 2 - location.dx,
        size.height / 2 - location.dy,
      );
    } else {
      zoomPosition = Offset(0, 0);
    }
    photoViewController.animateScale?.call(target, zoomPosition);
    isLongPressing = true;
  }

  @override
  void handleLongPressUp(Offset location) {
    if (appdata.settings.getEffectiveReaderSetting(
              reader.cid,
              reader.type.sourceKey,
              'enableLongPressToZoom',
            ) !=
            true ||
        !isLongPressing) {
      return;
    }
    var photoViewController =
        photoViewControllers[_controllerKeyForPage(reader.page)];
    if (photoViewController == null) {
      isLongPressing = false;
      return;
    }
    double target = photoViewController.getInitialScale!.call()!;
    photoViewController.animateScale?.call(target);
    isLongPressing = false;
  }

  Timer? keyRepeatTimer;

  @override
  void handleKeyEvent(KeyEvent event) {
    bool? forward;
    if (reader.mode == ReaderMode.galleryLeftToRight &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      forward = true;
    } else if (reader.mode == ReaderMode.galleryRightToLeft &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      forward = true;
    } else if (reader.mode == ReaderMode.galleryTopToBottom &&
        event.logicalKey == LogicalKeyboardKey.arrowDown) {
      forward = true;
    } else if (reader.mode == ReaderMode.galleryTopToBottom &&
        event.logicalKey == LogicalKeyboardKey.arrowUp) {
      forward = false;
    } else if (reader.mode == ReaderMode.galleryLeftToRight &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      forward = false;
    } else if (reader.mode == ReaderMode.galleryRightToLeft &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      forward = false;
    }
    if (event is KeyDownEvent) {
      if (keyRepeatTimer != null) {
        keyRepeatTimer!.cancel();
        keyRepeatTimer = null;
      }
      if (forward == true) {
        reader.performUserNavigation(() => reader.toPage(reader.page + 1));
      } else if (forward == false) {
        reader.performUserNavigation(() => reader.toPage(reader.page - 1));
      }
    }
    if (event is KeyRepeatEvent && keyRepeatTimer == null) {
      keyRepeatTimer = Timer.periodic(
        reader.enablePageAnimation(reader.cid, reader.type)
            ? const Duration(milliseconds: 200)
            : const Duration(milliseconds: 50),
        (timer) {
          if (!mounted) {
            timer.cancel();
            return;
          } else if (forward == true) {
            reader.performUserNavigation(() => reader.toPage(reader.page + 1));
          } else if (forward == false) {
            reader.performUserNavigation(() => reader.toPage(reader.page - 1));
          }
        },
      );
    }
    if (event is KeyUpEvent && keyRepeatTimer != null) {
      keyRepeatTimer!.cancel();
      keyRepeatTimer = null;
    }
  }

  @override
  bool handleOnTap(Offset location) {
    return false;
  }

  @override
  Future<Uint8List?> getImageByOffset(Offset offset) async {
    var imageKey = getImageKeyByOffset(offset);
    if (imageKey == null) return null;
    if (imageKey.startsWith("file://")) {
      return await File(imageKey.substring(7)).readAsBytes();
    } else {
      return (await CacheManager().findCache(
        "$imageKey@${context.reader.type.sourceKey}@${context.reader.cid}@${context.reader.eid}",
      ))!.readAsBytes();
    }
  }

  @override
  String? getImageKeyByOffset(Offset offset) {
    var range = getCurrentPageImageRange();
    if (range == null) return null;

    var (startIndex, endIndex) = range;
    int actualImageCount = endIndex - startIndex;

    if (actualImageCount == 1) {
      return reader.images![startIndex];
    }

    for (var imageState in imageStates) {
      if ((imageState as _ComicImageState).containsPoint(offset)) {
        final imageKey = _extractImageKeyFromProvider(imageState.widget.image);
        if (imageKey == null) continue;
        int index = reader.images!.indexOf(imageKey);
        if (index >= startIndex && index < endIndex) {
          return imageKey;
        }
      }
    }

    return reader.images![startIndex];
  }
}

const Set<PointerDeviceKind> _kTouchLikeDeviceTypes = <PointerDeviceKind>{
  PointerDeviceKind.touch,
  PointerDeviceKind.mouse,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
  PointerDeviceKind.unknown,
};

const double _kChangeChapterOffset = 160;

int resolveContinuousListPage(
  int index,
  int currentChapterMaxPage,
  int nextChapterImageCount,
) {
  if (index <= 0) return 0;
  if (index <= currentChapterMaxPage) {
    return index.clamp(1, currentChapterMaxPage);
  }
  if (nextChapterImageCount <= 0) {
    return currentChapterMaxPage;
  }
  return (index - currentChapterMaxPage).clamp(1, nextChapterImageCount);
}

class _ContinuousMode extends StatefulWidget {
  const _ContinuousMode({super.key});

  @override
  State<_ContinuousMode> createState() => _ContinuousModeState();
}

class _ContinuousModeState extends State<_ContinuousMode>
    implements _ImageViewController {
  late _ReaderState reader;

  bool _isUserScrolling = false;
  int? _scrollStartChapter;
  int? _scrollStartPage;

  @override
  bool get isUserInteracting =>
      _isUserScrolling || _isMouseScrolling || fingers > 0;

  List<String>? _nextChapterImages;
  List<int> _nextChapterVisibleIndices = const [];
  bool _isLoadingNextChapter = false;

  int get _nextChapterImageCount => _nextChapterVisibleIndices.length;

  void _recomputeNextChapterVisibleIndices() {
    if (_nextChapterImages == null) {
      _nextChapterVisibleIndices = const [];
      return;
    }
    final skipFront = appdata.settings.getSkipFrontPages(
      reader.cid,
      reader.type.sourceKey,
    );
    final skipEnd = appdata.settings.getSkipEndPages(
      reader.cid,
      reader.type.sourceKey,
    );
    _nextChapterVisibleIndices = computeContinuousNextChapterVisibleIndices(
      totalImages: _nextChapterImages!.length,
      skipFront: skipFront,
      skipEnd: skipEnd,
    );
  }

  int get _totalContinuousItemCount =>
      reader.visibleScreenCount + _nextChapterImageCount + 2;

  var itemScrollController = ItemScrollController();
  var itemPositionsListener = ItemPositionsListener.create();
  var photoViewController = PhotoViewController();
  ScrollController? _scrollController;

  ScrollController get scrollController => _scrollController!;

  var isCTRLPressed = false;
  static var _isMouseScrolling = false;
  var fingers = 0;
  bool disableScroll = false;

  int get preCacheCount => reader.preloadImageCount;

  /// Whether the user was scrolling the page.
  /// The gesture detector has a delay to detect tap event.
  /// To handle the tap event, we need to know if the user was scrolling before the delay.
  bool delayedIsScrolling = false;

  var imageStates = <State<ComicImage>>{};

  void delayedSetIsScrolling(bool value) {
    Future.delayed(
      const Duration(milliseconds: 300),
      () => delayedIsScrolling = value,
    );
  }

  bool prepareToPrevChapter = false;
  bool prepareToNextChapter = false;
  bool jumpToNextChapter = false;
  bool jumpToPrevChapter = false;

  bool isZoomedIn = false;
  bool isLongPressing = false;

  void _handleOcrOverlayModeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    reader = context.reader;
    reader._imageViewController = this;
    itemPositionsListener.itemPositions.addListener(onPositionChanged);
    _recomputeNextChapterVisibleIndices();
    reader.schedulePreload();
    ocrOverlayChangedNotifier.addListener(_handleOcrOverlayModeChanged);
    super.initState();
  }

  @override
  void dispose() {
    ocrOverlayChangedNotifier.removeListener(_handleOcrOverlayModeChanged);
    itemPositionsListener.itemPositions.removeListener(onPositionChanged);
    super.dispose();
  }

  Future<void> _loadNextChapterIfNeeded() async {
    if (!mounted ||
        reader.chapter >= reader.maxChapter ||
        _nextChapterImages != null ||
        _isLoadingNextChapter) {
      return;
    }
    final positions = itemPositionsListener.itemPositions.value;
    if (positions.isEmpty) {
      return;
    }
    final currentPage = positions.first.index.clamp(
      1,
      reader.visibleScreenCount > 0 ? reader.visibleScreenCount : 1,
    );
    if (currentPage < reader.visibleScreenCount - 2) {
      return;
    }

    _isLoadingNextChapter = true;
    try {
      final nextChapter = reader.chapter + 1;
      final chapterId = reader.widget.chapters?.ids.elementAtOrNull(
        nextChapter - 1,
      );
      final isOnlineBranch =
          reader.type != ComicType.local &&
          !reader._preloadController.isChapterDownloadedSafely(nextChapter);
      final res = await reader.loadChapterImages(nextChapter);
      if (res.error) {
        throw Exception(res.errorMessage);
      }
      final images = res.data;
      if (!mounted || images.isEmpty) {
        return;
      }
      if (reader.chapter + 1 != nextChapter) {
        return;
      }
      _nextChapterImages = images;
      _recomputeNextChapterVisibleIndices();

      if (isOnlineBranch) {
        try {
          final sk = reader.type.comicSource?.key;
          final cid = reader.cid;
          final chapters = reader.widget.chapters;
          final String? targetEid;
          if (chapters != null) {
            targetEid = (chapterId != null && chapterId.isNotEmpty)
                ? chapterId
                : null;
          } else {
            targetEid = '0';
          }
          if (sk != null &&
              sk.isNotEmpty &&
              cid.isNotEmpty &&
              targetEid != null) {
            final rawTitle =
                chapters?[targetEid] ??
                chapters?.titles.elementAtOrNull(nextChapter - 1);
            final trimmed = rawTitle?.trim();
            final cleanTitle = (trimmed != null && trimmed.isNotEmpty)
                ? trimmed
                : null;
            CacheManager().recordChapterMetadata(
              sourceKey: sk,
              comicId: cid,
              chapterEid: targetEid,
              chapterTitle: cleanTitle,
              comicTitle: reader.widget.name,
              totalPages: images.length,
            );
          }
        } catch (_) {}
      }
      if (mounted) {
        setState(() {});
      }
      reader.schedulePreload();
    } catch (_) {
      if (mounted) {
        setState(() {
          _nextChapterImages = null;
          _nextChapterVisibleIndices = const [];
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingNextChapter = false;
        });
      }
    }
  }

  void onPositionChanged() {
    final positions = itemPositionsListener.itemPositions.value;
    if (positions.isEmpty) {
      return;
    }
    if (reader.readerBackgroundMode != ReaderBackgroundMode.off) {
      final centeredIndex = resolveCenteredContinuousItemIndex(
        positions.map(
          (p) => ReaderViewportItemPosition(
            index: p.index,
            itemLeadingEdge: p.itemLeadingEdge,
            itemTrailingEdge: p.itemTrailingEdge,
          ),
        ),
        reader.visibleScreenCount,
      );
      reader.onContinuousViewportItemsChanged(centeredIndex);
    }
    var page = positions.first.index;
    if (page > reader.visibleScreenCount) {
      reader.onContinuousViewportPositionsChanged();
      _loadNextChapterIfNeeded();
      return;
    }
    page = page.clamp(
      1,
      reader.visibleScreenCount > 0 ? reader.visibleScreenCount : 1,
    );
    if (page != reader.page) {
      if ((_isUserScrolling || _isMouseScrolling) &&
          (reader.chapter != _scrollStartChapter || page != _scrollStartPage)) {
        reader.unlockHistorySync();
      }
      reader.setPage(page);
      context.readerScaffold.update();
    } else {
      reader.schedulePreload();
    }
    reader.onContinuousViewportPositionsChanged();
    _loadNextChapterIfNeeded();
  }

  double? _futurePosition;

  void smoothTo(double offset) {
    if (HardwareKeyboard.instance.isShiftPressed) {
      return;
    }
    var currentLocation = scrollController.position.pixels;
    var old = _futurePosition;
    _futurePosition ??= currentLocation;
    double k = (_futurePosition! - currentLocation).abs() / 1600 + 1;
    final customSpeed = appdata.settings.getReaderSetting(
      context.reader.cid,
      context.reader.type.sourceKey,
      "readerScrollSpeed",
    );
    if (customSpeed is num) {
      k *= customSpeed;
    }
    _futurePosition = _futurePosition! + offset * k;
    var beforeOffset = (_futurePosition! - currentLocation).abs();
    _futurePosition = _futurePosition!.clamp(
      scrollController.position.minScrollExtent,
      scrollController.position.maxScrollExtent,
    );
    var afterOffset = (_futurePosition! - currentLocation).abs();
    if (_futurePosition == old) return;
    var target = _futurePosition!;
    var duration = const Duration(milliseconds: 160);
    if (afterOffset < beforeOffset) {
      duration = duration * (afterOffset / beforeOffset);
      if (duration < Duration(milliseconds: 10)) {
        duration = Duration(milliseconds: 10);
      }
    }
    scrollController
        .animateTo(_futurePosition!, duration: duration, curve: Curves.linear)
        .then((_) {
          var current = scrollController.position.pixels;
          if (current == target && current == _futurePosition) {
            _futurePosition = null;
          }
        });
  }

  void onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      if (!_isMouseScrolling) {
        setState(() {
          _isMouseScrolling = true;
        });
      }
      if (isCTRLPressed) {
        return;
      }
      smoothTo(event.scrollDelta.dy);
    }
  }

  void onScroll() {
    if (!reader.continuousChapterTransitionEnabled) {
      if (prepareToPrevChapter ||
          prepareToNextChapter ||
          jumpToPrevChapter ||
          jumpToNextChapter) {
        setState(() {
          prepareToPrevChapter = false;
          prepareToNextChapter = false;
          jumpToPrevChapter = false;
          jumpToNextChapter = false;
        });
        context.readerScaffold.setFloatingButton(0);
      }
      return;
    }
    if (prepareToPrevChapter) {
      jumpToNextChapter = false;
      jumpToPrevChapter =
          scrollController.offset <
          scrollController.position.minScrollExtent - _kChangeChapterOffset;
    } else if (prepareToNextChapter) {
      jumpToNextChapter =
          scrollController.offset >
          scrollController.position.maxScrollExtent + _kChangeChapterOffset;
      jumpToPrevChapter = false;
    }
  }

  bool onScaleUpdate([double? scale]) {
    if (prepareToNextChapter || prepareToPrevChapter) {
      setState(() {
        prepareToPrevChapter = false;
        prepareToNextChapter = false;
      });
      context.readerScaffold.setFloatingButton(0);
    }
    var isZoomedIn = (scale ?? photoViewController.scale) != 1.0;
    if (isZoomedIn != this.isZoomedIn) {
      setState(() {
        this.isZoomedIn = isZoomedIn;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (_nextChapterImages != null) {
      _recomputeNextChapterVisibleIndices();
    }
    Widget widget = ScrollablePositionedList.builder(
      initialScrollIndex: reader.page,
      itemScrollController: itemScrollController,
      itemPositionsListener: itemPositionsListener,
      scrollControllerCallback: (scrollController) {
        if (_scrollController != null) {
          _scrollController!.removeListener(onScroll);
        }
        _scrollController = scrollController;
        _scrollController!.addListener(onScroll);
      },
      itemCount: _totalContinuousItemCount,
      addSemanticIndexes: false,
      scrollDirection: reader.mode == ReaderMode.continuousTopToBottom
          ? Axis.vertical
          : Axis.horizontal,
      reverse: reader.mode == ReaderMode.continuousRightToLeft,
      physics: isCTRLPressed || _isMouseScrolling || disableScroll
          ? const NeverScrollableScrollPhysics()
          : isZoomedIn
          ? const ClampingScrollPhysics()
          : const ClampingScrollPhysics(),
      itemBuilder: (context, index) {
        if (index == 0 || index == _totalContinuousItemCount - 1) {
          return const SizedBox();
        }
        double? width, height;
        if (reader.mode == ReaderMode.continuousLeftToRight ||
            reader.mode == ReaderMode.continuousRightToLeft) {
          height = double.infinity;
        } else {
          width = double.infinity;
        }

        final localPage = resolveContinuousListPage(
          index,
          reader.visibleScreenCount,
          _nextChapterImageCount,
        );
        ImageProvider image;
        Rect? cropRect;
        String itemKeyStr;
        late int rawIdx0Based;
        if (index <= reader.visibleScreenCount) {
          final screen = reader.getVisibleScreen(index);
          final fragment = screen?.fragments.firstOrNull;
          rawIdx0Based = fragment?.rawImageIndex ?? (index - 1);
          cropRect = fragment?.cropRect;
          itemKeyStr =
              '${reader.chapter}_${rawIdx0Based}_${fragment?.subPageIndex ?? 0}_${cropRect != null ? 1 : 0}';
          image = reader.createLogicalImageProvider(
            imageKey: reader.images![rawIdx0Based],
            rawImageIndex: rawIdx0Based,
            subPageIndex: fragment?.subPageIndex ?? 0,
            cropRect: cropRect,
            displayPage1Based: index,
            enableResize: true,
            targetWidth: reader.resolveTargetWidthForDisplay(
              context,
              screenImageCount: screen?.fragments.length ?? 1,
            ),
            targetBox: reader.resolveTargetBoxForDisplay(
              context,
              screenImageCount: screen?.fragments.length ?? 1,
            ),
          );
        } else {
          if (_nextChapterVisibleIndices.isEmpty ||
              localPage < 1 ||
              localPage > _nextChapterVisibleIndices.length) {
            return const SizedBox();
          }
          rawIdx0Based = _nextChapterVisibleIndices[localPage - 1];
          final nextChapterId = reader.widget.chapters?.ids.elementAtOrNull(
            reader.chapter,
          );
          final imageKey = _nextChapterImages![rawIdx0Based];
          itemKeyStr = 'next_${reader.chapter}_$rawIdx0Based';
          image = reader.createLogicalImageProvider(
            imageKey: imageKey,
            rawImageIndex: rawIdx0Based,
            enableResize: true,
            chapterOverride: reader.chapter + 1,
            eidOverride: nextChapterId ?? '0',
            priorityOverride: LogicalPagePriority.preload,
          );
        }

        return ColoredBox(
          color: reader.readerBackgroundMode == ReaderBackgroundMode.off
              ? context.colorScheme.surface
              : Colors.transparent,
          child: ComicImage(
            key: ValueKey(itemKeyStr),
            filterQuality: FilterQuality.medium,
            preferCrispDither:
                index <= reader.visibleScreenCount &&
                reader.mode == ReaderMode.continuousTopToBottom,
            image: image,
            rawIndex: rawIdx0Based,
            width: width,
            height: height,
            fit: BoxFit.contain,
            cropRect: cropRect,
            diagContext: kVeneraOcrDiag
                ? OcrDiagContext(
                    imagesPerPage: reader.imagesPerPage,
                    isSplit: cropRect != null,
                    viewportWidth: MediaQuery.of(context).size.width,
                    viewportHeight: MediaQuery.of(context).size.height,
                  )
                : null,
            onInit: (state) => imageStates.add(state),
            onDispose: (state) => imageStates.remove(state),
          ),
        );
      },
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        scrollbars: false,
        dragDevices: _kTouchLikeDeviceTypes,
      ),
    );

    widget = Stack(
      children: [
        Positioned.fill(child: buildBackground(context)),
        Positioned.fill(child: widget),
      ],
    );

    widget = Listener(
      onPointerDown: (event) {
        fingers++;
        if (fingers > 1 && !disableScroll) {
          setState(() {
            disableScroll = true;
          });
        }
        _futurePosition = null;
        if (_isMouseScrolling) {
          setState(() {
            _isMouseScrolling = false;
          });
        }
      },
      onPointerUp: (event) {
        fingers--;
        if (fingers <= 1 && disableScroll) {
          setState(() {
            disableScroll = false;
          });
        }
        if (fingers == 0) {
          if (!reader.continuousChapterTransitionEnabled) {
            prepareToPrevChapter = false;
            prepareToNextChapter = false;
            jumpToPrevChapter = false;
            jumpToNextChapter = false;
            context.readerScaffold.setFloatingButton(0);
            return;
          }
          if (jumpToPrevChapter) {
            prepareToPrevChapter = false;
            prepareToNextChapter = false;
            jumpToPrevChapter = false;
            jumpToNextChapter = false;
            context.readerScaffold.setFloatingButton(0);
            reader.performUserNavigation(() => reader.toPrevPage());
          } else if (jumpToNextChapter) {
            prepareToPrevChapter = false;
            prepareToNextChapter = false;
            jumpToPrevChapter = false;
            jumpToNextChapter = false;
            context.readerScaffold.setFloatingButton(0);
            reader.performUserNavigation(() => reader.toNextPage());
          }
          reader.flushPendingSpreadSplitRecompute();
        }
      },
      onPointerCancel: (event) {
        fingers--;
        if (fingers <= 1 && disableScroll) {
          setState(() {
            disableScroll = false;
          });
        }
        if (fingers == 0) {
          reader.flushPendingSpreadSplitRecompute();
        }
      },
      onPointerPanZoomUpdate: (event) {
        if (event.scale == 1.0) {
          smoothTo(0 - event.panDelta.dy);
        }
      },
      onPointerMove: (event) {
        Offset value = event.delta;
        if (photoViewController.scale == 1 || fingers != 1) {
          return;
        }
        Offset offset;
        var sp = scrollController.position;
        if (sp.pixels <= sp.minScrollExtent ||
            sp.pixels >= sp.maxScrollExtent) {
          offset = Offset(value.dx, value.dy);
        } else {
          if (reader.mode == ReaderMode.continuousTopToBottom) {
            offset = Offset(value.dx, 0);
          } else {
            offset = Offset(0, value.dy);
          }
        }
        if (isLongPressing) {
          offset += value;
        }
        photoViewController.updateMultiple(
          position: photoViewController.position + offset,
        );
      },
      onPointerSignal: onPointerSignal,
      child: widget,
    );

    widget = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollStartNotification) {
          if (notification.dragDetails != null) {
            _isUserScrolling = true;
            _scrollStartChapter = reader.chapter;
            _scrollStartPage = reader.page;
          }
          delayedSetIsScrolling(true);
        } else if (notification is ScrollEndNotification) {
          _isUserScrolling = false;
          delayedSetIsScrolling(false);
          reader.flushPendingSpreadSplitRecompute();
        } else if (notification is UserScrollNotification) {
          if (notification.direction != ScrollDirection.idle) {
            _isUserScrolling = true;
            _scrollStartChapter ??= reader.chapter;
            _scrollStartPage ??= reader.page;
          } else {
            _isUserScrolling = false;
            _scrollStartChapter = null;
            _scrollStartPage = null;
            reader.flushPendingSpreadSplitRecompute();
          }
        }

        var scale = photoViewController.scale ?? 1.0;

        if (notification is ScrollUpdateNotification &&
            (scale - 1).abs() < 0.05) {
          if (!reader.continuousChapterTransitionEnabled) {
            context.readerScaffold.setFloatingButton(0);
            return true;
          }
          if (!scrollController.hasClients) return false;
          if (scrollController.position.pixels <=
                  scrollController.position.minScrollExtent &&
              !reader.isFirstChapterOfGroup) {
            if (!prepareToPrevChapter) {
              jumpToPrevChapter = false;
              jumpToNextChapter = false;
              context.readerScaffold.setFloatingButton(-1);
              setState(() {
                prepareToPrevChapter = true;
              });
            }
          } else if (scrollController.position.pixels >=
                  scrollController.position.maxScrollExtent &&
              !reader.isLastChapterOfGroup) {
            if (!prepareToNextChapter) {
              jumpToPrevChapter = false;
              jumpToNextChapter = false;
              context.readerScaffold.setFloatingButton(1);
              setState(() {
                prepareToNextChapter = true;
              });
            }
          } else {
            context.readerScaffold.setFloatingButton(0);
            if (prepareToPrevChapter || prepareToNextChapter) {
              jumpToPrevChapter = false;
              jumpToNextChapter = false;
              setState(() {
                prepareToPrevChapter = false;
                prepareToNextChapter = false;
              });
            }
          }
        }

        return true;
      },
      child: widget,
    );
    var width = reader.size.width;
    var height = reader.size.height;
    if (appdata.settings.getEffectiveReaderSetting(
              reader.cid,
              reader.type.sourceKey,
              'limitImageWidth',
            ) ==
            true &&
        width / height > 0.7 &&
        reader.mode == ReaderMode.continuousTopToBottom) {
      width = height * 0.7;
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    Alignment? continuousBasePosition;
    if (reader.mode == ReaderMode.continuousTopToBottom &&
        reader.hasActiveDitherOrHalftone &&
        dpr > 0) {
      width = (width * dpr).round() / dpr;
      final ro = reader.context.findRenderObject();
      final origin = (ro is RenderBox && ro.hasSize)
          ? ro.localToGlobal(Offset.zero)
          : Offset.zero;
      final factors = computePixelAlignedCenterFactors(
        outerOriginPhysicalX: origin.dx * dpr,
        outerOriginPhysicalY: origin.dy * dpr,
        outerPhysicalWidth: reader.size.width * dpr,
        outerPhysicalHeight: reader.size.height * dpr,
        childPhysicalWidth: width * dpr,
        childPhysicalHeight: height * dpr,
      );
      continuousBasePosition = Alignment(factors.x, factors.y);
    }

    return _wrapReaderAnimatedBackground(
      context,
      reader,
      PhotoView.customChild(
        backgroundDecoration:
            reader.readerBackgroundMode == ReaderBackgroundMode.off
            ? BoxDecoration(color: context.colorScheme.surface)
            : const BoxDecoration(color: Colors.transparent),
        childSize: Size(width, height),
        basePosition: continuousBasePosition,
        minScale: 1.0,
        maxScale: 2.5,
        strictScale: true,
        controller: photoViewController,
        onScaleUpdate: onScaleUpdate,
        child: SizedBox(width: width, height: height, child: widget),
      ),
    );
  }

  Widget buildBackground(BuildContext context) {
    return Column(
      children: [
        SizedBox(height: context.padding.top + 16),
        if (prepareToPrevChapter)
          _SwipeChangeChapterProgress(
            controller: scrollController,
            isPrev: true,
          ),
        const Spacer(),
        if (prepareToNextChapter)
          _SwipeChangeChapterProgress(
            controller: scrollController,
            isPrev: false,
          ),
        SizedBox(height: 36),
      ],
    );
  }

  @override
  Future<void> animateToPage(int page) {
    return itemScrollController.scrollTo(
      index: page,
      duration: const Duration(milliseconds: 200),
      curve: Curves.ease,
    );
  }

  @override
  void handleDoubleTap(Offset location) {
    if (appdata.settings.getEffectiveReaderSetting(
          reader.cid,
          reader.type.sourceKey,
          'quickCollectImage',
        ) ==
        'DoubleTap') {
      context.readerScaffold.addImageFavorite();
      return;
    }
    double target;
    if (photoViewController.scale !=
        photoViewController.getInitialScale?.call()) {
      target = photoViewController.getInitialScale!.call()!;
    } else {
      target = photoViewController.getInitialScale!.call()! * 1.75;
    }
    var size = MediaQuery.of(context).size;
    photoViewController.animateScale?.call(
      target,
      Offset(size.width / 2 - location.dx, size.height / 2 - location.dy),
    );
    onScaleUpdate(target);
  }

  @override
  void handleLongPressDown(Offset location) {
    if (appdata.settings.getEffectiveReaderSetting(
              reader.cid,
              reader.type.sourceKey,
              'enableLongPressToZoom',
            ) !=
            true ||
        delayedIsScrolling) {
      return;
    }
    double target = photoViewController.getInitialScale!.call()! * 1.75;
    var size = reader.size;
    Offset zoomPosition;
    if (appdata.settings.getEffectiveReaderSetting(
          reader.cid,
          reader.type.sourceKey,
          'longPressZoomPosition',
        ) !=
        'center') {
      zoomPosition = Offset(
        size.width / 2 - location.dx,
        size.height / 2 - location.dy,
      );
    } else {
      zoomPosition = Offset(0, 0);
    }
    photoViewController.animateScale?.call(target, zoomPosition);
    onScaleUpdate(target);
    isLongPressing = true;
  }

  @override
  void handleLongPressUp(Offset location) {
    if (appdata.settings.getEffectiveReaderSetting(
          reader.cid,
          reader.type.sourceKey,
          'enableLongPressToZoom',
        ) !=
        true) {
      return;
    }
    double target = photoViewController.getInitialScale!.call()!;
    photoViewController.animateScale?.call(target);
    onScaleUpdate(target);
    isLongPressing = false;
  }

  @override
  void toPage(int page) {
    if (!itemScrollController.isAttached) {
      return;
    }
    itemScrollController.jumpTo(index: page);
    _futurePosition = null;
  }

  ({int rawImageIndex, int subPageIndex, double leadingEdge})?
  _pendingScrollAnchor;

  @override
  void prepareForScreenRelayout() {
    _pendingScrollAnchor = null;
    final positions = itemPositionsListener.itemPositions.value;
    if (positions.isEmpty || reader.visibleScreenCount <= 0) {
      return;
    }
    final inChapter =
        positions
            .where((p) => p.index >= 1 && p.index <= reader.visibleScreenCount)
            .toList()
          ..sort((a, b) => a.index.compareTo(b.index));
    if (inChapter.isEmpty) {
      return;
    }
    // Prefer an item whose leadingEdge is in [0.0, 1.0] so ItemScrollController.jumpTo
    // can anchor directly without negative alignment.
    ItemPosition chosen = inChapter.first;
    for (final pos in inChapter) {
      if (pos.itemLeadingEdge >= 0.0 && pos.itemLeadingEdge <= 1.0) {
        chosen = pos;
        break;
      }
    }
    final screen = reader.getVisibleScreen(chosen.index);
    final fragment = screen?.fragments.firstOrNull;
    if (fragment != null) {
      _pendingScrollAnchor = (
        rawImageIndex: fragment.rawImageIndex,
        subPageIndex: fragment.subPageIndex,
        leadingEdge: chosen.itemLeadingEdge,
      );
    }
  }

  @override
  void syncViewportAfterRelayout(int page) {
    final anchor = _pendingScrollAnchor;
    _pendingScrollAnchor = null;
    if (anchor == null || !itemScrollController.isAttached) {
      syncViewportToPage(page);
      return;
    }
    _recomputeNextChapterVisibleIndices();
    reader.schedulePreload();
    if (mounted) {
      setState(() {});
    }
    final maxScreen = reader.visibleScreenCount > 0
        ? reader.visibleScreenCount
        : 1;
    final relocatedPage = reader
        .findRelocationScreenIndex([
          anchor.rawImageIndex,
        ], targetSubPageIndex: anchor.subPageIndex)
        .clamp(1, maxScreen);
    _futurePosition = null;
    if (anchor.leadingEdge >= 0.0 && anchor.leadingEdge <= 1.0) {
      itemScrollController.jumpTo(
        index: relocatedPage,
        alignment: anchor.leadingEdge,
      );
    } else {
      // PositionedList uses UnboundedCustomScrollView(anchor: alignment), which asserts
      // 0.0 <= alignment <= 1.0. When all visible items have negative itemLeadingEdge,
      // jump to alignment 0.0 and apply the negative pixel offset post-frame.
      itemScrollController.jumpTo(index: relocatedPage, alignment: 0.0);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final sc = _scrollController;
        if (sc == null || !sc.hasClients) return;
        final pos = sc.position;
        if (!pos.hasViewportDimension) return;
        final targetOffset = (-anchor.leadingEdge * pos.viewportDimension)
            .clamp(pos.minScrollExtent, pos.maxScrollExtent);
        sc.jumpTo(targetOffset);
      });
    }
  }

  @override
  void syncViewportToPage(int page) {
    _recomputeNextChapterVisibleIndices();
    reader.schedulePreload();
    if (mounted) {
      setState(() {});
    }
    if (!itemScrollController.isAttached) {
      return;
    }
    final maxScreen = reader.visibleScreenCount > 0
        ? reader.visibleScreenCount
        : 1;
    final safePage = page.clamp(1, maxScreen);
    itemScrollController.jumpTo(index: safePage);
    _futurePosition = null;
  }

  @override
  void handleKeyEvent(KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.controlLeft ||
        event.logicalKey == LogicalKeyboardKey.controlRight) {
      setState(() {
        if (event is KeyDownEvent) {
          isCTRLPressed = true;
        } else if (event is KeyUpEvent) {
          isCTRLPressed = false;
        }
      });
    }
    if (event is KeyUpEvent) {
      return;
    }
    bool? forward;
    if (reader.mode == ReaderMode.continuousLeftToRight &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      forward = true;
    } else if (reader.mode == ReaderMode.continuousRightToLeft &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      forward = true;
    } else if (reader.mode == ReaderMode.continuousTopToBottom &&
        event.logicalKey == LogicalKeyboardKey.arrowDown) {
      forward = true;
    } else if (reader.mode == ReaderMode.continuousTopToBottom &&
        event.logicalKey == LogicalKeyboardKey.arrowUp) {
      forward = false;
    } else if (reader.mode == ReaderMode.continuousLeftToRight &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      forward = false;
    } else if (reader.mode == ReaderMode.continuousRightToLeft &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      forward = false;
    }
    if (forward == true) {
      _scrollStartChapter = reader.chapter;
      _scrollStartPage = reader.page;
      _isUserScrolling = true;
      scrollController.animateTo(
        scrollController.offset + context.height * 0.25,
        duration: const Duration(milliseconds: 200),
        curve: Curves.ease,
      );
    } else if (forward == false) {
      _scrollStartChapter = reader.chapter;
      _scrollStartPage = reader.page;
      _isUserScrolling = true;
      scrollController.animateTo(
        scrollController.offset - context.height * 0.25,
        duration: const Duration(milliseconds: 200),
        curve: Curves.ease,
      );
    }
  }

  @override
  bool handleOnTap(Offset location) {
    if (delayedIsScrolling) {
      return true;
    }
    return false;
  }

  @override
  Future<Uint8List?> getImageByOffset(Offset offset) async {
    var imageKey = getImageKeyByOffset(offset);
    if (imageKey == null) return null;
    if (imageKey.startsWith("file://")) {
      return await File(imageKey.substring(7)).readAsBytes();
    } else {
      return (await CacheManager().findCache(
        "$imageKey@${context.reader.type.sourceKey}@${context.reader.cid}@${context.reader.eid}",
      ))!.readAsBytes();
    }
  }

  @override
  String? getImageKeyByOffset(Offset offset) {
    String? imageKey;
    for (var imageState in imageStates) {
      if ((imageState as _ComicImageState).containsPoint(offset)) {
        imageKey = _extractImageKeyFromProvider(imageState.widget.image);
      }
    }
    return imageKey;
  }
}

String? _extractImageKeyFromProvider(ImageProvider provider) {
  if (provider is ReaderImageProvider) {
    return provider.imageKey;
  }
  if (provider is LogicalPageImageProvider) {
    return provider.page.imageKey;
  }
  return null;
}

class _SwipeChangeChapterProgress extends StatefulWidget {
  const _SwipeChangeChapterProgress({this.controller, required this.isPrev});

  final ScrollController? controller;

  final bool isPrev;

  @override
  State<_SwipeChangeChapterProgress> createState() =>
      _SwipeChangeChapterProgressState();
}

class _SwipeChangeChapterProgressState
    extends State<_SwipeChangeChapterProgress> {
  double value = 0;

  late final isPrev = widget.isPrev;

  ScrollController? controller;

  @override
  void initState() {
    super.initState();
    if (widget.controller != null) {
      controller = widget.controller;
      controller!.addListener(onScroll);
    }
  }

  @override
  void didUpdateWidget(covariant _SwipeChangeChapterProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      controller?.removeListener(onScroll);
      controller = widget.controller;
      controller?.addListener(onScroll);
      if (value != 0) {
        setState(() {
          value = 0;
        });
      }
    }
  }

  @override
  void dispose() {
    super.dispose();
    controller?.removeListener(onScroll);
  }

  void onScroll() {
    var position = controller!.position.pixels;
    var offset = isPrev
        ? controller!.position.minScrollExtent - position
        : position - controller!.position.maxScrollExtent;
    var newValue = offset / _kChangeChapterOffset;
    newValue = newValue.clamp(0.0, 1.0);
    if (newValue != value) {
      setState(() {
        value = newValue;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final msg = widget.isPrev
        ? "Swipe down for previous chapter".tl
        : "Swipe up for next chapter".tl;

    return CustomPaint(
      painter: _ProgressPainter(
        value: value,
        backgroundColor: context.colorScheme.surfaceContainerLow,
        color: context.colorScheme.surfaceContainerHighest,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            widget.isPrev ? Icons.arrow_downward : Icons.arrow_upward,
            color: context.colorScheme.onSurface,
            size: 16,
          ),
          const SizedBox(width: 4),
          Text(msg),
        ],
      ).paddingVertical(6).paddingHorizontal(16),
    );
  }
}

class _ProgressPainter extends CustomPainter {
  final double value;

  final Color backgroundColor;

  final Color color;

  const _ProgressPainter({
    required this.value,
    required this.backgroundColor,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = backgroundColor
      ..style = PaintingStyle.fill;
    canvas.drawRRect(
      RRect.fromLTRBR(0, 0, size.width, size.height, Radius.circular(16)),
      paint,
    );

    paint.color = color;
    canvas.drawRRect(
      RRect.fromLTRBR(
        0,
        0,
        size.width * value,
        size.height,
        Radius.circular(16),
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) {
    return oldDelegate is! _ProgressPainter ||
        oldDelegate.value != value ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.color != color;
  }
}

Widget _wrapReaderAnimatedBackground(
  BuildContext context,
  ReaderState reader,
  Widget child,
) {
  return ValueListenableBuilder<int?>(
    valueListenable: reader.readerBackgroundColorNotifier,
    child: child,
    builder: (context, paperColorInt, builtChild) {
      final bool isOff =
          reader.readerBackgroundMode == ReaderBackgroundMode.off;
      final Color bgColor = (!isOff && paperColorInt != null)
          ? Color(paperColorInt)
          : context.colorScheme.surface;
      return AnimatedContainer(
        duration: isOff ? Duration.zero : const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        color: bgColor,
        child: builtChild,
      );
    },
  );
}
