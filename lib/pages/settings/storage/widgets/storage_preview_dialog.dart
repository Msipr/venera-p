import 'dart:io';
import 'package:flutter/material.dart';
import '../../../../foundation/storage/storage_export_service.dart';
import '../../../../foundation/storage/storage_models.dart';
import '../../../../foundation/storage/storage_scanner.dart';
import '../../../../utils/translations.dart';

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

/// Shows fullscreen image viewer dialog with InteractiveViewer.
void showImagePreviewDialog(
  BuildContext context, {
  required String filePath,
  required String title,
}) {
  showDialog(
    context: context,
    useRootNavigator: false,
    builder: (ctx) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: Stack(
        children: [
          Center(
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 6.0,
              child: Image.file(
                File(filePath),
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) => Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.broken_image, size: 64, color: Colors.white54),
                      const SizedBox(height: 12),
                      Text('无法解码图片: $error', style: const TextStyle(color: Colors.white70)),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.of(ctx).padding.top + 8,
            left: 12,
            right: 12,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Shows truncated text / log viewer dialog (64 KB limit).
void showTextPreviewDialog(
  BuildContext context, {
  required String filePath,
  required String title,
}) {
  showDialog(
    context: context,
    useRootNavigator: false,
    builder: (ctx) => _TextPreviewDialog(filePath: filePath, title: title),
  );
}

class _TextPreviewDialog extends StatefulWidget {
  final String filePath;
  final String title;

  const _TextPreviewDialog({required this.filePath, required this.title});

  @override
  State<_TextPreviewDialog> createState() => _TextPreviewDialogState();
}

class _TextPreviewDialogState extends State<_TextPreviewDialog> {
  bool _isLoading = true;
  String _text = '';
  int _totalBytes = 0;
  bool _isTruncated = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final res = await StorageDirectoryReader.readTruncatedText(widget.filePath);
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _text = res.text;
      _totalBytes = res.totalBytes;
      _isTruncated = res.isTruncated;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.article_outlined, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: double.maxFinite,
        height: MediaQuery.of(context).size.height * 0.6,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_isTruncated)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.amber.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.amber),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.warning_amber_rounded, size: 18, color: Colors.deepOrange),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '文件较大（共 ${_formatBytes(_totalBytes)}），已安全截断展示前 64 KB 内容以防卡顿。'.tl,
                              style: const TextStyle(fontSize: 11, color: Colors.deepOrange),
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: SingleChildScrollView(
                        child: SelectableText(
                          _text.isEmpty ? '（空文件）'.tl : _text,
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('关闭'.tl),
        ),
      ],
    );
  }
}

/// Shows read-only SQLite table data dialog with pagination.
void showSqliteTableDialog(
  BuildContext context, {
  required String dbPath,
  required String tableName,
}) {
  showDialog(
    context: context,
    useRootNavigator: false,
    builder: (ctx) => _SqliteTableDialog(dbPath: dbPath, tableName: tableName),
  );
}

class _SqliteTableDialog extends StatefulWidget {
  final String dbPath;
  final String tableName;

  const _SqliteTableDialog({required this.dbPath, required this.tableName});

  @override
  State<_SqliteTableDialog> createState() => _SqliteTableDialogState();
}

