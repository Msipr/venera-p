import 'package:flutter/material.dart';
import '../../../../utils/translations.dart';

/// Unified bottom multi-selection action bar for Storage Manager.
///
/// In Stage 1:
/// - Provides complete selection state statistics (selected count and byte size).
/// - "Export" and "Delete" buttons show friendly guidance indicating they will be hooked up in Stage 2/3.
class StorageActionBar extends StatelessWidget {
  final int selectedCount;
  final int selectedBytes;
  final VoidCallback onSelectAll;
  final VoidCallback onDeselectAll;
  final VoidCallback? onCancel;
  final VoidCallback? onExport;
  final VoidCallback? onDelete;

  const StorageActionBar({
    super.key,
    required this.selectedCount,
    required this.selectedBytes,
    required this.onSelectAll,
    required this.onDeselectAll,
    this.onCancel,
    this.onExport,
    this.onDelete,
  });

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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      elevation: 8,
      color: colorScheme.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '已选择 $selectedCount 项'.tl,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                      Text(
                        '总占用: ${_formatBytes(selectedBytes)}'.tl,
                        style: TextStyle(fontSize: 12, color: colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      TextButton.icon(
                        icon: const Icon(Icons.select_all, size: 18),
                        label: Text('全选'.tl),
                        onPressed: onSelectAll,
                      ),
                      TextButton(
                        onPressed: onDeselectAll,
                        child: Text('清空'.tl),
                      ),
                      if (onCancel != null)
                        IconButton(
                          icon: const Icon(Icons.close),
                          tooltip: '退出多选'.tl,
                          onPressed: onCancel,
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.drive_file_move_outlined, size: 18),
                      label: Text('导出'.tl),
                      onPressed: selectedCount == 0 ? null : onExport,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        foregroundColor: colorScheme.error,
                      ),
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: Text('删除'.tl),
                      onPressed: selectedCount == 0 ? null : onDelete,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
