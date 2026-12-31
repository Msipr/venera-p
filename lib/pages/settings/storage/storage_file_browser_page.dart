import 'package:flutter/material.dart';
import '../../../../foundation/storage/storage_deletion_service.dart';
import '../../../../foundation/storage/storage_export_service.dart';
import '../../../../foundation/storage/storage_models.dart';
import '../../../../foundation/storage/storage_scanner.dart';
import '../../../../utils/io.dart';
import '../../../../utils/translations.dart';
import 'widgets/storage_action_bar.dart';
import 'widgets/storage_export_dialogs.dart';
import 'widgets/storage_preview_dialog.dart';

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

/// Level 4: Unified File Browser for Storage Manager.
///
/// Features:
/// - Asynchronous directory listing in background Isolate (no main thread jank).
/// - Lightweight pagination (+50 per page, reusing memory session without re-scanning).
/// - Image thumbnail grid with mandatory ResizeImage (200x200) to prevent OOM.
/// - Full-resolution preview on demand.
/// - 64 KB truncated text/log viewer.
/// - Unified multi-selection state machine and bottom action bar.
/// - Automatic memory session release on dispose.
class StorageFileBrowserPage extends StatefulWidget {
  final String title;
  final String directoryPath;
  final String categoryId;
  final bool initialGridMode;

  const StorageFileBrowserPage({
    super.key,
    required this.title,
    required this.directoryPath,
    this.categoryId = 'unclassified',
    this.initialGridMode = false,
  });

  @override
  State<StorageFileBrowserPage> createState() => _StorageFileBrowserPageState();
}

class _StorageFileBrowserPageState extends State<StorageFileBrowserPage> {
  bool _isGrid = false;
  bool _isSelecting = false;
  final Set<String> _selectedPaths = {};

  bool _isLoading = true;
  bool _isLoadingMore = false;
  List<StorageFileItem> _items = [];
  int _totalCount = 0;
  int _totalBytes = 0;
  bool _hasMore = false;
  static const int _pageSize = 50;
  int _currentLimit = 50;

  @override
  void initState() {
    super.initState();
    _isGrid = widget.initialGridMode;
    _loadInitial();
  }

  @override
  void dispose() {
    // Release directory session cache when leaving the page to conserve memory
    StorageDirectoryReader.clearSession(widget.directoryPath);
    super.dispose();
  }

