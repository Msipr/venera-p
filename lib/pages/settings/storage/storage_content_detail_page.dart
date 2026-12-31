import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../../foundation/storage/storage_cache_conversion_service.dart';
import '../../../../foundation/storage/storage_deletion_service.dart';
import '../../../../foundation/storage/storage_export_service.dart';
import '../../../../foundation/storage/storage_manager.dart';
import '../../../../foundation/storage/storage_metadata_resolver.dart';
import '../../../../foundation/storage/storage_models.dart';
import '../../../../foundation/storage/storage_scanner.dart';
import '../../../../utils/io.dart';
import '../../../../utils/translations.dart';
import '../../../../foundation/comic_type.dart';
import '../../../../foundation/local.dart';
import 'storage_file_browser_page.dart';
import 'widgets/storage_export_dialogs.dart';
import 'widgets/storage_preview_dialog.dart';
import 'widgets/storage_reading_chapter_card.dart';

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

enum ContentDetailType { comic, database }

/// Level 3: Content Object Detail Page (Comics chapters & SQLite table schemas).
class StorageContentDetailPage extends StatefulWidget {
  final ContentDetailType type;
  final String title;
  final String? subTitle;
  final String mainPath;
  final int totalBytes;
  final int fileCount;
  final String? coverPath;
  final SQLiteDatabaseGroup? dbGroup;
  final String? comicId;
  final String? sourceKey;

  const StorageContentDetailPage({
    super.key,
    required this.type,
    required this.title,
    this.subTitle,
    required this.mainPath,
    this.totalBytes = 0,
    this.fileCount = 0,
    this.coverPath,
    this.dbGroup,
    this.comicId,
    this.sourceKey,
  });

  @override
  State<StorageContentDetailPage> createState() => _StorageContentDetailPageState();
}

class _StorageContentDetailPageState extends State<StorageContentDetailPage> {
  bool _isLoading = true;
  String? _errorMessage;
  SingleComicStorageDetails? _comicDetails;
  List<SqliteTableSummary> _dbTables = [];
  int _loadDetailsGeneration = 0;
  final Set<String> _expandedChapterIds = {};
  final Map<String, int> _chapterVisibleCounts = {};

  @override
  void initState() {
    super.initState();
    _loadDetails();
  }

