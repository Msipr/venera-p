part of 'comic_page.dart';

Future<void> showBackgroundSettingsDialog(
  BuildContext context,
  ComicDetails comic, {
  required Future<void> Function() onRefresh,
  final void Function(List<ComicBackgroundItem> items)? onLiveReorder,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => _BackgroundSettingsDialog(
      comic: comic,
      onRefresh: onRefresh,
      onLiveReorder: onLiveReorder,
    ),
  );

  if (result == true) {
    await onRefresh();
  }
}

class _CropThumbnail extends StatelessWidget {
  const _CropThumbnail({required this.file, required this.item});

  final File file;
  final ComicBackgroundItem item;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ui.Image?>(
      future: _decodeImage(file),
      builder: (context, snap) {
        if (!snap.hasData || snap.data == null) {
          return const SizedBox.shrink();
        }
        final image = snap.data!;
        return CustomPaint(
          painter: _ThumbnailPainter(image: image, item: item),
          size: Size.infinite,
        );
      },
    );
  }

  static Future<ui.Image?> _decodeImage(File file) async {
    try {
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      return frame.image;
    } catch (_) {
      return null;
    }
  }
}

class _ThumbnailPainter extends CustomPainter {
  _ThumbnailPainter({required this.image, required this.item});

  final ui.Image image;
  final ComicBackgroundItem item;

  @override
  void paint(Canvas canvas, Size size) {
    final src = Rect.fromLTWH(
      item.cropLeft * image.width,
      item.cropTop * image.height,
      (item.cropRight - item.cropLeft) * image.width,
      (item.cropBottom - item.cropTop) * image.height,
    );
    final dst = Rect.fromLTWH(0, 0, size.width, size.height);
    final paint = Paint();
    canvas.drawImageRect(image, src, dst, paint);
  }

  @override
  bool shouldRepaint(covariant _ThumbnailPainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.item != item;
}

class _BackgroundSettingsDialog extends StatefulWidget {
  const _BackgroundSettingsDialog({
    required this.comic,
    required this.onRefresh,
    this.onLiveReorder,
  });

  final ComicDetails comic;
  final Future<void> Function() onRefresh;
  final void Function(List<ComicBackgroundItem> items)? onLiveReorder;

  @override
  State<_BackgroundSettingsDialog> createState() =>
      _BackgroundSettingsDialogState();
}

class _BackgroundSettingsDialogState extends State<_BackgroundSettingsDialog> {
  final ComicBackgroundManager manager = ComicBackgroundManager();
  List<ComicBackgroundItem> backgrounds = const [];
  List<ComicBackgroundItem> activeBackgrounds = const [];
  int selectedIndex = 0;
  bool isLoading = false;
  bool _openingEditor = false;
  String? _draggingId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await manager.ensureDefaultCoverBackground(
      comicId: widget.comic.id,
      sourceKey: widget.comic.sourceKey,
      coverUrl: widget.comic.cover,
    );
    final items = await manager.getBackgrounds(
      widget.comic.id,
      widget.comic.sourceKey,
    );
    if (!mounted) return;
    setState(() {
      backgrounds = items;
      activeBackgrounds = items.where((it) => it.isSelected).toList();
      final sel = items.indexWhere((it) => it.isSelected);
      selectedIndex = sel >= 0 ? sel : 0;
    });
  }

  Future<void> _reload() async {
    await _load();
    await widget.onRefresh();
    if (mounted) setState(() {});
  }

  Widget _buildThumbnail(ComicBackgroundItem item) {
    final cachePath = item.getCacheFilePath();
    final hasCache = cachePath != null && File(cachePath).existsSync();
    if (hasCache) {
      final targetFile = File(cachePath);
      return ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.file(
          targetFile,
          fit: BoxFit.cover,
          alignment: item.alignment,
          width: double.infinity,
          height: double.infinity,
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        ),
      );
    }