class _SqliteTableDialogState extends State<_SqliteTableDialog> {
  int _offset = 0;
  static const int _limit = 50;
  bool _isLoading = true;
  SqliteTableDataResult? _data;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    setState(() => _isLoading = true);
    final res = await StorageDirectoryReader.querySqliteTableRows(
      widget.dbPath,
      widget.tableName,
      offset: _offset,
      limit: _limit,
    );
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _data = res;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final data = _data;

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.table_chart_outlined, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${widget.tableName} (只读浏览)',
              style: const TextStyle(fontSize: 16),
            ),
          ),
          if (data != null && data.totalRows > 0)
            Text(
              '共 ${data.totalRows} 行',
              style: TextStyle(fontSize: 12, color: theme.colorScheme.outline),
            ),
        ],
      ),
      content: SizedBox(
        width: double.maxFinite,
        height: MediaQuery.of(context).size.height * 0.65,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : data?.error != null
                ? Center(
                    child: Text(
                      '查询失败: ${data!.error}',
                      style: const TextStyle(color: Colors.red),
                    ),
                  )
                : data == null || data.rows.isEmpty
                    ? Center(child: Text('无记录'.tl))
                    : SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SingleChildScrollView(
                          child: DataTable(
                            columns: data.columns.map((c) => DataColumn(label: Text(c))).toList(),
                            rows: data.rows.map((row) {
                              return DataRow(
                                cells: row.map((val) {
                                  return DataCell(
                                    Text(
                                      val?.toString() ?? 'NULL',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  );
                                }).toList(),
                              );
                            }).toList(),
                          ),
                        ),
                      ),
      ),
      actions: [
        if (_offset > 0)
          TextButton(
            onPressed: () {
              setState(() => _offset = (_offset - _limit).clamp(0, 9999999));
              _fetch();
            },
            child: Text('上一页'.tl),
          ),
        if (data != null && (_offset + _limit) < data.totalRows)
          TextButton(
            onPressed: () {
              setState(() => _offset += _limit);
              _fetch();
            },
            child: Text('下一页'.tl),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('关闭'.tl),
        ),
      ],
    );
  }
}

/// Shows file details bottom sheet.
void showFileDetailsBottomSheet(
  BuildContext context, {
  required StorageFileItem item,
  VoidCallback? onPreview,
}) {
  showModalBottomSheet(
    context: context,
    useRootNavigator: false,
    showDragHandle: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final colorScheme = theme.colorScheme;

      return SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    item.isDirectory
                        ? Icons.folder
                        : item.isImage
                            ? Icons.image
                            : item.isDatabase
                                ? Icons.storage
                                : item.isText
                                    ? Icons.article
                                    : Icons.insert_drive_file,
                    size: 28,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.name,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        Text(
                          _formatBytes(item.bytes),
                          style: TextStyle(fontSize: 12, color: colorScheme.outline),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const Divider(height: 24),
              _detailRow('完整物理路径'.tl, item.path),
              _detailRow('所属业务分类'.tl, item.categoryId),
              if (item.purposeDescription != null)
                _detailRow('文件用途说明'.tl, item.purposeDescription!),
              _detailRow(
                '识别状态'.tl,
                item.recognitionStatus == 'identified' ? '已识别业务资产'.tl : '用途待确认 (未归类)'.tl,
                isWarning: item.recognitionStatus != 'identified',
              ),
              if (item.modifiedTime != null)
                _detailRow('最后修改时间'.tl, item.modifiedTime.toString().substring(0, 19)),
              const SizedBox(height: 16),
              Row(
                children: [
                  if (onPreview != null && !item.isDirectory) ...[
                    Expanded(
                      child: FilledButton.icon(
                        icon: const Icon(Icons.visibility),
                        label: Text('预览'.tl),
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          onPreview();
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  if (!item.isDirectory) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.file_download_outlined),
                        label: Text('导出'.tl),
                        onPressed: () async {
                          Navigator.of(ctx).pop();
                          try {
                            await StorageExportService.exportSingleFile(item, share: false);
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('文件导出成功'.tl)),
                              );
                            }
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('导出失败: $e'.tl)),
                              );
                            }
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.outlined(
                      icon: const Icon(Icons.share_outlined),
                      tooltip: '系统分享'.tl,
                      onPressed: () async {
                        Navigator.of(ctx).pop();
                        try {
                          await StorageExportService.exportSingleFile(item, share: true);
                        } catch (e) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('分享失败: $e'.tl)),
                            );
                          }
                        }
                      },
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  },
  );
}

Widget _detailRow(String label, String value, {bool isWarning = false}) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 110,
          child: Text(
            label,
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ),
        Expanded(
          child: SelectableText(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: isWarning ? Colors.orange : null,
            ),
          ),
        ),
      ],
    ),
  );
}