  @override
  void didUpdateWidget(covariant StorageContentDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.comicId != widget.comicId ||
        oldWidget.sourceKey != widget.sourceKey ||
        oldWidget.mainPath != widget.mainPath ||
        oldWidget.type != widget.type) {
      _loadDetails();
    }
  }

  @visibleForTesting
  Future<void> loadDetails({bool silent = false}) => _loadDetails(silent: silent);

  Future<void> _loadDetails({bool silent = false}) async {
    final generation = ++_loadDetailsGeneration;

    if (!silent) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      if (widget.type == ContentDetailType.comic) {
        final details = await StorageMetadataResolver.resolveSingleComicDetails(
          widget.mainPath,
          comicDirectoryName: widget.subTitle,
          comicId: widget.comicId,
          sourceKey: widget.sourceKey,
          title: widget.title,
        );
        if (!mounted || generation != _loadDetailsGeneration) return;
        setState(() {
          _isLoading = false;
          _errorMessage = null;
          _comicDetails = details;

          final validEids = details.readingChapters.map((c) => c.chapterEid).toSet();
          _expandedChapterIds.retainAll(validEids);
          _chapterVisibleCounts.removeWhere((eid, _) => !validEids.contains(eid));
        });
      } else {
        final tables = await StorageDirectoryReader.inspectSqliteTables(widget.mainPath);
        if (!mounted || generation != _loadDetailsGeneration) return;
        setState(() {
          _isLoading = false;
          _errorMessage = null;
          _dbTables = tables;
        });
      }
    } catch (e) {
      if (!mounted || generation != _loadDetailsGeneration) return;
      setState(() {
        if (!silent) {
          _isLoading = false;
          _errorMessage = e.toString();
        }
      });
      if (silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('刷新存储详情失败: $e'.tl)),
        );
      }
    }
  }

  void _toggleChapterExpand(String chapterEid) {
    setState(() {
      if (_expandedChapterIds.contains(chapterEid)) {
        _expandedChapterIds.remove(chapterEid);
      } else {
        _expandedChapterIds.add(chapterEid);
        _chapterVisibleCounts.putIfAbsent(chapterEid, () => 30);
      }
    });
  }

  void _loadMoreChapterSlices(String chapterEid, int totalFiles) {
    setState(() {
      final current = _chapterVisibleCounts[chapterEid] ?? 30;
      _chapterVisibleCounts[chapterEid] = (current + 30).clamp(0, totalFiles);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (_isLoading) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_errorMessage != null) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 48, color: Colors.orange),
                const SizedBox(height: 12),
                Text(
                  '无法加载存储详情'.tl,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  _errorMessage!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 16),
                FilledButton.tonal(
                  onPressed: _loadDetails,
                  child: Text('重试'.tl),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final chapters = _comicDetails?.chapters ?? [];

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (widget.type == ContentDetailType.comic && _comicDetails != null && (chapters.isNotEmpty || _comicDetails!.rootLooseFiles > 0))
            IconButton(
              icon: const Icon(Icons.drive_file_move_outlined),
              tooltip: '导出漫画'.tl,
              onPressed: () => _handleExportComic(_comicDetails!),
            ),
          if (widget.type == ContentDetailType.database)
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              tooltip: '数据库导出'.tl,
              onSelected: (val) {
                if (val == 'vacuum') {
                  _handleExportDatabaseVacuum();
                } else if (val == 'csv') {
                  _handleExportHistoryData(true);
                } else if (val == 'json') {
                  _handleExportHistoryData(false);
                }
              },
              itemBuilder: (ctx) => [
                PopupMenuItem(
                  value: 'vacuum',
                  child: Text('导出一致性快照 (VACUUM)'.tl),
                ),
                if (widget.mainPath.endsWith('history.db') || widget.mainPath.endsWith('events.db')) ...[
                  PopupMenuItem(
                    value: 'csv',
                    child: Text('导出阅读数据为 CSV'.tl),
                  ),
                  PopupMenuItem(
                    value: 'json',
                    child: Text('导出阅读数据为 JSON'.tl),
                  ),
                ],
              ],
            ),
          if ((widget.type == ContentDetailType.comic && ((widget.mainPath.isNotEmpty && Directory(widget.mainPath).existsSync()) || (_comicDetails?.fullPath.isNotEmpty == true && Directory(_comicDetails!.fullPath).existsSync()))) ||
              (widget.type == ContentDetailType.database && File(widget.mainPath).existsSync()))
            IconButton(
              icon: const Icon(Icons.folder_open),
              tooltip: '在文件浏览器中查看'.tl,
              onPressed: () async {
                final dirPath = widget.type == ContentDetailType.comic
                    ? (widget.mainPath.isNotEmpty && Directory(widget.mainPath).existsSync()
                        ? widget.mainPath
                        : _comicDetails!.fullPath)
                    : File(widget.mainPath).parent.path;
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => StorageFileBrowserPage(
                      title: widget.title,
                      directoryPath: dirPath,
                      categoryId: widget.type == ContentDetailType.comic
                          ? 'local_comics'
                          : 'databases',
                    ),
                  ),
                );
                if (mounted) {
                  _loadDetails(silent: true);
                }
              },
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildHeaderCard(context),
          const SizedBox(height: 16),
          if (widget.type == ContentDetailType.comic) ...[
            // --- Group 1: Local Downloaded Chapters (Protected) ---
            if (chapters.isNotEmpty) ...[
              Text(
                '已下载章节 (${chapters.length} 话)'.tl,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              ...chapters.map((ch) {
                return Card(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  child: ListTile(
                    leading: const Icon(Icons.menu_book, color: Colors.teal),
                    title: Text(ch.chapterTitle, style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text(
                      '${'@count images'.tlParams({'count': ch.pageCount})} | ${_formatBytes(ch.totalBytes)}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        PopupMenuButton<String>(
                          icon: const Icon(Icons.drive_file_move_outlined, size: 20),
                          tooltip: '导出此章节'.tl,
                          onSelected: (fmt) => _handleExportChapter(ch, fmt == 'cbz'),
                          itemBuilder: (ctx) => [
                            PopupMenuItem(value: 'cbz', child: Text('导出为 CBZ'.tl)),
                            PopupMenuItem(value: 'zip', child: Text('导出为 ZIP'.tl)),
                          ],
                        ),
                        const Icon(Icons.chevron_right),
                      ],
                    ),
                    onTap: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => StorageFileBrowserPage(
                            title: '${widget.title} - ${ch.chapterTitle}',
                            directoryPath: ch.fullPath,
                            categoryId: 'local_comics',
                            initialGridMode: true,
                          ),
                        ),
                      );
                      if (mounted) {
                        _loadDetails(silent: true);
                      }
                    },
                  ),
                );
              }),
            ],

            // --- Group 2: Online Reading Cache Chapter Management (RenewableCache) ---
            if (_comicDetails != null && _comicDetails!.readingChapters.isNotEmpty) ...[
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '在线阅读缓存 · 章节管理 (${_comicDetails!.readingChapters.length} 话)'.tl,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '共 ${_comicDetails!.readingCacheFiles.length} 个正文切片 | ${_formatBytes(_comicDetails!.readingCacheBytes)}'.tl,
                          style: TextStyle(fontSize: 11, color: colorScheme.outline),
                        ),
                      ],
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                        ),
                        icon: const Icon(Icons.download_for_offline, size: 16),
                        label: Text('全本转本地'.tl, style: const TextStyle(fontSize: 12)),
                        onPressed: _handleConvertToLocalComic,
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        icon: const Icon(Icons.delete_sweep_outlined, color: Colors.redAccent, size: 20),
                        tooltip: '清理整本在线缓存'.tl,
                        onPressed: _handleClearReadingCache,
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ..._comicDetails!.readingChapters.map((grp) {
                final isDownloaded = chapters.any((c) =>
                    c.chapterId == grp.chapterEid ||
                    (grp.chapterTitle != null && c.chapterTitle == grp.chapterTitle));
                return StorageReadingChapterCard(
                  key: ValueKey(grp.chapterEid),
                  group: grp,
                  isAlreadyDownloadedLocally: isDownloaded,
                  isExpanded: _expandedChapterIds.contains(grp.chapterEid),
                  visibleSliceCount: _chapterVisibleCounts[grp.chapterEid] ?? 30,
                  onToggleExpand: () => _toggleChapterExpand(grp.chapterEid),
                  onLoadMoreSlices: () => _loadMoreChapterSlices(grp.chapterEid, grp.files.length),
                  onConvertToLocal: () => _handleConvertSingleChapter(grp),
                  onDeleteCache: () => _handleDeleteSingleChapterCache(grp),
                );
              }),
            ],

            // --- Group 3: Renewable Covers and Thumbnails ---
            if (_comicDetails != null && _comicDetails!.associatedCoverFiles.isNotEmpty) ...[
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '封面与预览缩略图'.tl,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '可再生缓存 | ${_formatBytes(_comicDetails!.associatedCoverBytes)}'.tl,
                        style: TextStyle(fontSize: 11, color: colorScheme.outline),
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
                    onPressed: _handleClearCoverCache,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Card(
                child: Column(
                  children: _comicDetails!.associatedCoverFiles.map((f) {
                    return ListTile(
                      dense: true,
                      leading: const Icon(Icons.photo_library_outlined, color: Colors.purple),
                      title: Text(f.name, style: const TextStyle(fontSize: 12)),
                      subtitle: Text(f.purposeDescription ?? '网络封面缩略图缓存'.tl, style: const TextStyle(fontSize: 10)),
                      trailing: Text(_formatBytes(f.bytes), style: const TextStyle(fontSize: 11)),
                      onTap: () => showImagePreviewDialog(context, filePath: f.path, title: f.name),
                    );
                  }).toList(),
                ),
              ),
            ],

            // --- Group 4: Backgrounds, Image Favorites & Root Loose Files ---
            if (_comicDetails != null && _comicDetails!.hasAnyBackgrounds) ...[
              const SizedBox(height: 16),
              Text(
                '漫画详情背景 (${_comicDetails!.capturedBackgroundFiles.length + _comicDetails!.autoGeneratedBackgroundFiles.length + _comicDetails!.userImportedBackgroundFiles.length} 项)'.tl,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                '包含截屏抓取原图、自动生成封面背景及裁剪切片，占用 ${_formatBytes(_comicDetails!.totalBackgroundBytes)}'.tl,
                style: TextStyle(fontSize: 11, color: colorScheme.outline),
              ),
              const SizedBox(height: 8),
              Card(
                child: ExpansionTile(
                  leading: const Icon(Icons.wallpaper, color: Colors.purple),
                  title: Text('背景资产明细'.tl, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(
                    '原图与切片独立统计 | ${_formatBytes(_comicDetails!.totalBackgroundBytes)}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  children: [
                    ..._comicDetails!.capturedBackgroundFiles.map((f) => ListTile(
                          dense: true,
                          leading: const Icon(Icons.crop_original, size: 20, color: Colors.purple),
                          title: Text(f.name, style: const TextStyle(fontSize: 12)),
                          subtitle: Text(f.purposeDescription ?? '截屏抓取背景'.tl, style: const TextStyle(fontSize: 10)),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_formatBytes(f.bytes), style: const TextStyle(fontSize: 11)),
                              const SizedBox(width: 4),
                              if (f.name.startsWith('cache_'))
                                IconButton(
                                  icon: const Icon(Icons.crop, size: 18, color: Colors.orange),
                                  tooltip: '清理裁剪切片'.tl,
                                  onPressed: () => _handleDeleteBgCropSlice(f),
                                )
                              else
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.grey.withValues(alpha: 0.2),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text('受保护原图'.tl, style: const TextStyle(fontSize: 9, color: Colors.grey)),
                                ),
                            ],
                          ),
                          onTap: () => showImagePreviewDialog(context, filePath: f.path, title: f.name),
                        )),
                    ..._comicDetails!.autoGeneratedBackgroundFiles.map((f) => ListTile(
                          dense: true,
                          leading: const Icon(Icons.auto_awesome, size: 20, color: Colors.amber),
                          title: Text(f.name, style: const TextStyle(fontSize: 12)),
                          subtitle: Text(f.purposeDescription ?? '系统生成封面背景'.tl, style: const TextStyle(fontSize: 10)),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_formatBytes(f.bytes), style: const TextStyle(fontSize: 11)),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, size: 18, color: Colors.redAccent),
                                tooltip: '删除自动背景'.tl,
                                onPressed: () => _handleDeleteAutoBg(f),
                              ),
                            ],
                          ),
                          onTap: () => showImagePreviewDialog(context, filePath: f.path, title: f.name),
                        )),
                    ..._comicDetails!.userImportedBackgroundFiles.map((f) => ListTile(
                          dense: true,
                          leading: const Icon(Icons.file_upload, size: 20, color: Colors.indigo),
                          title: Text(f.name, style: const TextStyle(fontSize: 12)),
                          subtitle: Text(f.purposeDescription ?? '用户导入背景'.tl, style: const TextStyle(fontSize: 10)),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_formatBytes(f.bytes), style: const TextStyle(fontSize: 11)),
                              const SizedBox(width: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.grey.withValues(alpha: 0.2),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text('受保护原图'.tl, style: const TextStyle(fontSize: 9, color: Colors.grey)),
                              ),
                            ],
                          ),
                          onTap: () => showImagePreviewDialog(context, filePath: f.path, title: f.name),
                        )),
                  ],
                ),
              ),
            ],
            if (_comicDetails != null && _comicDetails!.imageFavoritesFiles.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                '单页图片收藏原图 (${_comicDetails!.imageFavoritesFiles.length} 张)'.tl,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                '在阅读时主动收藏的高清原图切片，占用 ${_formatBytes(_comicDetails!.imageFavoritesBytes)}'.tl,
                style: TextStyle(fontSize: 11, color: colorScheme.outline),
              ),
              const SizedBox(height: 8),
              Card(
                child: ExpansionTile(
                  leading: const Icon(Icons.favorite, color: Colors.redAccent),
                  title: Text('单页收藏原图明细'.tl, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(
                    '${'@count original images'.tlParams({'count': _comicDetails!.imageFavoritesFiles.length})} | ${_formatBytes(_comicDetails!.imageFavoritesBytes)}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  children: _comicDetails!.imageFavoritesFiles.map((f) {
                    return ListTile(
                      dense: true,
                      leading: const Icon(Icons.photo, size: 20, color: Colors.redAccent),
                      title: Text(f.name, style: const TextStyle(fontSize: 12)),
                      trailing: Text(_formatBytes(f.bytes), style: const TextStyle(fontSize: 11)),
                      onTap: () => showImagePreviewDialog(context, filePath: f.path, title: f.name),
                    );
                  }).toList(),
                ),
              ),
            ],
            if (_comicDetails != null && _comicDetails!.rootLooseFiles > 0) ...[
              const SizedBox(height: 16),
              Text(
                '根目录散落文件 (${_comicDetails!.rootLooseFiles} 个)'.tl,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                '未分入章节的独立文件（如封面图片、元数据等），占用 ${_formatBytes(_comicDetails!.rootLooseBytes)}'.tl,
                style: TextStyle(fontSize: 11, color: colorScheme.outline),
              ),
              const SizedBox(height: 8),
              Card(
                margin: const EdgeInsets.symmetric(vertical: 4),
                child: ExpansionTile(
                  leading: const Icon(Icons.insert_drive_file_outlined, color: Colors.blueGrey),
                  title: Text('根目录文件明细'.tl, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(
                    '${'@count loose files'.tlParams({'count': _comicDetails!.rootLooseFiles})} | ${_formatBytes(_comicDetails!.rootLooseBytes)}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  children: _comicDetails!.rootLooseFileList.map((f) {
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        f.isImage ? Icons.image_outlined : Icons.description_outlined,
                        size: 20,
                        color: f.isImage ? Colors.teal : Colors.blueGrey,
                      ),
                      title: Text(f.name, style: const TextStyle(fontSize: 12)),
                      trailing: Text(_formatBytes(f.bytes), style: const TextStyle(fontSize: 11)),
                      onTap: () {
                        if (f.isImage) {
                          showImagePreviewDialog(context, filePath: f.path, title: f.name);
                        } else if (f.isText) {
                          showTextPreviewDialog(context, filePath: f.path, title: f.name);
                        } else {
                          showFileDetailsBottomSheet(context, item: f);
                        }
                      },
                    );
                  }).toList(),
                ),
              ),
            ],
            if (widget.type == ContentDetailType.comic &&
                chapters.isEmpty &&
                (_comicDetails?.readingChapters.isEmpty ?? true) &&
                (_comicDetails?.associatedCoverFiles.isEmpty ?? true) &&
                !(_comicDetails?.hasAnyBackgrounds ?? false) &&
                (_comicDetails?.imageFavoritesFiles.isEmpty ?? true) &&
                (_comicDetails?.rootLooseFiles ?? 0) == 0) ...[
              const SizedBox(height: 24),
              Card(
                elevation: 0,
                color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: colorScheme.outlineVariant.withValues(alpha: 0.4)),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.check_circle_outline, size: 48, color: colorScheme.outline),
                        const SizedBox(height: 12),
                        Text(
                          '该漫画无任何本地或缓存存储占用'.tl,
                          style: TextStyle(fontSize: 14, color: colorScheme.outline),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ] else ...[
                  Text(
                    '数据库表结构 (${_dbTables.length} 张业务表)'.tl,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '严格只读浏览，点击任意表可查看前 50 条记录及分页'.tl,
                    style: TextStyle(fontSize: 11, color: colorScheme.outline),
                  ),
                  const SizedBox(height: 8),
                  if (_dbTables.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Center(
                          child: Text('无可用表或数据库未创建表结构'.tl),
                        ),
                      ),
                    )
                  else
                    ..._dbTables.map((tbl) {
                      return Card(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        child: ListTile(
                          leading: const Icon(Icons.table_chart, color: Colors.green),
                          title: Text(tbl.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Text(
                            '${tbl.rowCount} 行记录 | ${tbl.columnCount} 个字段 (${tbl.columnNames.take(3).join(', ')}...)'.tl,
                            style: const TextStyle(fontSize: 12),
                          ),
                          trailing: const Icon(Icons.open_in_new, size: 18),
                          onTap: () {
                            showSqliteTableDialog(
                              context,
                              dbPath: widget.mainPath,
                              tableName: tbl.name,
                            );
                          },
                        ),
                      );
                    }),
                ],
              ],
            ),
    );
  }

  Widget _buildHeaderCard(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final totalBytes = _comicDetails?.totalBytes ?? widget.totalBytes;
    final fileCount = _comicDetails?.totalFiles ?? widget.fileCount;
    final imageCount = _comicDetails?.imageCount;
    final coverPath = _comicDetails?.coverPath ?? widget.coverPath;
    final hasValidCover = coverPath != null && File(coverPath).existsSync();

    final isComic = widget.type == ContentDetailType.comic;
    final totalAssociated = _comicDetails?.associatedTotalBytes ?? totalBytes;

    final segments = <_DetailCompositionSegment>[];
    if (isComic && _comicDetails != null && totalAssociated > 0) {
      if (_comicDetails!.readingCacheBytes > 0) {
        segments.add(_DetailCompositionSegment(
          name: '在线缓存'.tl,
          bytes: _comicDetails!.readingCacheBytes,
          color: Colors.blue,
          isReclaimable: true,
        ));
      }
      if (_comicDetails!.totalBytes > 0) {
        segments.add(_DetailCompositionSegment(
          name: '下载章节'.tl,
          bytes: _comicDetails!.totalBytes,
          color: Colors.teal,
          isReclaimable: false,
        ));
      }
      if (_comicDetails!.associatedCoverBytes > 0) {
        segments.add(_DetailCompositionSegment(
          name: '封面与预览'.tl,
          bytes: _comicDetails!.associatedCoverBytes,
          color: Colors.purple,
          isReclaimable: true,
        ));
      }
      final mediaBytes = _comicDetails!.totalBackgroundBytes + _comicDetails!.imageFavoritesBytes;
      if (mediaBytes > 0) {
        segments.add(_DetailCompositionSegment(
          name: '背景、收藏等'.tl,
          bytes: mediaBytes,
          color: Colors.amber.shade700,
          isReclaimable: false,
        ));
      }
    }

    return Card(
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InkWell(
                  onTap: isComic ? () => _previewCover(context) : null,
                  borderRadius: BorderRadius.circular(8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: hasValidCover
                        ? Image(
                            image: ResizeImage.resizeIfNeeded(
                              200,
                              200,
                              FileImage(File(coverPath)),
                            ),
                            width: 80,
                            height: 110,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) => Container(
                              width: 80,
                              height: 110,
                              color: Colors.grey.withValues(alpha: 0.3),
                              child: const Icon(Icons.broken_image),
                            ),
                          )
                        : Container(
                            width: 80,
                            height: 110,
                            decoration: BoxDecoration(
                              color: colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              isComic ? Icons.photo_library : Icons.storage,
                              size: 40,
                              color: colorScheme.primary,
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      if (widget.subTitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          widget.subTitle!,
                          style: TextStyle(fontSize: 12, color: colorScheme.outline),
                        ),
                      ],
                      const SizedBox(height: 8),
                      if (isComic) ...[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              _formatBytes(totalAssociated),
                              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '关联存储总占用'.tl,
                              style: TextStyle(fontSize: 11, color: colorScheme.outline),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '物理路径: ${widget.mainPath.isNotEmpty ? widget.mainPath : (_comicDetails?.fullPath.isNotEmpty == true ? _comicDetails!.fullPath : "未下载到本地 (仅在线缓存)".tl)}',
                          style: TextStyle(fontSize: 10, color: colorScheme.outline),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ] else ...[
                        Text(
                          imageCount != null
                              ? '下载目录: ${_formatBytes(totalBytes)} (${'@count files'.tlParams({'count': fileCount})}，含 $imageCount 张图片)'.tl
                              : '下载目录: ${_formatBytes(totalBytes)} (${'@count files'.tlParams({'count': fileCount})})'.tl,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '物理路径: ${widget.mainPath}',
                          style: TextStyle(fontSize: 10, color: colorScheme.outline),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (widget.dbGroup != null && widget.dbGroup!.companionFiles.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            '伴生文件: ${widget.dbGroup!.companionFiles.entries.map((e) => "${e.key} (${_formatBytes(e.value)})").join(", ")}'.tl,
                            style: const TextStyle(fontSize: 10, color: Colors.indigo),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (segments.isNotEmpty) ...[
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: SizedBox(
                  height: 8,
                  child: Row(
                    children: segments.map((seg) {
                      final flex = ((seg.bytes / totalAssociated) * 1000).round();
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
                              color: seg.isReclaimable ? Colors.blue.shade700 : Colors.teal.shade700,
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
          ],
        ),
      ),
    );
  }

  void _handleExportComic(SingleComicStorageDetails details) {
    showComicExportOptionsDialog(
      context,
      details: details,
      onConfirm: (options) async {
        final cancelToken = StorageCancelToken();
        final controller = showExportProgressDialog(
          context,
          title: '正在导出漫画: ${details.title}',
          cancelToken: cancelToken,
        );

        try {
          await StorageExportService.exportComicStructured(
            details: details,
            options: options,
            cancelToken: cancelToken,
            onProgress: controller.update,
          );
          controller.close();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('漫画导出成功'.tl)),
            );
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
    );
  }

  void _handleExportChapter(ComicChapterStorageSummary chapter, bool asCbz) async {
    final cancelToken = StorageCancelToken();
    final controller = showExportProgressDialog(
      context,
      title: '正在导出章节: ${chapter.chapterTitle}',
      cancelToken: cancelToken,
    );

    try {
      await StorageExportService.exportChapter(
        comicTitle: _comicDetails?.title ?? widget.title,
        chapter: chapter,
        asCbz: asCbz,
        cancelToken: cancelToken,
        onProgress: controller.update,
      );
      controller.close();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('章节导出成功'.tl)),
        );
      }
    } catch (e) {
      controller.close();
      if (mounted && e is! StorageExportCancelledException) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('章节导出失败: $e'.tl)),
        );
      }
    }
  }

  void _handleExportDatabaseVacuum() async {
    final cancelToken = StorageCancelToken();
    final dbName = p.basenameWithoutExtension(widget.mainPath);
    final controller = showExportProgressDialog(
      context,
      title: '正在生成 $dbName 一致性快照',
      cancelToken: cancelToken,
    );

    try {
      await StorageExportService.exportSqliteBackup(
        sourceDbPath: widget.mainPath,
        dbName: dbName,
        cancelToken: cancelToken,
        onProgress: controller.update,
      );
      controller.close();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('数据库一致性快照备份成功'.tl)),
        );
      }
    } catch (e) {
      controller.close();
      if (mounted && e is! StorageExportCancelledException) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('备份失败: $e'.tl)),
        );
      }
    }
  }

  void _handleExportHistoryData(bool asCsv) async {
    final cancelToken = StorageCancelToken();
    final fmt = asCsv ? 'CSV' : 'JSON';
    final controller = showExportProgressDialog(
      context,
      title: '正在导出阅读数据 ($fmt)',
      cancelToken: cancelToken,
    );

    try {
      await StorageExportService.exportReadingHistoryAndEvents(
        asCsv: asCsv,
        cancelToken: cancelToken,
        onProgress: controller.update,
      );
      controller.close();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('阅读数据导出成功'.tl)),
        );
      }
    } catch (e) {
      controller.close();
      if (mounted && e is! StorageExportCancelledException) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导出失败: $e'.tl)),
        );
      }
    }
  }

  void _handleClearReadingCache() async {
    final details = _comicDetails;
    if (details == null) return;
    final sourceKey = details.sourceKey ?? widget.sourceKey;
    final comicId = details.comicId ?? widget.comicId;
    if (sourceKey == null || comicId == null) return;

    if (ActiveTaskTracker.isComicReading(sourceKey, comicId)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('该漫画当前正在阅读中，受活跃任务保护，禁止删除正文缓存'.tl)),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (ctx) => AlertDialog(
        title: Text('清理在线阅读缓存'.tl),
        content: Text('确定要清理该漫画的 ${details.readingCacheFiles.length} 个正文缓存切片（${_formatBytes(details.readingCacheBytes)}）吗？\n清理后再次阅读时会自动按需重新请求。'.tl),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消'.tl),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('确认清理'.tl),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final result = await StorageDeletionService.deleteComicReadingCache(
      sourceKey: sourceKey,
      comicId: comicId,
    );

    if (mounted) {
      if (result.success) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已清理 ${result.deletedFiles} 个缓存切片，释放 ${_formatBytes(result.deletedBytes)}'.tl)),
        );
        StorageManager().invalidateUnifiedComicEntities();
        await StorageManager().scan();
        await _loadDetails(silent: true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('清理失败: ${result.failures.firstOrNull?.reason ?? ""}'.tl)),
        );
      }
    }
  }

  void _handleDeleteAutoBg(StorageFileItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (ctx) => AlertDialog(
        title: Text('删除默认封面背景'.tl),
        content: Text('确定要删除自动生成的默认封面背景吗？'.tl),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消'.tl),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('确认删除'.tl),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final result = await StorageDeletionService.deleteAutoGeneratedBackgrounds(items: [item]);
    if (mounted) {
      if (result.success) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已删除默认背景，释放 ${_formatBytes(result.deletedBytes)}'.tl)),
        );
        StorageManager().invalidateUnifiedComicEntities();
        await StorageManager().scan();
        await _loadDetails(silent: true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('删除失败: ${result.failures.firstOrNull?.reason ?? ""}'.tl)),
        );
      }
    }
  }

  void _handleDeleteBgCropSlice(StorageFileItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (ctx) => AlertDialog(
        title: Text('清理背景裁剪切片'.tl),
        content: Text('确定要删除背景裁剪切片吗？原始背景原图将完整保留。'.tl),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消'.tl),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('确认清理'.tl),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final result = await StorageDeletionService.deleteBackgroundCropSlices(items: [item]);
    if (mounted) {
      if (result.success) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已清理切片缓存，释放 ${_formatBytes(result.deletedBytes)}'.tl)),
        );
        StorageManager().invalidateUnifiedComicEntities();
        await StorageManager().scan();
        await _loadDetails(silent: true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('清理失败: ${result.failures.firstOrNull?.reason ?? ""}'.tl)),
        );
      }
    }
  }

  Future<void> _handleConvertToLocalComic() async {
    final details = _comicDetails;
    final sourceKey = details?.sourceKey ?? widget.sourceKey;
    final comicId = details?.comicId ?? widget.comicId;

    if (sourceKey == null || comicId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('无法识别漫画源或漫画ID，无法转换为本地漫画'.tl)),
      );
      return;
    }

    if (StorageResourceLeaseManager.isConversionLeaseHeld(sourceKey, comicId)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('该漫画正在进行转换任务，请勿重复操作'.tl)),
      );
      return;
    }

    if (StorageResourceLeaseManager.isComicDeleteLeaseHeld(sourceKey, comicId) ||
        StorageResourceLeaseManager.isGlobalWipeLeaseHeld) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('该漫画或系统正在执行清理任务，暂无法进行转换'.tl)),
      );
      return;
    }

    // 1. Show confirmation & chapter selection dialog (useRootNavigator: false)
    final cachedChapters = <String>{};
    for (final f in details?.readingCacheFiles ?? <StorageFileItem>[]) {
      if (f.chapterId != null && f.chapterId!.isNotEmpty) {
        cachedChapters.add(f.chapterId!);
      }
    }

    bool convertAllChapters = true;
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return AlertDialog(
            title: Text('转为本地漫画（复用缓存补全）'.tl),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '将对齐官方页序，复用本地缓存切片，并通过网络补全缺失页。原在线缓存不会被删除。'.tl,
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 12),
                if (cachedChapters.isNotEmpty) ...[
                  Text(
                    '检测到已缓存 ${cachedChapters.length} 个章节的正文切片。'.tl,
                    style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.outline),
                  ),
                  const SizedBox(height: 8),
                  RadioGroup<bool>(
                    groupValue: convertAllChapters,
                    onChanged: (val) {
                      if (val != null) {
                        setDialogState(() => convertAllChapters = val);
                      }
                    },
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        RadioListTile<bool>(
                          title: Text('全本对齐转换 (补全所有章节)'.tl, style: const TextStyle(fontSize: 13)),
                          value: true,
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                        RadioListTile<bool>(
                          title: Text('仅转换已有缓存的章节 (${cachedChapters.length} 话)'.tl, style: const TextStyle(fontSize: 13)),
                          value: false,
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ],
                    ),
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
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text('开始转换'.tl),
              ),
            ],
          );
        },
      ),
    );

    if (confirmed != true) return;

    // 2. Setup CancellationToken & Progress state
    final cancelToken = CancellationToken();
    final progressNotifier = ValueNotifier<ConversionProgress>(
      ConversionProgress(
        totalChapters: 1,
        currentChapterIndex: 0,
        chapterTitle: '正在准备...'.tl,
        currentPageIndex: 0,
        totalPagesInChapter: 0,
        cacheHitCount: 0,
        networkDownloadCount: 0,
        message: '正在准备章节数据...'.tl,
      ),
    );
    final isCancellingNotifier = ValueNotifier<bool>(false);

    bool isProgressDialogShowing = true;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: false,
      builder: (ctx) => _ConversionProgressDialog(
        progressNotifier: progressNotifier,
        isCancellingNotifier: isCancellingNotifier,
        isSingleChapter: false,
        onCancel: () {
          cancelToken.cancel();
          isCancellingNotifier.value = true;
        },
      ),
    ).then((_) {
      isProgressDialogShowing = false;
      progressNotifier.dispose();
      isCancellingNotifier.dispose();
    });

    // 3. Execute conversion
    final targetChapterIds = (!convertAllChapters && cachedChapters.isNotEmpty) ? cachedChapters.toList() : null;

    final result = await StorageCacheConversionService.convertComic(
      sourceKey: sourceKey,
      comicId: comicId,
      selectedChapterIds: targetChapterIds,
      cancellationToken: cancelToken,
      onProgress: (prog) {
        progressNotifier.value = prog;
      },
    );

    // Dismiss progress dialog
    if (mounted && isProgressDialogShowing) {
      isProgressDialogShowing = false;
      Navigator.of(context, rootNavigator: false).pop();
    }

    if (!mounted) return;

    // 4. Show Result Dialog (useRootNavigator: false)
    if (mounted) {
      final success = result.success;
      final successfulChapters = result.chapterDetails.where((c) => c.isSuccess).length;
      final totalChapters = result.chapterDetails.length;
      final totalPages = result.chapterDetails.fold<int>(0, (sum, c) => sum + c.totalPages);
      await showDialog<void>(
        context: context,
        useRootNavigator: false,
        builder: (ctx) => AlertDialog(
          title: Text(
            cancelToken.isCancelled
                ? '转换已取消'.tl
                : (success ? '转换完成'.tl : '转换未完全完成'.tl),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '总页数: $totalPages 页\n'
                '缓存复用: ${result.totalCacheHits} 页\n'
                '网络补全: ${result.totalNetworkDownloads} 页\n'
                '成功章节: $successfulChapters/$totalChapters\n'
                '漫画名称: ${result.comicTitle}',
                style: const TextStyle(fontSize: 13),
              ),
              if (result.errorMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  '说明: ${result.errorMessage}',
                  style: const TextStyle(fontSize: 11, color: Colors.orange),
                ),
              ],
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('知道了'.tl),
            ),
          ],
        ),
      );

      // Refresh page & StorageManager
      if (successfulChapters > 0) {
        StorageManager().invalidateUnifiedComicEntities();
        await StorageManager().scan();
        await _loadDetails(silent: true);
      }
    }
  }

  Future<void> _handleConvertSingleChapter(StorageChapterReadingCacheGroup group) async {
    final details = _comicDetails;
    final sourceKey = details?.sourceKey ?? widget.sourceKey;
    final comicId = details?.comicId ?? widget.comicId;

    if (sourceKey == null || comicId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('无法识别漫画源或漫画ID，无法转换为本地漫画'.tl)),
      );
      return;
    }

    if (StorageResourceLeaseManager.isConversionLeaseHeld(sourceKey, comicId)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('该漫画正在进行转换任务，请勿重复操作'.tl)),
      );
      return;
    }

    if (StorageResourceLeaseManager.isComicDeleteLeaseHeld(sourceKey, comicId) ||
        StorageResourceLeaseManager.isGlobalWipeLeaseHeld) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('该漫画或系统正在执行清理任务，暂无法进行转换'.tl)),
      );
      return;
    }

    final chapterName = group.dialogDisplayName;

    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (ctx) => AlertDialog(
        title: Text('转为本地漫画'.tl),
        content: Text(
          '确定将《${details?.title ?? widget.title}》的「$chapterName」转为本地下载吗？\n\n将复用已缓存的 ${group.cachedPages} 张切片，并通过网络补全缺失页面。原在线缓存不会被删除。'.tl,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消'.tl),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('开始转换'.tl),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final cancelToken = CancellationToken();
    final progressNotifier = ValueNotifier<ConversionProgress>(
      ConversionProgress(
        totalChapters: 1,
        currentChapterIndex: 0,
        chapterTitle: '正在准备...'.tl,
        currentPageIndex: 0,
        totalPagesInChapter: 0,
        cacheHitCount: 0,
        networkDownloadCount: 0,
        message: '正在准备章节数据...'.tl,
      ),
    );
    final isCancellingNotifier = ValueNotifier<bool>(false);

    bool isProgressDialogShowing = true;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: false,
      builder: (ctx) => _ConversionProgressDialog(
        progressNotifier: progressNotifier,
        isCancellingNotifier: isCancellingNotifier,
        isSingleChapter: true,
        defaultChapterName: chapterName,
        onCancel: () {
          cancelToken.cancel();
          isCancellingNotifier.value = true;
        },
      ),
    ).then((_) {
      isProgressDialogShowing = false;
      progressNotifier.dispose();
      isCancellingNotifier.dispose();
    });

    // CRITICAL: NEVER pass null or empty list. Strictly pass [group.chapterEid]
    final result = await StorageCacheConversionService.convertComic(
      sourceKey: sourceKey,
      comicId: comicId,
      selectedChapterIds: [group.chapterEid],
      cancellationToken: cancelToken,
      onProgress: (prog) {
        progressNotifier.value = prog;
      },
    );

    if (mounted && isProgressDialogShowing) {
      isProgressDialogShowing = false;
      Navigator.of(context, rootNavigator: false).pop();
    }

    if (!mounted) return;

    if (mounted) {
      final success = result.success;
      final successfulChapters = result.chapterDetails.where((c) => c.isSuccess).length;
      final totalPages = result.chapterDetails.fold<int>(0, (sum, c) => sum + c.totalPages);
      await showDialog<void>(
        context: context,
        useRootNavigator: false,
        builder: (ctx) => AlertDialog(
          title: Text(
            cancelToken.isCancelled
                ? '转换已取消'.tl
                : (success ? '转换完成'.tl : '转换未完全完成'.tl),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '总页数: $totalPages 页\n'
                '缓存复用: ${result.totalCacheHits} 页\n'
                '网络补全: ${result.totalNetworkDownloads} 页\n'
                '成功章节: $successfulChapters/${result.chapterDetails.length}\n'
                '漫画名称: ${result.comicTitle}',
                style: const TextStyle(fontSize: 13),
              ),
              if (result.errorMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  '说明: ${result.errorMessage}',
                  style: const TextStyle(fontSize: 11, color: Colors.orange),
                ),
              ],
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('知道了'.tl),
            ),
          ],
        ),
      );

      if (successfulChapters > 0) {
        StorageManager().invalidateUnifiedComicEntities();
        await StorageManager().scan();
        await _loadDetails(silent: true);
      }
    }
  }

  Future<void> _handleDeleteSingleChapterCache(StorageChapterReadingCacheGroup group) async {
    final details = _comicDetails;
    final sourceKey = details?.sourceKey ?? widget.sourceKey;
    final comicId = details?.comicId ?? widget.comicId;

    if (sourceKey == null || comicId == null) return;

    if (ActiveTaskTracker.isComicReading(sourceKey, comicId)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('该漫画当前正在阅读中，受活跃任务保护，禁止删除正文缓存'.tl)),
      );
      return;
    }

    final chapterName = group.dialogDisplayName;

    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (ctx) => AlertDialog(
        title: Text('清理章节缓存'.tl),
        content: Text('确定要清理「$chapterName」的 ${group.cachedPages} 个正文缓存切片（${_formatBytes(group.totalBytes)}）吗？\n清理后再次阅读时会自动按需重新请求。'.tl),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消'.tl),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('确认清理'.tl),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    // Strict rule: Unless there is reliable comic-level single episode evidence (e.g. LocalComic explicitly has chapters == null),
    // default to false (exact match on chapterEid) to protect multi-chapter comics.
    bool isSingleEp = false;
    try {
      final comic = LocalManager().find(comicId, ComicType.fromKey(sourceKey));
      if (comic != null && comic.chapters == null) {
        isSingleEp = true;
      }
    } catch (_) {}

    final result = await StorageDeletionService.deleteComicReadingCacheChapter(
      sourceKey: sourceKey,
      comicId: comicId,
      chapterEid: group.chapterEid,
      isSingleEpisode: isSingleEp,
    );

    if (mounted) {
      if (result.success) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已清理 ${result.deletedFiles} 个切片，释放 ${_formatBytes(result.deletedBytes)}'.tl)),
        );
        StorageManager().invalidateUnifiedComicEntities();
        await StorageManager().scan();
        await _loadDetails(silent: true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('清理失败: ${result.failures.firstOrNull?.reason ?? result.message}'.tl)),
        );
      }
    }
  }

  Future<void> _handleClearCoverCache() async {
    final details = _comicDetails;
    final sourceKey = details?.sourceKey ?? widget.sourceKey;
    final comicId = details?.comicId ?? widget.comicId;

    if (sourceKey == null || comicId == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (ctx) => AlertDialog(
        title: Text('清理封面缓存'.tl),
        content: Text('确定要清理该漫画的封面及缩略图缓存（${_formatBytes(details?.associatedCoverBytes ?? 0)}）吗？\n清理后再次浏览时会自动按需重新请求。'.tl),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('取消'.tl),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('确认清理'.tl),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final result = await StorageDeletionService.deleteComicCoverCache(
      sourceKey: sourceKey,
      comicId: comicId,
    );

    if (mounted) {
      if (result.success) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已清理 ${result.deletedFiles} 个封面缓存，释放 ${_formatBytes(result.deletedBytes)}'.tl)),
        );
        StorageManager().invalidateUnifiedComicEntities();
        await StorageManager().scan();
        await _loadDetails(silent: true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('清理失败: ${result.failures.firstOrNull?.reason ?? result.message}'.tl)),
        );
      }
    }
  }

  void _previewCover(BuildContext context) {
    final cover = _comicDetails?.coverPath ?? widget.coverPath;
    if (cover != null && File(cover).existsSync()) {
      showImagePreviewDialog(context, filePath: cover, title: widget.title);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('封面文件不存在或已清除'.tl)),
      );
    }
  }
}

