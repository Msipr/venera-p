import 'package:flutter/material.dart';
import '../../../../foundation/storage/storage_export_service.dart';
import '../../../../foundation/storage/storage_metadata_resolver.dart';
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

typedef _ProgressUpdateFn = void Function({
  required int currentCount,
  required int totalCount,
  required int currentBytes,
  required int totalBytes,
  required String currentItemName,
});

/// Controller to drive the in-flight export progress dialog.
class StorageExportProgressController {
  final BuildContext _dialogContext;
  final _ProgressUpdateFn _onUpdate;
  bool _isClosed = false;

  StorageExportProgressController(this._dialogContext, this._onUpdate);

  void update({
    required int currentCount,
    required int totalCount,
    required int currentBytes,
    required int totalBytes,
    required String currentItemName,
  }) {
    if (_isClosed) return;
    _onUpdate(
      currentCount: currentCount,
      totalCount: totalCount,
      currentBytes: currentBytes,
      totalBytes: totalBytes,
      currentItemName: currentItemName,
    );
  }

  void close() {
    if (_isClosed) return;
    _isClosed = true;
    if (_dialogContext.mounted && Navigator.of(_dialogContext).canPop()) {
      Navigator.of(_dialogContext).pop();
    }
  }
}

/// Shows a non-blocking in-pane progress dialog with cancellation capability.
StorageExportProgressController showExportProgressDialog(
  BuildContext context, {
  required String title,
  required StorageCancelToken cancelToken,
}) {
  StateSetter? dialogSetState;
  int currentCount = 0;
  int totalCount = 0;
  int currentBytes = 0;
  int totalBytes = 0;
  String currentItemName = '正在准备导出...'.tl;

  late BuildContext dialogContext;

  showDialog(
    context: context,
    useRootNavigator: false,
    barrierDismissible: false,
    builder: (ctx) {
      dialogContext = ctx;
      return StatefulBuilder(
        builder: (ctx, setState) {
          dialogSetState = setState;
          final progress = totalBytes > 0 ? (currentBytes / totalBytes).clamp(0.0, 1.0) : null;

          return AlertDialog(
            title: Text(title.tl),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (progress != null)
                  LinearProgressIndicator(value: progress)
                else
                  const LinearProgressIndicator(),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '文件: $currentCount / $totalCount'.tl,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      '${_formatBytes(currentBytes)} / ${_formatBytes(totalBytes)}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  currentItemName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: Theme.of(ctx).colorScheme.outline),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () {
                  cancelToken.cancel();
                  if (ctx.mounted && Navigator.of(ctx).canPop()) {
                    Navigator.of(ctx).pop();
                  }
                },
                child: Text('取消'.tl, style: const TextStyle(color: Colors.red)),
              ),
            ],
          );
        },
      );
    },
  );

  return StorageExportProgressController(dialogContext, ({
    required int currentCount,
    required int totalCount,
    required int currentBytes,
    required int totalBytes,
    required String currentItemName,
  }) {
    if (dialogContext.mounted && dialogSetState != null) {
      dialogSetState!(() {
        currentCount = currentCount;
        totalCount = totalCount;
        currentBytes = currentBytes;
        totalBytes = totalBytes;
        currentItemName = currentItemName;
      });
    }
  });
}

