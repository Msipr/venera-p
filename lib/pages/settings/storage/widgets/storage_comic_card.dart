import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../../../foundation/storage/storage_deletion_service.dart';
import '../../../../foundation/storage/storage_manager.dart';
import '../../../../foundation/storage/storage_models.dart';
import '../../../../utils/translations.dart';
import '../storage_content_detail_page.dart';
import 'storage_preview_dialog.dart';

String _formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
  var i = 0;
  double count = bytes.toDouble();
  while (count >= 1024 && i < suffixes.length - 1) {
    count /= 1024;
    i++;
  }
  return '${count.toStringAsFixed(i == 0 ? 0 : 2)} ${suffixes[i]}';
}

/// A unified comic storage card representing all assets associated with a single comic.
class StorageComicCard extends StatelessWidget {
  final StorageComicEntity entity;
  final String? timeSubtitle;

  const StorageComicCard({
    super.key,
    required this.entity,
    this.timeSubtitle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isCoverOnly = entity.kind == StorageComicEntityKind.coverPreviewOnly;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. Header: Thumbnail + Title + Subtitle
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildThumbnail(context),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entity.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _buildSubtitleText(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: colorScheme.outline,
                        ),
                      ),
                      if (timeSubtitle != null && timeSubtitle!.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          timeSubtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: colorScheme.primary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                      const SizedBox(height: 6),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            _formatBytes(entity.associatedTotalBytes),
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '该漫画关联存储总占用'.tl,
                            style: TextStyle(
                              fontSize: 11,
                              color: colorScheme.outline,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // 2. Storage Composition Bar and Legend
            _buildCompositionSection(context),
            const SizedBox(height: 10),

            // 3. Bottom Actions
            const Divider(height: 1),
            const SizedBox(height: 8),
            _buildActionRow(context, isCoverOnly),
          ],
        ),
      ),
    );
  }

  Widget _buildThumbnail(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: 52,
        height: 72,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: _ComicThumbnailView(entity: entity),
      ),
    );
  }

  String _buildSubtitleText() {
    final parts = <String>[];
    if (entity.isDownloaded) {
      parts.add('本地漫画'.tl);
    } else {
      parts.add('在线漫画'.tl);
    }

    if (entity.downloadedChapterCount > 0) {
      parts.add('${entity.downloadedChapterCount} 个已下载章节'.tl);
    } else if (entity.isDownloaded && entity.downloadedFiles > 0) {
      parts.add('${'@count files'.tlParams({'count': entity.downloadedFiles})}'.tl);
    }

    if (entity.readingCacheFiles > 0) {
      parts.add('${entity.readingCacheFiles} 张页面缓存'.tl);
    } else if (entity.coverThumbnailFiles > 0 && !entity.isDownloaded) {
      parts.add('${entity.coverThumbnailFiles} 张封面缓存'.tl);
    }

    if (entity.backgroundFiles > 0 || entity.imageFavoritesFiles > 0) {
      final mediaCount = entity.backgroundFiles + entity.imageFavoritesFiles;
      parts.add('$mediaCount 个背景/收藏'.tl);
    }

    return parts.join(' · ');
  }

  Widget _buildCompositionSection(BuildContext context) {
    final total = entity.associatedTotalBytes > 0 ? entity.associatedTotalBytes : 1;

    // Dimensions
    final readingBytes = entity.readingCacheBytes;
    final downloadedBytes = entity.downloadedBytes + entity.rootLooseBytes;
    final coverBytes = entity.coverThumbnailBytes;
    final mediaBytes = entity.backgroundBytes + entity.imageFavoritesBytes + entity.favoriteCoverBytes;

    final segments = <_ComicCompositionSegment>[];
    if (readingBytes > 0) {
      segments.add(_ComicCompositionSegment(
        name: '在线阅读缓存'.tl,
        bytes: readingBytes,
        color: Colors.blue,
        isReclaimable: true,
      ));
    }
    if (downloadedBytes > 0) {
      segments.add(_ComicCompositionSegment(
        name: '下载章节'.tl,
        bytes: downloadedBytes,
        color: Colors.teal,
        isReclaimable: false,
      ));
    }
    if (coverBytes > 0) {
      segments.add(_ComicCompositionSegment(
        name: '封面与预览'.tl,
        bytes: coverBytes,
        color: Colors.purple,
        isReclaimable: true,
      ));
    }
    if (mediaBytes > 0) {
      segments.add(_ComicCompositionSegment(
        name: '背景、收藏等'.tl,
        bytes: mediaBytes,
        color: Colors.amber.shade700,
        isReclaimable: false,
      ));
    }

    if (segments.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Colored Proportion Bar
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            height: 8,
            child: Row(
              children: segments.map((seg) {
                final flex = ((seg.bytes / total) * 1000).round();
                if (flex <= 0) return const SizedBox.shrink();
                return Expanded(
                  flex: flex,
                  child: Container(color: seg.color),
                );
              }).toList(),
            ),
          ),
        ),
        const SizedBox(height: 8),

        // Non-empty Legend Breakdown Rows
        ...segments.map((seg) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: seg.color, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      seg.name,
                      style: const TextStyle(fontSize: 12),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      seg.isReclaimable ? '(可再生缓存)'.tl : '(受保护)'.tl,
                      style: TextStyle(
                        fontSize: 10,
                        color: seg.isReclaimable ? Colors.blue.shade700 : Colors.green.shade700,
                      ),
                    ),
                  ],
                ),
                Text(
                  _formatBytes(seg.bytes),
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _buildActionRow(BuildContext context, bool isCoverOnly) {
    if (isCoverOnly) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.info_outline, size: 14, color: Colors.grey),
              const SizedBox(width: 4),
              Text(
                '仅列表浏览记录封面'.tl,
                style: const TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ],
          ),
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
            ),
            icon: const Icon(Icons.delete_sweep_outlined, size: 16),
            label: Text('清理封面缓存'.tl, style: const TextStyle(fontSize: 12)),
            onPressed: () => _confirmAndClearCoverCache(context),
          ),
        ],
      );
    }

    return InkWell(
      onTap: () => _handleManageComic(context),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '管理这本漫画'.tl,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            Icon(
              Icons.chevron_right,
              size: 18,
              color: Theme.of(context).colorScheme.primary,
            ),
          ],
        ),
      ),
    );
  }

  void _previewCover(BuildContext context) {
    String? validPath;
    if (entity.coverPath != null && File(entity.coverPath!).existsSync()) {
      validPath = entity.coverPath;
    } else {
      for (final cand in entity.coverCandidates) {
        if (File(cand).existsSync()) {
          validPath = cand;
          break;
        }
      }
      if (validPath == null) {
        for (final item in entity.coverThumbnailItems) {
          if (File(item.path).existsSync()) {
            validPath = item.path;
            break;
          }
        }
      }
    }

    if (validPath != null) {
      showImagePreviewDialog(
        context,
        filePath: validPath,
        title: entity.title,
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('封面文件不存在或已清除'.tl)),
      );
    }
  }

  Future<void> _confirmAndClearCoverCache(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (ctx) => AlertDialog(
        title: Text('清理封面预览缓存'.tl),
        content: Text(
          '确定清理《${entity.title}》的封面缓存吗？\n\n可释放 ${_formatBytes(entity.coverThumbnailBytes)}（${'@count files'.tlParams({'count': entity.coverThumbnailFiles})}）。后续浏览该漫画时将按需重新下载。'.tl,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消'.tl),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('确认清理'.tl),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final result = await StorageDeletionService.deletePureCoverAndPreviewCaches(
      candidateCoverKeys: entity.coverCacheKeys,
    );

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.success
                ? '已清理封面缓存: 释放 ${_formatBytes(result.deletedBytes)}'.tl
                : '清理失败: ${result.message}'.tl,
          ),
        ),
      );
    }

    StorageManager().invalidateUnifiedComicEntities();
    await StorageManager().scan();
  }

  void _handleManageComic(BuildContext context) {
    if (entity.kind == StorageComicEntityKind.coverPreviewOnly) {
      _previewCover(context);
      return;
    }

    if (entity.isDownloaded) {
      final confirmedPath = entity.localPath;
      if (confirmedPath == null || !Directory(confirmedPath).existsSync()) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('本地漫画目录不可用'.tl)),
        );
        return;
      }

      Navigator.of(context, rootNavigator: false).push(
        MaterialPageRoute(
          builder: (_) => StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: entity.title,
            subTitle: entity.localDirectoryName,
            mainPath: confirmedPath,
            totalBytes: entity.associatedTotalBytes,
            fileCount: entity.associatedTotalFiles,
            coverPath: entity.coverPath,
            comicId: entity.comicId.isNotEmpty ? entity.comicId : null,
            sourceKey: entity.sourceKey.isNotEmpty ? entity.sourceKey : null,
          ),
        ),
      );
    } else {
      Navigator.of(context, rootNavigator: false).push(
        MaterialPageRoute(
          builder: (_) => StorageContentDetailPage(
            type: ContentDetailType.comic,
            title: entity.title,
            subTitle: null,
            mainPath: '',
            totalBytes: entity.associatedTotalBytes,
            fileCount: entity.associatedTotalFiles,
            coverPath: entity.coverPath,
            comicId: entity.comicId,
            sourceKey: entity.sourceKey,
          ),
        ),
      );
    }
  }
}