  Future<void> _loadInitial() async {
    setState(() => _isLoading = true);
    final res = await StorageDirectoryReader.fetchSlice(
      widget.directoryPath,
      offset: 0,
      limit: _pageSize,
      categoryId: widget.categoryId,
      forceRefresh: true,
    );

    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _items = res.items;
      _totalCount = res.totalCount;
      _totalBytes = res.totalBytes;
      _hasMore = res.hasMore;
      _currentLimit = _pageSize;

      // Automatically switch to grid mode if majority of files are images
      if (!widget.initialGridMode && _items.any((f) => f.isImage)) {
        final imageCount = _items.where((f) => f.isImage).length;
        if (imageCount >= (_items.length / 2)) {
          _isGrid = true;
        }
      }
    });
  }

  Future<void> _loadMore() async {
    if (_isLoadingMore || !_hasMore) return;
    setState(() => _isLoadingMore = true);

    final nextLimit = _currentLimit + _pageSize;
    final res = await StorageDirectoryReader.fetchSlice(
      widget.directoryPath,
      offset: 0,
      limit: nextLimit,
      categoryId: widget.categoryId,
      forceRefresh: false, // Reuses existing in-memory session, no re-scan
    );

    if (!mounted) return;
    setState(() {
      _isLoadingMore = false;
      _items = res.items;
      _hasMore = res.hasMore;
      _currentLimit = nextLimit;
    });
  }

  Future<void> _handleBatchDelete() async {
    final selectedItems = _items.where((i) => _selectedPaths.contains(i.path)).toList();
    if (selectedItems.isEmpty) return;

    final protectedItems = selectedItems.where(StorageDeletionService.isProtectedAsset).toList();
    final deletableItems = selectedItems.where((i) => !StorageDeletionService.isProtectedAsset(i)).toList();

    if (deletableItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('所选全部 ${protectedItems.length} 项均为受保护资产（用户原始背景/本地漫画/数据库），禁止删除'.tl),
        ),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (ctx) => AlertDialog(
        title: Text('确认安全删除'.tl),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('确定要删除选中的 ${deletableItems.length} 项资源吗？'.tl),
            const SizedBox(height: 8),
            Text(
              '待释放空间: ${_formatBytes(deletableItems.fold(0, (sum, i) => sum + i.bytes))}'.tl,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (protectedItems.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                '注意: 另有 ${protectedItems.length} 项受保护资产将自动跳过。'.tl,
                style: TextStyle(color: Theme.of(ctx).colorScheme.error, fontSize: 12),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消'.tl),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('确认删除'.tl),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final result = await StorageDeletionService.deleteItems(items: deletableItems);

    if (mounted) {
      if (result.success) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '成功删除 ${'@count files'.tlParams({'count': result.deletedFiles})}，释放 ${_formatBytes(result.deletedBytes)} 空间'.tl,
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '删除完成，成功 ${result.deletedFiles} 项，失败 ${result.failures.length} 项: '
              '${result.failures.firstOrNull?.reason ?? ""}'.tl,
            ),
            duration: const Duration(seconds: 4),
          ),
        );
      }

      setState(() {
        _isSelecting = false;
        _selectedPaths.clear();
      });
      _loadInitial();
    }
  }

  int get _selectedBytesSum {
    var sum = 0;
    for (final item in _items) {
      if (_selectedPaths.contains(item.path)) {
        sum += item.bytes;
      }
    }
    return sum;
  }

  void _toggleSelection(String path) {
    setState(() {
      if (_selectedPaths.contains(path)) {
        _selectedPaths.remove(path);
        if (_selectedPaths.isEmpty) {
          _isSelecting = false;
        }
      } else {
        _selectedPaths.add(path);
        _isSelecting = true;
      }
    });
  }

  void _previewItem(StorageFileItem item) {
    if (item.isDirectory) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => StorageFileBrowserPage(
            title: item.name,
            directoryPath: item.path,
            categoryId: widget.categoryId,
          ),
        ),
      );
      return;
    }

    if (item.isImage) {
      showImagePreviewDialog(
        context,
        filePath: item.path,
        title: item.name,
      );
    } else if (item.isText) {
      showTextPreviewDialog(
        context,
        filePath: item.path,
        title: item.name,
      );
    } else if (item.isDatabase) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('数据库文件请前往“数据库与记录”分类查看完整数据表与记录'.tl),
        ),
      );
    } else {
      showFileDetailsBottomSheet(
        context,
        item: item,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title, style: const TextStyle(fontSize: 16)),
            Text(
              '${widget.directoryPath} ($_totalCount 项, ${_formatBytes(_totalBytes)})',
              style: TextStyle(fontSize: 10, color: colorScheme.outline),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(_isGrid ? Icons.view_list : Icons.grid_view),
            tooltip: _isGrid ? '切换列表视图'.tl : '切换网格视图'.tl,
            onPressed: () => setState(() => _isGrid = !_isGrid),
          ),
          IconButton(
            icon: Icon(_isSelecting ? Icons.check_circle : Icons.checklist),
            tooltip: _isSelecting ? '退出多选'.tl : '多选操作'.tl,
            onPressed: () {
              setState(() {
                _isSelecting = !_isSelecting;
                if (!_isSelecting) _selectedPaths.clear();
              });
            },
          ),
        ],
      ),
      bottomNavigationBar: _isSelecting
          ? StorageActionBar(
              selectedCount: _selectedPaths.length,
              selectedBytes: _selectedBytesSum,
              onSelectAll: () {
                setState(() {
                  _selectedPaths.addAll(_items.map((e) => e.path));
                });
              },
              onDeselectAll: () {
                setState(() {
                  _selectedPaths.clear();
                });
              },
              onCancel: () {
                setState(() {
                  _isSelecting = false;
                  _selectedPaths.clear();
                });
              },
              onExport: () async {
                final selectedItems = _items.where((i) => _selectedPaths.contains(i.path)).toList();
                if (selectedItems.isEmpty) return;

                final cancelToken = StorageCancelToken();
                final controller = showExportProgressDialog(
                  context,
                  title: '正在打包导出 ${'@count files'.tlParams({'count': selectedItems.length})}',
                  cancelToken: cancelToken,
                );

                try {
                  final zipName = '${sanitizeFileName(widget.title)}_export_${DateTime.now().millisecondsSinceEpoch}.zip';
                  await StorageExportService.exportFilesToZip(
                    items: selectedItems,
                    suggestedZipName: zipName,
                    cancelToken: cancelToken,
                    onProgress: controller.update,
                  );
                  controller.close();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('已成功导出 ${'@count files'.tlParams({'count': selectedItems.length})}'.tl)),
                    );
                    setState(() {
                      _isSelecting = false;
                      _selectedPaths.clear();
                    });
                  }
                } catch (e) {
                  controller.close();
                  if (mounted && e is! StorageExportCancelledException) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('导出失败: $e'.tl)),
                    );
                  }
                }
              },
              onDelete: _handleBatchDelete,
            )
          : null,
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.folder_open, size: 48, color: colorScheme.outline),
                      const SizedBox(height: 12),
                      Text('此目录为空'.tl, style: TextStyle(color: colorScheme.outline)),
                    ],
                  ),
                )
              : Column(
                  children: [
                    Expanded(
                      child: _isGrid ? _buildGrid(context) : _buildList(context),
                    ),
                    if (_hasMore)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: TextButton.icon(
                          icon: _isLoadingMore
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.expand_more, size: 18),
                          label: Text(
                            '加载更多（每次 +50 条，剩余 ${_totalCount - _items.length} 条）'.tl,
                          ),
                          onPressed: _isLoadingMore ? null : _loadMore,
                        ),
                      ),
                  ],
                ),
    );
  }

  Widget _buildGrid(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final crossAxisCount = width > 800 ? 5 : (width > 500 ? 4 : 3);

    return GridView.builder(
      padding: const EdgeInsets.all(8),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCount,
        crossAxisSpacing: 6,
        mainAxisSpacing: 6,
        childAspectRatio: 0.85,
      ),
      itemCount: _items.length,
      itemBuilder: (ctx, index) {
        final item = _items[index];
        final isSelected = _selectedPaths.contains(item.path);

        return InkWell(
          onTap: () {
            if (_isSelecting) {
              _toggleSelection(item.path);
            } else {
              _previewItem(item);
            }
          },
          onLongPress: () => _toggleSelection(item.path),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Container(
                decoration: BoxDecoration(
                  color: Theme.of(ctx).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(6),
                  border: isSelected
                      ? Border.all(color: Theme.of(ctx).colorScheme.primary, width: 2)
                      : null,
                ),
                child: item.isDirectory
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.folder, size: 40, color: Colors.amber),
                            const SizedBox(height: 4),
                            Text(
                              '${'@count files'.tlParams({'count': item.childFileCount ?? 0})}',
                              style: const TextStyle(fontSize: 10),
                            ),
                          ],
                        ),
                      )
                    : item.isImage
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(5),
                            child: Image(
                              image: ResizeImage.resizeIfNeeded(
                                200,
                                200,
                                FileImage(File(item.path)),
                              ),
                              fit: BoxFit.cover,
                              errorBuilder: (context, error, stackTrace) => const Center(
                                child: Icon(Icons.broken_image, size: 32, color: Colors.grey),
                              ),
                            ),
                          )
                        : Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  item.isDatabase
                                      ? Icons.storage
                                      : item.isText
                                          ? Icons.article
                                          : Icons.insert_drive_file,
                                  size: 36,
                                  color: Colors.blueGrey,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  item.extension.toUpperCase(),
                                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
                                ),
                              ],
                            ),
                          ),
              ),
              // Bottom gradient label
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    borderRadius: const BorderRadius.vertical(bottom: Radius.circular(5)),
                  ),
                  child: Text(
                    '${item.name}\n${_formatBytes(item.bytes)}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 9),
                  ),
                ),
              ),
              // Selection Checkbox
              if (_isSelecting)
                Positioned(
                  top: 4,
                  right: 4,
                  child: Container(
                    decoration: const BoxDecoration(
                      color: Colors.black54,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      isSelected ? Icons.check_circle : Icons.radio_button_unchecked,
                      color: isSelected ? Colors.greenAccent : Colors.white,
                      size: 20,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildList(BuildContext context) {
    return ListView.builder(
      itemCount: _items.length,
      itemBuilder: (ctx, index) {
        final item = _items[index];
        final isSelected = _selectedPaths.contains(item.path);

        return ListTile(
          dense: true,
          leading: _isSelecting
              ? Checkbox(
                  value: isSelected,
                  onChanged: (_) => _toggleSelection(item.path),
                )
              : Icon(
                  item.isDirectory
                      ? Icons.folder
                      : item.isImage
                          ? Icons.image
                          : item.isDatabase
                              ? Icons.storage
                              : item.isText
                                  ? Icons.article
                                  : Icons.insert_drive_file,
                  color: item.isDirectory ? Colors.amber : null,
                ),
          title: Text(
            item.name,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          ),
          subtitle: Row(
            children: [
              Text(
                item.isDirectory
                    ? '${item.childFileCount ?? 0} 个子项 | ${_formatBytes(item.bytes)}'
                    : _formatBytes(item.bytes),
                style: const TextStyle(fontSize: 11),
              ),
              if (item.recognitionStatus != 'identified') ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: Colors.orange.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '用途待确认'.tl,
                    style: const TextStyle(fontSize: 9, color: Colors.deepOrange),
                  ),
                ),
              ],
            ],
          ),
          trailing: IconButton(
            icon: const Icon(Icons.info_outline, size: 18),
            tooltip: '详细属性'.tl,
            onPressed: () => showFileDetailsBottomSheet(
              context,
              item: item,
              onPreview: () => _previewItem(item),
            ),
          ),
          onTap: () {
            if (_isSelecting) {
              _toggleSelection(item.path);
            } else {
              _previewItem(item);
            }
          },
          onLongPress: () => _toggleSelection(item.path),
        );
      },
    );
  }
}
