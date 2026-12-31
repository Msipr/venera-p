import 'package:crypto/crypto.dart';
import 'package:venera/utils/translations.dart';
import 'package:flutter/material.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_background.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/pages/reading_timeline/reader_page_extractor.dart';
import 'package:venera/utils/io.dart';

/// Represents an image selected from one of the three comic-bound sources.
sealed class PickedTimelineAttachmentSource {
  const PickedTimelineAttachmentSource();
}

final class PickedLocalFilePathSource extends PickedTimelineAttachmentSource {
  final String filePath;

  const PickedLocalFilePathSource(this.filePath);
}

final class PickedMemoryBytesSource extends PickedTimelineAttachmentSource {
  final Uint8List bytes;
  final String? debugLabel;

  const PickedMemoryBytesSource(this.bytes, {this.debugLabel});
}

typedef BackgroundItemsLoader = Future<List<ComicBackgroundItem>> Function(
  String comicId,
  String sourceKey,
);

typedef ImageFavoritesComicLoader = ImageFavoritesComic? Function(
  String comicId,
  String sourceKey,
);

typedef FavoriteBytesResolver = Future<Uint8List?> Function(
  ImageFavorite favorite,
);

typedef LocalFilePathsPicker = Future<List<String>> Function();

/// Helper resolvers & multi-select sheet for importing attachments from:
/// 1) ComicBackgroundManager (`raw_*` full originals only, never `cache_*`),
/// 2) ImageFavoriteManager (cached/local pages only, no network calls),
/// 3) System local file picker.
class ThreeSourceAttachmentPicker {
  const ThreeSourceAttachmentPicker._();

  /// Safely resolves cached or local bytes for a single [ImageFavorite] without network calls.
  static Future<Uint8List?> resolveFavoriteImageBytes(
    ImageFavorite favorite, {
    ReaderPageImageExtractor? extractor,
  }) async {
    final effectiveExtractor = extractor ?? ReaderPageImageExtractor();

    // 1. Check image_favorites disk cache (`ImageFavoritesProvider` key format)
    final cacheKeyStr =
        'ImageFavorites ${favorite.imageKey}@${favorite.sourceKey}@${favorite.id}@${favorite.eid}';
    final md5Name = md5.convert(cacheKeyStr.codeUnits).toString();
    if (App.cachePath.isNotEmpty) {
      final favCacheFile = File(
        FilePath.join(App.cachePath, 'image_favorites', md5Name),
      );
      if (await favCacheFile.exists()) {
        final raw = await favCacheFile.readAsBytes();
        if (raw.isNotEmpty) {
          final processed = await effectiveExtractor.applyCustomProcessingIfNeeded(
            bytes: raw,
            cid: favorite.id,
            eid: favorite.eid,
            page: favorite.page,
            sourceKey: favorite.sourceKey == 'local' ? null : favorite.sourceKey,
          );
          if (processed.isSuccess) return processed.bytes;
        }
      }
    }

    // 2. Check file:// key directly
    if (favorite.imageKey.startsWith('file://')) {
      final localFile = File(favorite.imageKey.substring(7));
      if (await localFile.exists()) {
        final raw = await localFile.readAsBytes();
        if (raw.isNotEmpty) {
          final processed = await effectiveExtractor.applyCustomProcessingIfNeeded(
            bytes: raw,
            cid: favorite.id,
            eid: favorite.eid,
            page: favorite.page,
            sourceKey: favorite.sourceKey == 'local' ? null : favorite.sourceKey,
          );
          if (processed.isSuccess) return processed.bytes;
        }
      }
    }

    // 3. Check CacheManager comic page disk cache
    final pageCacheKey = ReaderPageImageExtractor.buildCacheKey(
      imageKey: favorite.imageKey,
      sourceKey: favorite.sourceKey,
      cid: favorite.id,
      eid: favorite.eid,
    );
    final cached = await CacheManager().findCache(pageCacheKey);
    if (cached != null) {
      final raw = await cached.readAsBytes();
      if (raw.isNotEmpty) {
        final processed = await effectiveExtractor.applyCustomProcessingIfNeeded(
          bytes: raw,
          cid: favorite.id,
          eid: favorite.eid,
          page: favorite.page,
          sourceKey: favorite.sourceKey == 'local' ? null : favorite.sourceKey,
        );
        if (processed.isSuccess) return processed.bytes;
      }
    }

    // 4. Fallback for local downloaded comics if LocalManager is initialized
    final localComic = LocalManager().find(
      favorite.id,
      ComicType.fromKey(favorite.sourceKey),
    );
    if (localComic != null) {
      final epIdx = localComic.chapters?.ids.toList().indexOf(favorite.eid) ?? -1;
      if (epIdx != -1 || !localComic.hasChapters) {
        final images = await LocalManager().getImages(
          favorite.id,
          ComicType.fromKey(favorite.sourceKey),
          epIdx,
        );
        final rawIdx = favorite.page - 1;
        if (rawIdx >= 0 && rawIdx < images.length) {
          final key = images[rawIdx];
          final filePath = key.startsWith('file://') ? key.substring(7) : key;
          final f = File(filePath);
          if (await f.exists()) {
            final bytes = await f.readAsBytes();
            if (bytes.isNotEmpty) return bytes;
          }
        }
      }
    }

    return null;
  }