/// Shows single comic structured export options dialog.
void showComicExportOptionsDialog(
  BuildContext context, {
  required SingleComicStorageDetails details,
  required Future<void> Function(ComicExportOptions options) onConfirm,
}) {
  bool includeChapters = details.chapters.isNotEmpty;
  bool includeReadingCache = details.readingCacheFiles.isNotEmpty;
  bool includeCapturedBg = details.capturedBackgroundFiles.isNotEmpty;
  bool includeGeneratedBg = details.autoGeneratedBackgroundFiles.isNotEmpty;
  bool includeImportedBg = details.userImportedBackgroundFiles.isNotEmpty;
  bool includeImgFav = details.imageFavoritesFiles.isNotEmpty;
  bool includeCovers = details.coverPath != null || details.associatedCoverFiles.isNotEmpty;
  bool includeMeta = true;
  bool formatAsCbz = false;

  showDialog(
    context: context,
    useRootNavigator: false,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (ctx, setState) {
          final hasAny = includeChapters ||
              includeReadingCache ||
              includeCapturedBg ||
              includeGeneratedBg ||
              includeImportedBg ||
              includeImgFav ||
              includeCovers;

          return AlertDialog(
            title: Text('导出漫画: ${details.title}'.tl),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '选择要打包包含的关联资源（至少选择一项）：'.tl,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),

                    if (details.chapters.isNotEmpty)
                      CheckboxListTile(
                        dense: true,
                        title: Text('已下载章节 (${details.chapters.length} 话)'.tl),
                        subtitle: Text('Used @size'.tlParams({'size': _formatBytes(details.totalBytes)})),
                        value: includeChapters,
                        onChanged: (v) => setState(() => includeChapters = v ?? false),
                      ),

                    if (details.readingCacheFiles.isNotEmpty)
                      CheckboxListTile(
                        dense: true,
                        title: Text('在线阅读正文切片缓存 (${details.readingCacheFiles.length} 张)'.tl),
                        subtitle: Text('Used @size'.tlParams({'size': _formatBytes(details.readingCacheBytes)})),
                        value: includeReadingCache,
                        onChanged: (v) => setState(() => includeReadingCache = v ?? false),
                      ),

                    if (details.capturedBackgroundFiles.isNotEmpty)
                      CheckboxListTile(
                        dense: true,
                        title: Text('用户截屏抓取背景 (${details.capturedBackgroundFiles.length} 项)'.tl),
                        subtitle: Text('Used @size'.tlParams({'size': _formatBytes(details.capturedBackgroundBytes)})),
                        value: includeCapturedBg,
                        onChanged: (v) => setState(() => includeCapturedBg = v ?? false),
                      ),

                    if (details.autoGeneratedBackgroundFiles.isNotEmpty)
                      CheckboxListTile(
                        dense: true,
                        title: Text('系统自动生成封面背景 (${details.autoGeneratedBackgroundFiles.length} 项)'.tl),
                        subtitle: Text('Used @size'.tlParams({'size': _formatBytes(details.autoGeneratedBackgroundBytes)})),
                        value: includeGeneratedBg,
                        onChanged: (v) => setState(() => includeGeneratedBg = v ?? false),
                      ),

                    if (details.userImportedBackgroundFiles.isNotEmpty)
                      CheckboxListTile(
                        dense: true,
                        title: Text('用户导入外部背景 (${details.userImportedBackgroundFiles.length} 项)'.tl),
                        subtitle: Text('Used @size'.tlParams({'size': _formatBytes(details.userImportedBackgroundBytes)})),
                        value: includeImportedBg,
                        onChanged: (v) => setState(() => includeImportedBg = v ?? false),
                      ),

                    if (details.imageFavoritesFiles.isNotEmpty)
                      CheckboxListTile(
                        dense: true,
                        title: Text('单页图片收藏原图 (${details.imageFavoritesFiles.length} 张)'.tl),
                        subtitle: Text('Used @size'.tlParams({'size': _formatBytes(details.imageFavoritesBytes)})),
                        value: includeImgFav,
                        onChanged: (v) => setState(() => includeImgFav = v ?? false),
                      ),

                    if (details.coverPath != null || details.associatedCoverFiles.isNotEmpty)
                      CheckboxListTile(
                        dense: true,
                        title: Text('漫画封面与网络收藏夹封面'.tl),
                        subtitle: Text('Used @size'.tlParams({'size': _formatBytes(details.associatedCoverBytes)})),
                        value: includeCovers,
                        onChanged: (v) => setState(() => includeCovers = v ?? false),
                      ),

                    CheckboxListTile(
                      dense: true,
                      title: Text('包含结构化元数据 (ComicInfo.xml / metadata.json)'.tl),
                      subtitle: Text('保留漫画标题、作者、标签与章节对应表'.tl),
                      value: includeMeta,
                      onChanged: (v) => setState(() => includeMeta = v ?? false),
                    ),

                    const Divider(height: 24),
                    Text(
                      '打包输出格式：'.tl,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () => setState(() => formatAsCbz = false),
                            child: Row(
                              children: [
                                Radio<bool>(
                                  value: false,
                                  // ignore: deprecated_member_use
                                  groupValue: formatAsCbz,
                                  // ignore: deprecated_member_use
                                  onChanged: (v) => setState(() => formatAsCbz = v ?? false),
                                ),
                                Text('ZIP (目录归档)'.tl, style: TextStyle(fontSize: 12)),
                              ],
                            ),
                          ),
                        ),
                        Expanded(
                          child: InkWell(
                            onTap: () => setState(() => formatAsCbz = true),
                            child: Row(
                              children: [
                                Radio<bool>(
                                  value: true,
                                  // ignore: deprecated_member_use
                                  groupValue: formatAsCbz,
                                  // ignore: deprecated_member_use
                                  onChanged: (v) => setState(() => formatAsCbz = v ?? true),
                                ),
                                Text('CBZ (漫画书)'.tl, style: TextStyle(fontSize: 12)),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text('取消'.tl),
              ),
              FilledButton.icon(
                icon: const Icon(Icons.file_download, size: 18),
                label: Text('开始导出'.tl),
                onPressed: !hasAny
                    ? null
                    : () {
                        Navigator.of(ctx).pop();
                        final options = ComicExportOptions(
                          includeDownloadedChapters: includeChapters,
                          includeReadingCache: includeReadingCache,
                          includeCapturedBackgrounds: includeCapturedBg,
                          includeAutoGeneratedBackgrounds: includeGeneratedBg,
                          includeUserImportedBackgrounds: includeImportedBg,
                          includeImageFavorites: includeImgFav,
                          includeCovers: includeCovers,
                          includeMetadata: includeMeta,
                          formatAsCbz: formatAsCbz,
                        );
                        onConfirm(options);
                      },
              ),
            ],
          );
        },
      );
    },
  );
}