class _DetailCompositionSegment {
  final String name;
  final int bytes;
  final Color color;
  final bool isReclaimable;

  _DetailCompositionSegment({
    required this.name,
    required this.bytes,
    required this.color,
    required this.isReclaimable,
  });
}

typedef _ConversionProgressDialog = ConversionProgressDialog;

@visibleForTesting
class ConversionProgressDialog extends StatelessWidget {
  final ValueNotifier<ConversionProgress> progressNotifier;
  final ValueNotifier<bool> isCancellingNotifier;
  final VoidCallback onCancel;
  final String? defaultChapterName;
  final bool isSingleChapter;

  const ConversionProgressDialog({
    super.key,
    required this.progressNotifier,
    required this.isCancellingNotifier,
    required this.onCancel,
    this.defaultChapterName,
    this.isSingleChapter = false,
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('正在转为本地漫画'.tl),
      content: ValueListenableBuilder<ConversionProgress>(
        valueListenable: progressNotifier,
        builder: (context, progress, _) {
          final double? progressValue = progress.totalPagesInChapter > 0
              ? (progress.currentPageIndex / progress.totalPagesInChapter).clamp(0.0, 1.0)
              : null;

          final String chapterHeader;
          if (isSingleChapter) {
            chapterHeader = progress.chapterTitle ?? defaultChapterName ?? '正在转换'.tl;
          } else {
            if (progress.totalChapters > 1) {
              final title = progress.chapterTitle ?? '正在转换'.tl;
              final chIdx = progress.currentChapterIndex.clamp(0, progress.totalChapters);
              chapterHeader = '$title ($chIdx/${progress.totalChapters})';
            } else {
              chapterHeader = progress.chapterTitle ?? defaultChapterName ?? '正在转换'.tl;
            }
          }

          final String pageDetailText;
          if (progress.totalPagesInChapter == 0) {
            pageDetailText = progress.message.isNotEmpty
                ? progress.message
                : '正在准备章节数据...'.tl;
          } else {
            pageDetailText =
                '已完成: ${progress.currentPageIndex}/${progress.totalPagesInChapter} 页\n'
                '缓存复用: ${progress.cacheHitCount} 页 | 网络补全: ${progress.networkDownloadCount} 页';
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                chapterHeader,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              LinearProgressIndicator(value: progressValue),
              const SizedBox(height: 12),
              Text(
                pageDetailText,
                style: const TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ],
          );
        },
      ),
      actions: [
        ValueListenableBuilder<bool>(
          valueListenable: isCancellingNotifier,
          builder: (context, isCancelling, _) {
            return TextButton(
              onPressed: isCancelling ? null : onCancel,
              child: Text(isCancelling ? '正在取消...'.tl : '取消'.tl),
            );
          },
        ),
      ],
    );
  }
}