  /// Opens the three-source chooser sheet for a comic-bound entry.
  static Future<List<PickedTimelineAttachmentSource>> pickForComic(
    BuildContext context, {
    required String sourceKey,
    required String comicId,
    required int remainingSlots,
    BackgroundItemsLoader? backgroundItemsLoader,
    ImageFavoritesComicLoader? imageFavoritesLoader,
    FavoriteBytesResolver? favoriteBytesResolver,
    LocalFilePathsPicker? localFilePathsPicker,
  }) async {
    if (remainingSlots <= 0) return const [];

    final choice = await showModalBottomSheet<_AttachmentImportSourceChoice>(
      context: context,
      useRootNavigator: false,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  '选择图片来源（还可添加 $remainingSlots 张）',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              ListTile(
                key: const ValueKey('source_option_backgrounds'),
                leading: const Icon(Icons.wallpaper_outlined),
                title: Text('当前漫画抓取库'.tl),
                subtitle: Text('导入已抓取保存的完整原图 (raw_*)'.tl),
                onTap: () => Navigator.of(sheetContext).pop(
                  _AttachmentImportSourceChoice.backgrounds,
                ),
              ),
              ListTile(
                key: const ValueKey('source_option_favorites'),
                leading: const Icon(Icons.favorite_outline),
                title: Text('当前漫画图片收藏'.tl),
                subtitle: Text('导入已收藏的本地/缓存单页图片'.tl),
                onTap: () => Navigator.of(sheetContext).pop(
                  _AttachmentImportSourceChoice.favorites,
                ),
              ),
              ListTile(
                key: const ValueKey('source_option_local_files'),
                leading: const Icon(Icons.folder_open_outlined),
                title: Text('本地文件'.tl),
                subtitle: Text('从设备存储选择图片文件'.tl),
                onTap: () => Navigator.of(sheetContext).pop(
                  _AttachmentImportSourceChoice.localFiles,
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );

    if (choice == null || !context.mounted) return const [];

    switch (choice) {
      case _AttachmentImportSourceChoice.localFiles:
        final paths = localFilePathsPicker != null
            ? await localFilePathsPicker()
            : (await selectMultipleFiles(
                ext: const ['jpg', 'jpeg', 'png', 'webp', 'gif'],
              )).map((f) => f.path).toList(growable: false);
        return paths
            .take(remainingSlots)
            .map(PickedLocalFilePathSource.new)
            .toList(growable: false);

      case _AttachmentImportSourceChoice.backgrounds:
        return _pickFromBackgrounds(
          context,
          sourceKey: sourceKey,
          comicId: comicId,
          remainingSlots: remainingSlots,
          loader: backgroundItemsLoader ??
              (id, sk) => ComicBackgroundManager().getBackgrounds(id, sk),
        );

      case _AttachmentImportSourceChoice.favorites:
        return _pickFromFavorites(
          context,
          sourceKey: sourceKey,
          comicId: comicId,
          remainingSlots: remainingSlots,
          comicLoader: imageFavoritesLoader ??
              (id, sk) {
                if (!HistoryManager().isInitialized) return null;
                return ImageFavoriteManager().find(id, sk);
              },
          bytesResolver: favoriteBytesResolver ?? resolveFavoriteImageBytes,
        );
    }
  }

  static Future<List<PickedTimelineAttachmentSource>> _pickFromBackgrounds(
    BuildContext context, {
    required String sourceKey,
    required String comicId,
    required int remainingSlots,
    required BackgroundItemsLoader loader,
  }) async {
    final items = await loader(comicId, sourceKey);
    if (!context.mounted) return const [];

    final selectable = <_SelectableGalleryItem>[];
    var skippedMissingOrCacheCount = 0;

    for (final item in items) {
      // Strictly never substitute cache_* focal-cropped files for raw_* originals.
      if (item.fileName.startsWith('cache_')) {
        skippedMissingOrCacheCount++;
        continue;
      }
      final rawPath = item.getFilePath();
      final file = File(rawPath);
      if (!file.existsSync()) {
        skippedMissingOrCacheCount++;
        continue;
      }
      final Uint8List bytes;
      try {
        bytes = file.readAsBytesSync();
      } catch (_) {
        skippedMissingOrCacheCount++;
        continue;
      }
      if (bytes.isEmpty) {
        skippedMissingOrCacheCount++;
        continue;
      }
      selectable.add(
        _SelectableGalleryItem(
          id: item.id,
          label: item.fileName,
          bytes: bytes,
        ),
      );
    }

    if (!context.mounted) return const [];
    if (selectable.isEmpty) {
      final msg = skippedMissingOrCacheCount > 0
          ? '该漫画抓取库的完整原图文件已缺失（已跳过 $skippedMissingOrCacheCount 项，不使用裁切缓存）。'
          : '该漫画暂无已抓取保存的背景原图。'.tl;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      return const [];
    }

    final selected = await showDialog<List<_SelectableGalleryItem>>(
      context: context,
      useRootNavigator: false,
      builder: (_) => _MultiSelectBytesDialog(
        title: '从抓取库选择原图'.tl,
        items: selectable,
        maxSelect: remainingSlots,
        warningBanner: skippedMissingOrCacheCount > 0
            ? '已跳过 $skippedMissingOrCacheCount 条缺失原图（不使用焦点裁切图）'
            : null,
      ),
    );
    if (selected == null || selected.isEmpty) return const [];
    return selected
        .take(remainingSlots)
        .map((e) => PickedMemoryBytesSource(e.bytes, debugLabel: e.label))
        .toList(growable: false);
  }

  static Future<List<PickedTimelineAttachmentSource>> _pickFromFavorites(
    BuildContext context, {
    required String sourceKey,
    required String comicId,
    required int remainingSlots,
    required ImageFavoritesComicLoader comicLoader,
    required FavoriteBytesResolver bytesResolver,
  }) async {
    final comic = comicLoader(comicId, sourceKey);
    if (!context.mounted) return const [];
    if (comic == null || comic.imageFavoritesEp.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('该漫画暂无图片收藏记录。'.tl)),
      );
      return const [];
    }

    final selectable = <_SelectableGalleryItem>[];
    var skippedUncachedCount = 0;

    for (final ep in comic.imageFavoritesEp) {
      for (final fav in ep.imageFavorites) {
        final bytes = await bytesResolver(fav);
        if (bytes == null || bytes.isEmpty) {
          skippedUncachedCount++;
          continue;
        }
        final epLabel = ep.epName.trim().isNotEmpty
            ? ep.epName.trim()
            : '第 ${fav.ep} 话';
        selectable.add(
          _SelectableGalleryItem(
            id: '${fav.ep}_${fav.page}_${fav.imageKey}',
            label: '$epLabel · P${fav.page}',
            bytes: bytes,
          ),
        );
      }
    }

    if (!context.mounted) return const [];
    if (selectable.isEmpty) {
      final msg = skippedUncachedCount > 0
          ? '已收藏的 $skippedUncachedCount 张图片本地尚未缓存，无法离线导入。'
          : '该漫画暂无可导入的图片收藏。'.tl;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      return const [];
    }

    final selected = await showDialog<List<_SelectableGalleryItem>>(
      context: context,
      useRootNavigator: false,
      builder: (_) => _MultiSelectBytesDialog(
        title: '从图片收藏选择'.tl,
        items: selectable,
        maxSelect: remainingSlots,
        warningBanner: skippedUncachedCount > 0
            ? '已跳过 $skippedUncachedCount 张本地未缓存的收藏图'
            : null,
      ),
    );
    if (selected == null || selected.isEmpty) return const [];
    return selected
        .take(remainingSlots)
        .map((e) => PickedMemoryBytesSource(e.bytes, debugLabel: e.label))
        .toList(growable: false);
  }
}