class _ComicCompositionSegment {
  final String name;
  final int bytes;
  final Color color;
  final bool isReclaimable;

  _ComicCompositionSegment({
    required this.name,
    required this.bytes,
    required this.color,
    required this.isReclaimable,
  });
}

class _ComicThumbnailView extends StatefulWidget {
  final StorageComicEntity entity;

  const _ComicThumbnailView({required this.entity});

  @override
  State<_ComicThumbnailView> createState() => _ComicThumbnailViewState();
}

class _ComicThumbnailViewState extends State<_ComicThumbnailView> {
  int _loadGeneration = 0;
  int _requestSeq = 0;
  int _scheduledAdvanceSeq = -1;
  int _candidateIndex = 0;
  List<String> _candidates = const [];
  String? _confirmedLoadedPath;

  List<String> _buildCandidatesList() {
    final list = <String>[];
    if (widget.entity.coverPath != null && widget.entity.coverPath!.isNotEmpty) {
      list.add(widget.entity.coverPath!);
    }
    for (final c in widget.entity.coverCandidates) {
      if (c.isNotEmpty && !list.contains(c)) {
        list.add(c);
      }
    }
    for (final item in widget.entity.coverThumbnailItems) {
      if (item.path.isNotEmpty && !list.contains(item.path)) {
        list.add(item.path);
      }
    }
    return list;
  }