    // no cache file: render precise crop from raw file to avoid full-image downscale
    final rawFile = File(item.getFilePath());
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: _CropThumbnail(file: rawFile, item: item),
    );
  }

  ComicBackgroundItem? get currentItem =>
      backgrounds.isNotEmpty ? backgrounds[selectedIndex] : null;

  Future<void> _pickLocalImage() async {
    final result = await selectFile(ext: ['png', 'jpg', 'jpeg', 'webp']);
    if (result == null) return;
    final file = File(result.path);
    if (!await file.exists()) return;
    setState(() => isLoading = true);
    try {
      await manager.addBackgroundFromFile(
        comicId: widget.comic.id,
        sourceKey: widget.comic.sourceKey,
        sourceFile: file,
      );
      await _reload();
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  Future<Uint8List?> _loadThumbnailBytes(String url) async {
    final cachedFile = await CacheManager().findCache(
      '$url@${widget.comic.sourceKey}@${widget.comic.id}',
    );
    if (cachedFile != null) return cachedFile.readAsBytes();

    final completer = Completer<Uint8List?>();
    final provider = CachedImageProvider(
      url,
      sourceKey: widget.comic.sourceKey,
      cid: widget.comic.id,
    );
    final stream = provider.resolve(const ImageConfiguration());
    stream.addListener(
      ImageStreamListener((info, _) async {
        final byteData = await info.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        completer.complete(byteData?.buffer.asUint8List());
      }, onError: (_, __) => completer.complete(null)),
    );
    return completer.future;
  }

  Future<void> _pickFromThumbnails() async {
    final thumbnails = widget.comic.thumbnails;
    if (thumbnails == null || thumbnails.isEmpty) {
      showToast(message: 'No thumbnails available'.tl, context: context);
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheetContext).size.height * 0.72,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'From comic thumbnails'.tl,
                          style: Theme.of(sheetContext).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: GridView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: thumbnails.length,
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 150,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                          childAspectRatio: 0.82,
                        ),
                    itemBuilder: (innerContext, index) {
                      final url = thumbnails[index];
                      return InkWell(
                        onTap: () async {
                          final bytes = await _loadThumbnailBytes(url);
                          if (!mounted) return;
                          if (bytes == null || bytes.isEmpty) {
                            showToast(
                              message: 'Failed to load thumbnail'.tl,
                              context: sheetContext,
                            );
                            return;
                          }
                          final tempFile = File(
                            '${App.cachePath}/temp_bg_${DateTime.now().millisecondsSinceEpoch}.jpg',
                          );
                          await tempFile.parent.create(recursive: true);
                          await tempFile.writeAsBytes(bytes);
                          try {
                            await manager.addBackgroundFromFile(
                              comicId: widget.comic.id,
                              sourceKey: widget.comic.sourceKey,
                              sourceFile: tempFile,
                            );
                            if (mounted) {
                              Navigator.of(sheetContext).pop();
                              await _reload();
                              showToast(
                                message: 'Added to background pool'.tl,
                                context: sheetContext,
                              );
                            }
                          } finally {
                            if (await tempFile.exists()) {
                              await tempFile.delete();
                            }
                          }
                        },
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image(
                            image: CachedImageProvider(
                              url,
                              sourceKey: widget.comic.sourceKey,
                              cid: widget.comic.id,
                            ),
                            fit: BoxFit.cover,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _toggleSelect(ComicBackgroundItem item, bool val) async {
    await manager.toggleSelect(item.id, val);
    await _reload();
  }

  Future<void> _delete(ComicBackgroundItem item) async {
    await manager.deleteBackground(item.id);
    await _reload();
  }

  Future<void> _openEditor(ComicBackgroundItem item) async {
    if (_openingEditor) return;
    final file = File(item.getFilePath());
    if (!file.existsSync()) return;
    setState(() => _openingEditor = true);
    Map<String, dynamic>? result;
    try {
      result = await showDialog<Map<String, dynamic>>(
        context: context,
        barrierColor: Colors.black87,
        builder: (context) => CaptureBackgroundDialog(
          imageFile: file,
          comicId: widget.comic.id,
          sourceKey: widget.comic.sourceKey,
          initialScale: item.scale,
          initialCropLeft: item.cropLeft,
          initialCropTop: item.cropTop,
          initialCropRight: item.cropRight,
          initialCropBottom: item.cropBottom,
          initialFocalX: item.focalX,
          initialFocalY: item.focalY,
          persistOnSave: false,
        ),
      );
    } finally {
      if (mounted) setState(() => _openingEditor = false);
    }

    if (result != null && mounted) {
      final sliceBytes = result['cachedSliceBytes'] as Uint8List?;
      if (sliceBytes != null) {
        await manager.updateCacheSlice(item.id, sliceBytes);
        final cachePath = item.getCacheFilePath();
        if (cachePath != null) {
          PaintingBinding.instance.imageCache.evict(FileImage(File(cachePath)));
        }
      }

      await manager.updateCropAndFocal(
        id: item.id,
        cropLeft: result['cropLeft'] as double,
        cropTop: result['cropTop'] as double,
        cropRight: result['cropRight'] as double,
        cropBottom: result['cropBottom'] as double,
        focalX: result['focalX'] as double,
        focalY: result['focalY'] as double,
        scale: (result['scale'] as double?) ?? 1.0,
      );
      await _reload();
    }
  }

  Widget _buildCollageTile(
    int index,
    ComicBackgroundItem item,
    List<ComicBackgroundItem> activeItems,
  ) {
    final tile = _buildThumbnail(item);
    final isDraggingSelf = _draggingId == item.id;

    return DragTarget<String>(
      key: ValueKey(item.id),
      onWillAcceptWithDetails: (details) => details.data != item.id,
      onMove: (details) {
        final fromId = details.data;
        if (fromId == item.id) return;

        final fromIndex = activeBackgrounds.indexWhere((e) => e.id == fromId);
        final toIndex = activeBackgrounds.indexWhere((e) => e.id == item.id);

        if (fromIndex >= 0 && toIndex >= 0 && fromIndex != toIndex) {
          setState(() {
            final moved = activeBackgrounds.removeAt(fromIndex);
            activeBackgrounds.insert(toIndex, moved);
            _draggingId = item.id;
          });
          widget.onLiveReorder?.call(List.from(activeBackgrounds));
        }
      },
      builder: (context, candidateData, rejectedData) {
        return Draggable<String>(
          data: item.id,
          dragAnchorStrategy: pointerDragAnchorStrategy,
          onDragStarted: () {
            setState(() => _draggingId = item.id);
          },
          onDragEnd: (_) async {
            setState(() => _draggingId = null);
            await manager.reorderActiveBackgrounds(
              activeBackgrounds.map((e) => e.id).toList(),
            );
            await widget.onRefresh();
          },
          feedback: const SizedBox.shrink(),
          childWhenDragging: Opacity(
            opacity: isDraggingSelf ? 0.35 : 0.2,
            child: tile,
          ),
          child: InkWell(onTap: () => _openEditor(item), child: tile),
        );
      },
    );
  }

  Widget _buildPreview() {
    if (activeBackgrounds.isEmpty) {
      return SizedBox(
        height: 200,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            color: Colors.grey.shade900,
            child: Center(
              child: Text(
                'No active backgrounds'.tl,
                style: const TextStyle(color: Colors.white70),
              ),
            ),
          ),
        ),
      );
    }

    final seamVertical = const SizedBox(
      width: 2,
      child: DecoratedBox(decoration: BoxDecoration(color: Color(0xFF1E1E1E))),
    );
    final seamHorizontal = const SizedBox(
      height: 2,
      child: DecoratedBox(decoration: BoxDecoration(color: Color(0xFF1E1E1E))),
    );

    final content = switch (activeBackgrounds.length) {
      1 => KeyedSubtree(
        key: ValueKey(activeBackgrounds[0].id),
        child: _buildCollageTile(0, activeBackgrounds[0], activeBackgrounds),
      ),
      2 => Row(
        children: [
          Expanded(
            child: KeyedSubtree(
              key: ValueKey(activeBackgrounds[0].id),
              child: _buildCollageTile(
                0,
                activeBackgrounds[0],
                activeBackgrounds,
              ),
            ),
          ),
          seamVertical,
          Expanded(
            child: KeyedSubtree(
              key: ValueKey(activeBackgrounds[1].id),
              child: _buildCollageTile(
                1,
                activeBackgrounds[1],
                activeBackgrounds,
              ),
            ),
          ),
        ],
      ),
      3 => Row(
        children: [
          Expanded(
            flex: 3,
            child: KeyedSubtree(
              key: ValueKey(activeBackgrounds[0].id),
              child: _buildCollageTile(
                0,
                activeBackgrounds[0],
                activeBackgrounds,
              ),
            ),
          ),
          seamVertical,
          Expanded(
            flex: 2,
            child: Column(
              children: [
                Expanded(
                  child: KeyedSubtree(
                    key: ValueKey(activeBackgrounds[1].id),
                    child: _buildCollageTile(
                      1,
                      activeBackgrounds[1],
                      activeBackgrounds,
                    ),
                  ),
                ),
                seamHorizontal,
                Expanded(
                  child: KeyedSubtree(
                    key: ValueKey(activeBackgrounds[2].id),
                    child: _buildCollageTile(
                      2,
                      activeBackgrounds[2],
                      activeBackgrounds,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      _ => Column(
        children: [
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: KeyedSubtree(
                    key: ValueKey(activeBackgrounds[0].id),
                    child: _buildCollageTile(
                      0,
                      activeBackgrounds[0],
                      activeBackgrounds,
                    ),
                  ),
                ),
                seamVertical,
                Expanded(
                  child: KeyedSubtree(
                    key: ValueKey(activeBackgrounds[1].id),
                    child: _buildCollageTile(
                      1,
                      activeBackgrounds[1],
                      activeBackgrounds,
                    ),
                  ),
                ),
              ],
            ),
          ),
          seamHorizontal,
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: KeyedSubtree(
                    key: ValueKey(activeBackgrounds[2].id),
                    child: _buildCollageTile(
                      2,
                      activeBackgrounds[2],
                      activeBackgrounds,
                    ),
                  ),
                ),
                seamVertical,
                Expanded(
                  child: KeyedSubtree(
                    key: ValueKey(activeBackgrounds[3].id),
                    child: _buildCollageTile(
                      3,
                      activeBackgrounds[3],
                      activeBackgrounds,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    };

    return SizedBox(
      height: 200,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Material(
          color: Colors.grey.shade900,
          child: Padding(padding: const EdgeInsets.all(2), child: content),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 760),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Background settings',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(context).pop(false),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _buildPreview(),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Extend below buttons'.tl,
                    style: const TextStyle(fontSize: 13),
                  ),
                  subtitle: Text(
                    'Allow background to penetrate through action buttons'.tl,
                    style: const TextStyle(fontSize: 11),
                  ),
                  value: appdata.settings['immersiveBackground'] ?? true,
                  onChanged: (val) {
                    setState(() {
                      appdata.settings['immersiveBackground'] = val;
                      appdata.saveData();
                    });
                    widget.onRefresh();
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '隐藏封面与标题信息'.tl,
                    style: const TextStyle(fontSize: 13),
                  ),
                  subtitle: Text(
                    '沉浸背景下仅保留画作与操作按钮'.tl,
                    style: const TextStyle(fontSize: 11),
                  ),
                  value: appdata.settings['hideArtBackgroundCover'] ?? false,
                  onChanged: (val) {
                    setState(() {
                      appdata.settings['hideArtBackgroundCover'] = val;
                      appdata.saveData();
                    });
                    widget.onRefresh();
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '精简操作按钮'.tl,
                    style: const TextStyle(fontSize: 13),
                  ),
                  subtitle: Text(
                    '仅保留阅读主按钮，下载/收藏/分享收纳至菜单'.tl,
                    style: const TextStyle(fontSize: 11),
                  ),
                  value:
                      appdata.settings['compactArtBackgroundActions'] ?? true,
                  onChanged: (val) {
                    setState(() {
                      appdata.settings['compactArtBackgroundActions'] = val;
                      appdata.saveData();
                    });
                    widget.onRefresh();
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        icon: const Icon(Icons.upload_file),
                        label: const Text('From local image'),
                        onPressed: _pickLocalImage,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        icon: const Icon(Icons.photo_library),
                        label: const Text('From comic thumbnails'),
                        onPressed: _pickFromThumbnails,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: GridView.builder(
                    padding: EdgeInsets.zero,
                    itemCount: backgrounds.length,
                    physics: const AlwaysScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 120,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                          childAspectRatio: 0.72,
                        ),
                    itemBuilder: (context, index) {
                      final item = backgrounds[index];
                      final isCurrent = selectedIndex == index;
                      return GestureDetector(
                        onTap: () async {
                          if (selectedIndex != index) {
                            setState(() => selectedIndex = index);
                          } else {
                            await _openEditor(item);
                          }
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isCurrent
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.transparent,
                              width: isCurrent ? 2 : 1,
                            ),
                          ),
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: _buildThumbnail(item),
                                ),
                              ),
                              Positioned(
                                right: 4,
                                top: 4,
                                child: InkWell(
                                  onTap: () async => await _delete(item),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: Colors.black45,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    padding: const EdgeInsets.all(4),
                                    child: const Icon(
                                      Icons.delete,
                                      size: 14,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                right: 6,
                                bottom: 6,
                                child: Checkbox(
                                  value: item.isSelected,
                                  onChanged: (v) =>
                                      _toggleSelect(item, v ?? false),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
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