enum _AttachmentImportSourceChoice { backgrounds, favorites, localFiles }

class _SelectableGalleryItem {
  final String id;
  final String label;
  final Uint8List bytes;

  const _SelectableGalleryItem({
    required this.id,
    required this.label,
    required this.bytes,
  });
}

class _MultiSelectBytesDialog extends StatefulWidget {
  final String title;
  final List<_SelectableGalleryItem> items;
  final int maxSelect;
  final String? warningBanner;

  const _MultiSelectBytesDialog({
    required this.title,
    required this.items,
    required this.maxSelect,
    this.warningBanner,
  });

  @override
  State<_MultiSelectBytesDialog> createState() =>
      _MultiSelectBytesDialogState();
}

class _MultiSelectBytesDialogState extends State<_MultiSelectBytesDialog> {
  final Set<int> _selectedIndices = <int>{};

  void _toggle(int index) {
    setState(() {
      if (_selectedIndices.contains(index)) {
        _selectedIndices.remove(index);
      } else if (_selectedIndices.length < widget.maxSelect) {
        _selectedIndices.add(index);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('最多只能选择 ${widget.maxSelect} 张图片')),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxDialogWidth = constraints.hasBoundedWidth
            ? (constraints.maxWidth - 48).clamp(220.0, 420.0)
            : 420.0;
        final maxDialogHeight = constraints.hasBoundedHeight
            ? (constraints.maxHeight * 0.55).clamp(200.0, 360.0)
            : 360.0;
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 20,
          ),
          title: Text(
            '${widget.title} (${_selectedIndices.length}/${widget.maxSelect})',
          ),
          content: SizedBox(
            width: maxDialogWidth,
            height: maxDialogHeight,
            child: Column(
          children: [
            if (widget.warningBanner != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  widget.warningBanner!,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSecondaryContainer,
                  ),
                ),
              ),
            ],
            Expanded(
              child: GridView.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 0.82,
                ),
                itemCount: widget.items.length,
                itemBuilder: (context, index) {
                  final item = widget.items[index];
                  final isSelected = _selectedIndices.contains(index);
                  return InkWell(
                    key: ValueKey('picker_item_$index'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => _toggle(index),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isSelected ? scheme.primary : scheme.outlineVariant,
                          width: isSelected ? 2.5 : 1,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.memory(
                            item.bytes,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const Center(
                              child: Icon(Icons.broken_image_outlined),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: Container(
                              color: Colors.black.withValues(alpha: 0.6),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 2,
                              ),
                              child: Text(
                                item.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            top: 4,
                            right: 4,
                            child: Icon(
                              isSelected
                                  ? Icons.check_circle
                                  : Icons.radio_button_unchecked,
                              color: isSelected ? scheme.primary : Colors.white,
                              size: 20,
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
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: Text('取消'.tl),
        ),
        FilledButton(
          key: const ValueKey('confirm_picker_selection_button'),
          onPressed: _selectedIndices.isEmpty
              ? null
              : () {
                  final sorted = _selectedIndices.toList()..sort();
                  Navigator.of(context).pop(
                    sorted.map((i) => widget.items[i]).toList(growable: false),
                  );
                },
          child: Text('导入选中'.tl),
        ),
      ],
        );
      },
    );
  }
}