  void _skipMissingCandidates() {
    while (_candidateIndex < _candidates.length) {
      final path = _candidates[_candidateIndex];
      try {
        if (File(path).existsSync()) {
          break;
        }
      } catch (_) {}
      _candidateIndex++;
    }
  }

  void _resetCandidates() {
    _loadGeneration++;
    _candidates = _buildCandidatesList();
    _candidateIndex = 0;
    _confirmedLoadedPath = null;
    _skipMissingCandidates();
    _requestSeq++;
    _scheduledAdvanceSeq = -1;
  }

  @override
  void initState() {
    super.initState();
    _resetCandidates();
  }

  @override
  void didUpdateWidget(covariant _ComicThumbnailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final entityChanged = oldWidget.entity.sourceKey != widget.entity.sourceKey ||
        oldWidget.entity.comicId != widget.entity.comicId ||
        oldWidget.entity.localPath != widget.entity.localPath;
    final candidatesChanged = oldWidget.entity.coverPath != widget.entity.coverPath ||
        !listEquals(oldWidget.entity.coverCandidates, widget.entity.coverCandidates) ||
        !listEquals(oldWidget.entity.coverThumbnailItems, widget.entity.coverThumbnailItems);

    if (entityChanged || candidatesChanged) {
      _resetCandidates();
    }
  }

  void _onImageError({
    required int requestGen,
    required int requestIndex,
    required int requestSeq,
  }) {
    if (requestGen != _loadGeneration ||
        requestIndex != _candidateIndex ||
        requestSeq != _requestSeq) {
      return;
    }
    if (_scheduledAdvanceSeq == requestSeq) return;
    _scheduledAdvanceSeq = requestSeq;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (requestGen != _loadGeneration ||
          requestIndex != _candidateIndex ||
          requestSeq != _requestSeq) {
        return;
      }
      setState(() {
        _candidateIndex++;
        _confirmedLoadedPath = null;
        _skipMissingCandidates();
        _requestSeq++;
        _scheduledAdvanceSeq = -1;
      });
    });
  }

  void _handleThumbnailTap() {
    if (_confirmedLoadedPath != null) {
      showImagePreviewDialog(
        context,
        filePath: _confirmedLoadedPath!,
        title: widget.entity.title,
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('封面文件不存在或已清除'.tl)),
      );
    }
  }

  Widget _buildPlaceholder() {
    return Center(
      child: Icon(
        widget.entity.isDownloaded ? Icons.menu_book : Icons.photo_library_outlined,
        size: 26,
        color: Colors.grey,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget content;
    if (_candidates.isEmpty || _candidateIndex >= _candidates.length) {
      content = _buildPlaceholder();
    } else {
      final requestGen = _loadGeneration;
      final requestIndex = _candidateIndex;
      final requestSeq = _requestSeq;
      final currentPath = _candidates[_candidateIndex];

      content = Image(
        key: ValueKey('cover_${requestGen}_${requestIndex}_${requestSeq}_$currentPath'),
        image: ResizeImage.resizeIfNeeded(
          150,
          150,
          FileImage(File(currentPath)),
        ),
        fit: BoxFit.cover,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (frame != null) {
            if (requestGen == _loadGeneration &&
                requestIndex == _candidateIndex &&
                requestSeq == _requestSeq) {
              _confirmedLoadedPath = currentPath;
            }
          }
          return child;
        },
        errorBuilder: (_, error, stackTrace) {
          _onImageError(
            requestGen: requestGen,
            requestIndex: requestIndex,
            requestSeq: requestSeq,
          );
          return _buildPlaceholder();
        },
      );
    }

    return InkWell(
      key: const ValueKey('comic_thumbnail_inkwell'),
      onTap: _handleThumbnailTap,
      borderRadius: BorderRadius.circular(6),
      child: content,
    );
  }
}
