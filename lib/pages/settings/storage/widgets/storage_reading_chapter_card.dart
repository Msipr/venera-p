import 'dart:io';
import 'package:flutter/material.dart';
import '../../../../foundation/storage/storage_models.dart';
import '../../../../utils/translations.dart';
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

/// A chapter card representing online reading cache for a single chapter.
/// Aligns with Design Mockup 2.
class StorageReadingChapterCard extends StatelessWidget {
  final StorageChapterReadingCacheGroup group;
  final bool isAlreadyDownloadedLocally;
  final bool isExpanded;
  final int visibleSliceCount;
  final VoidCallback? onToggleExpand;
  final VoidCallback? onLoadMoreSlices;
  final VoidCallback onConvertToLocal;
  final VoidCallback onDeleteCache;

  const StorageReadingChapterCard({
    super.key,
    required this.group,
    this.isAlreadyDownloadedLocally = false,
    this.isExpanded = false,
    this.visibleSliceCount = 30,
    this.onToggleExpand,
    this.onLoadMoreSlices,
    required this.onConvertToLocal,
    required this.onDeleteCache,
  });

  void _handleTapSlice(BuildContext context, StorageFileItem item) {
    final file = File(item.path);
    if (!file.existsSync()) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('切片文件已不存在或已被清理'.tl)),
      );
      return;
    }
    try {
      showImagePreviewDialog(
        context,
        filePath: item.path,
        title: item.name,
      );
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('无法预览切片: $e'.tl)),
      );
    }
  }

  void _handleLongPressSlice(BuildContext context, StorageFileItem item) {
    final file = File(item.path);
    if (!file.existsSync()) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('切片文件已不存在或已被清理'.tl)),
      );
      return;
    }
    showFileDetailsBottomSheet(
      context,
      item: item,
      onPreview: () => _handleTapSlice(context, item),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final effectiveTitle = group.displayTitle;
    final secondaryId = group.secondaryIdentifier;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: colorScheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Row 1: Title + Local download indicator + Completeness badge
            Row(
              children: [
                Expanded(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        flex: secondaryId != null ? 8 : 1,
                        child: Text(
                          effectiveTitle,
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (secondaryId != null) ...[
                        const SizedBox(width: 6),
                        Flexible(
                          flex: 1,
                          child: Text(
                            secondaryId,
                            style: TextStyle(fontSize: 11, color: colorScheme.outline),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                      if (isAlreadyDownloadedLocally) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.teal.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: Colors.teal.withValues(alpha: 0.4)),
                          ),
                          child: Text(
                            '已下载到本地'.tl,
                            style: const TextStyle(fontSize: 10, color: Colors.teal, fontWeight: FontWeight.w500),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _buildCompletenessBadge(context),
              ],
            ),
            const SizedBox(height: 8),

            // Row 2: Page count & Total bytes
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _buildPageCountText(),
                  style: TextStyle(fontSize: 12, color: colorScheme.outline),
                ),
                Text(
                  _formatBytes(group.totalBytes),
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 8),

            // Row 3: Three-state Progress Bar
            _buildProgressBar(context),
            const SizedBox(height: 10),

            // Row 4: Action links (Bottom)
            Row(
              children: [
                Text(
                  '章节操作'.tl,
                  style: TextStyle(fontSize: 11, color: colorScheme.outline),
                ),
                const Spacer(),
                Flexible(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                    if (!isAlreadyDownloadedLocally)
                      InkWell(
                        onTap: onConvertToLocal,
                        borderRadius: BorderRadius.circular(4),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                          child: Text(
                            '转换为本地下载'.tl,
                            style: TextStyle(
                              fontSize: 12,
                              color: colorScheme.primary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        child: Text(
                          '已转本地'.tl,
                          style: const TextStyle(fontSize: 11, color: Colors.teal),
                        ),
                      ),
                    Text(
                      ' · ',
                      style: TextStyle(fontSize: 12, color: colorScheme.outlineVariant),
                    ),
                    InkWell(
                      onTap: onDeleteCache,
                      borderRadius: BorderRadius.circular(4),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        child: Text(
                          '删除缓存'.tl,
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.error,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                    Text(
                      ' · ',
                      style: TextStyle(fontSize: 12, color: colorScheme.outlineVariant),
                    ),
                    InkWell(
                      onTap: onToggleExpand,
                      borderRadius: BorderRadius.circular(4),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              isExpanded
                                  ? '收起切片'.tl
                                  : '${group.files.length} 张切片'.tl,
                              style: TextStyle(
                                fontSize: 11,
                                color: isExpanded ? colorScheme.primary : colorScheme.outline,
                                fontWeight: isExpanded ? FontWeight.bold : FontWeight.normal,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              isExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                              size: 14,
                              color: isExpanded ? colorScheme.primary : colorScheme.outline,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),

            // Slices Grid (when expanded)
            if (isExpanded) ...[
              const SizedBox(height: 10),
              const Divider(height: 1),
              const SizedBox(height: 10),
              if (group.files.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Center(
                    child: Text('无切片文件'.tl, style: TextStyle(fontSize: 12, color: colorScheme.outline)),
                  ),
                )
              else ...[
                LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final crossAxisCount = width > 700 ? 6 : (width > 450 ? 5 : 4);
                    final displayCount = visibleSliceCount.clamp(0, group.files.length);
                    final displayFiles = group.files.take(displayCount).toList();

                    return GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: crossAxisCount,
                        crossAxisSpacing: 6,
                        mainAxisSpacing: 6,
                        childAspectRatio: 0.8,
                      ),
                      itemCount: displayFiles.length,
                      itemBuilder: (ctx, idx) {
                        final fileItem = displayFiles[idx];
                        return InkWell(
                          key: ValueKey('slice_${fileItem.path}'),
                          onTap: () => _handleTapSlice(context, fileItem),
                          onLongPress: () => _handleLongPressSlice(context, fileItem),
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: colorScheme.outlineVariant.withValues(alpha: 0.5)),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Image(
                                  image: ResizeImage.resizeIfNeeded(
                                    160,
                                    160,
                                    FileImage(File(fileItem.path)),
                                  ),
                                  fit: BoxFit.cover,
                                  errorBuilder: (ctx, err, stack) => Container(
                                    color: colorScheme.surfaceContainerHighest,
                                    child: const Center(
                                      child: Icon(Icons.broken_image, size: 24, color: Colors.grey),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                    color: Colors.black.withValues(alpha: 0.65),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          'P${idx + 1}',
                                          style: const TextStyle(fontSize: 9, color: Colors.white, fontWeight: FontWeight.bold),
                                        ),
                                        Text(
                                          _formatBytes(fileItem.bytes),
                                          style: const TextStyle(fontSize: 9, color: Colors.white70),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
                if (visibleSliceCount < group.files.length) ...[
                  const SizedBox(height: 6),
                  Center(
                    child: TextButton.icon(
                      onPressed: onLoadMoreSlices,
                      icon: const Icon(Icons.expand_more, size: 16),
                      label: Text(
                        '展开更多切片 (每次 +30 条，剩余 ${group.files.length - visibleSliceCount.clamp(0, group.files.length)} 条)'.tl,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCompletenessBadge(BuildContext context) {
    final status = group.completeness;
    Color textColor;
    Color bgColor;
    String label;

    switch (status) {
      case 'complete':
        textColor = Colors.green.shade700;
        bgColor = Colors.green.withValues(alpha: 0.12);
        label = '已完整缓存'.tl;
        break;
      case 'partial':
        textColor = Colors.blue.shade700;
        bgColor = Colors.blue.withValues(alpha: 0.12);
        label = '部分缓存'.tl;
        break;
      case 'unknown':
      default:
        textColor = Colors.grey.shade700;
        bgColor = Colors.grey.withValues(alpha: 0.15);
        label = '未记录总页数'.tl;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: textColor),
      ),
    );
  }

  String _buildPageCountText() {
    if (group.totalPages != null && group.totalPages! > 0) {
      return '${group.cachedPages} / ${group.totalPages} 张页面'.tl;
    }
    return '${group.cachedPages} 张页面缓存'.tl;
  }

  Widget _buildProgressBar(BuildContext context) {
    final status = group.completeness;

    if (status == 'complete') {
      return ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: LinearProgressIndicator(
          value: 1.0,
          minHeight: 5,
          color: Colors.green,
          backgroundColor: Colors.green.withValues(alpha: 0.2),
        ),
      );
    } else if (status == 'partial') {
      final total = group.totalPages ?? 1;
      final ratio = (group.cachedPages / total).clamp(0.0, 1.0);
      return ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: LinearProgressIndicator(
          value: ratio,
          minHeight: 5,
          color: Colors.blue,
          backgroundColor: Colors.blue.withValues(alpha: 0.2),
        ),
      );
    } else {
      // unknown status: strictly flat grey bar, NO fake percentage or fake ratio
      return ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: Container(
          height: 5,
          color: Colors.grey.withValues(alpha: 0.25),
        ),
      );
    }
  }
}
