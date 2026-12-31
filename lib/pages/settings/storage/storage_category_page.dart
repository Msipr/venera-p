import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../../foundation/storage/storage_manager.dart';
import '../../../../foundation/storage/storage_models.dart';
import '../../../../utils/translations.dart';
import 'storage_content_detail_page.dart';
import 'storage_file_browser_page.dart';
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

enum StorageCategoryType {
  comics,
  cacheAndTemp,
  databases,
  mediaAssets,
  iosContainer,
  allFiles,
}

/// Level 2: Category Content Page.
class StorageCategoryPage extends StatefulWidget {
  final StorageCategoryType categoryType;
  final StorageScanSnapshot snapshot;

  const StorageCategoryPage({
    super.key,
    required this.categoryType,
    required this.snapshot,
  });

  @override
  State<StorageCategoryPage> createState() => _StorageCategoryPageState();
}

class _StorageCategoryPageState extends State<StorageCategoryPage> {
  String _searchKeyword = '';

  @override
  Widget build(BuildContext context) {
    final title = _getTitle();

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
      ),
      body: AnimatedBuilder(
        animation: StorageManager(),
        builder: (context, _) {
          final snapshot = StorageManager().snapshot ?? widget.snapshot;

          switch (widget.categoryType) {
            case StorageCategoryType.comics:
              return _buildComicsCategory(context, snapshot);
            case StorageCategoryType.cacheAndTemp:
              return _buildCacheAndTempCategory(context, snapshot);
            case StorageCategoryType.databases:
              return _buildDatabasesCategory(context, snapshot);
            case StorageCategoryType.mediaAssets:
              return _buildMediaAssetsCategory(context, snapshot);
            case StorageCategoryType.iosContainer:
              return _buildIosContainerCategory(context, snapshot);
            case StorageCategoryType.allFiles:
              return _buildAllFilesCategory(context, snapshot);
          }
        },
      ),
    );
  }

  String _getTitle() {
    switch (widget.categoryType) {
      case StorageCategoryType.comics:
        return '本地已下载漫画'.tl;
      case StorageCategoryType.cacheAndTemp:
        return '可再生缓存与临时文件'.tl;
      case StorageCategoryType.databases:
        return '数据库与用户记录'.tl;
      case StorageCategoryType.mediaAssets:
        return '封面、背景与收藏资产'.tl;
      case StorageCategoryType.iosContainer:
        return 'iOS 容器托管数据 (只读)'.tl;
      case StorageCategoryType.allFiles:
        return '全部物理文件浏览器'.tl;
    }
  }

  // --- 1. COMICS CATEGORY ---
  Widget _buildComicsCategory(BuildContext context, StorageScanSnapshot snapshot) {
    final localItem = snapshot.classifiedItems['local_comics'];
    if (localItem == null || localItem.subDetails.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.menu_book, size: 64, color: Colors.grey),
            const SizedBox(height: 12),
            Text('未扫描到已下载的本地漫画'.tl, style: const TextStyle(color: Colors.grey)),
          ],
        ),
      );
    }

    final comics = localItem.subDetails.where((sub) {
      if (sub.isRootLooseFiles) return false;
      if (_searchKeyword.isEmpty) return true;
      final query = _searchKeyword.toLowerCase();
      final title = (sub.title ?? '').toLowerCase();
      final name = sub.name.toLowerCase();
      return title.contains(query) || name.contains(query);
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: TextField(
            decoration: InputDecoration(
              hintText: '搜索漫画标题或目录名...'.tl,
              prefixIcon: const Icon(Icons.search),
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onChanged: (val) => setState(() => _searchKeyword = val.trim()),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: comics.length,
            itemBuilder: (ctx, index) {
              final comic = comics[index];

              // Try finding cover in comic directory
              String? coverPath;
              try {
                final cDir = Directory(comic.fullPath);
                if (cDir.existsSync()) {
                  for (final f in cDir.listSync(recursive: true)) {
                    if (f is File) {
                      final ext = p.extension(f.path).toLowerCase();
                      if (ext == '.jpg' || ext == '.jpeg' || ext == '.png' || ext == '.webp') {
                        coverPath = f.path;
                        break;
                      }
                    }
                  }
                }
              } catch (_) {}

              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: ListTile(
                  leading: coverPath != null
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image(
                            image: ResizeImage.resizeIfNeeded(
                              200,
                              200,
                              FileImage(File(coverPath)),
                            ),
                            width: 48,
                            height: 64,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) => Container(
                              width: 48,
                              height: 64,
                              color: Colors.grey.withValues(alpha: 0.3),
                              child: const Icon(Icons.menu_book, size: 24),
                            ),
                          ),
                        )
                      : Container(
                          width: 48,
                          height: 64,
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Icon(Icons.menu_book, size: 24, color: Colors.blue),
                        ),
                  title: Text(
                    comic.title ?? comic.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    '${comic.name}\n${'@count files'.tlParams({'count': comic.fileCount})} | ${_formatBytes(comic.bytes)}',
                    style: const TextStyle(fontSize: 11),
                  ),
                  isThreeLine: true,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => StorageContentDetailPage(
                          type: ContentDetailType.comic,
                          title: comic.title ?? comic.name,
                          subTitle: comic.name,
                          mainPath: comic.fullPath,
                          totalBytes: comic.bytes,
                          fileCount: comic.fileCount,
                          coverPath: coverPath,
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  // --- 2. CACHE & TEMP CATEGORY (BATCH 1) ---
  Widget _buildCacheAndTempCategory(BuildContext context, StorageScanSnapshot snapshot) {
    final netCache = snapshot.classifiedItems['network_image_cache'];
    final tabList = snapshot.classifiedItems['tab_list_cache'];
    final tempFiles = snapshot.classifiedItems['temp_transfer_files'];
    final logFiles = snapshot.classifiedItems['log_files'];
    final webview = snapshot.classifiedItems['webview_runtime'];
    final metaCache = snapshot.classifiedItems['comic_meta_cache.db'];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildCacheItemTile(
          context,
          id: 'network_image_cache',
          title: '网络图片与缩略图缓存'.tl,
          subtitle: '磁盘网络图片分桶与索引库 (cache.db)'.tl,
          item: netCache,
          onClean: () => _confirmAndClean(
            context,
            categoryKey: 'network_image_cache',
            displayName: '网络图片与缩略图缓存'.tl,
            expectedBytes: netCache?.totalBytes ?? 0,
            fileCount: netCache?.fileCount ?? 0,
          ),
          onBrowse: netCache?.matchedRootPaths.isNotEmpty == true
              ? () => _openBrowser(context, '网络图片缓存'.tl, netCache!.matchedRootPaths.first, 'network_image_cache')
              : null,
        ),
        const SizedBox(height: 8),
        _buildCacheItemTile(
          context,
          id: 'tab_list_cache',
          title: '标签页列表分页缓存'.tl,
          subtitle: '各漫画源首页及标签分页缓存'.tl,
          item: tabList,
          onClean: () => _confirmAndClean(
            context,
            categoryKey: 'tab_list_cache',
            displayName: '标签页列表分页缓存'.tl,
            expectedBytes: tabList?.totalBytes ?? 0,
            fileCount: tabList?.fileCount ?? 0,
          ),
          onBrowse: tabList?.matchedRootPaths.isNotEmpty == true
              ? () => _openBrowser(context, '标签页缓存'.tl, tabList!.matchedRootPaths.first, 'tab_list_cache')
              : null,
        ),
        const SizedBox(height: 8),
        _buildCacheItemTile(
          context,
          id: 'temp_transfer_files',
          title: '导入导出与下载中转'.tl,
          subtitle: 'CBZ转换、备份恢复与临时下载分卷'.tl,
          item: tempFiles,
          onClean: () => _confirmAndClean(
            context,
            categoryKey: 'temp_transfer_files',
            displayName: '导入导出与下载中转'.tl,
            expectedBytes: tempFiles?.totalBytes ?? 0,
            fileCount: tempFiles?.fileCount ?? 0,
          ),
          onBrowse: tempFiles?.matchedRootPaths.isNotEmpty == true
              ? () => _openBrowser(context, '中转文件'.tl, tempFiles!.matchedRootPaths.first, 'temp_transfer_files')
              : null,
        ),
        const SizedBox(height: 8),
        _buildCacheItemTile(
          context,
          id: 'log_files',
          title: '应用运行诊断日志'.tl,
          subtitle: 'logs.txt 系统排障记录文件'.tl,
          item: logFiles,
          onClean: () => _confirmAndClean(
            context,
            categoryKey: 'log_files',
            displayName: '运行日志文件'.tl,
            expectedBytes: logFiles?.totalBytes ?? 0,
            fileCount: logFiles?.fileCount ?? 0,
          ),
          onBrowse: logFiles?.matchedRootPaths.isNotEmpty == true
              ? () => showTextPreviewDialog(context, filePath: logFiles!.matchedRootPaths.first, title: 'logs.txt')
              : null,
          browseLabel: '预览日志'.tl,
        ),
        const SizedBox(height: 8),
        _buildCacheItemTile(
          context,
          id: 'comic_meta_cache',
          title: 'Comic metadata cache'.tl,
          subtitle: '漫画元数据缓存 (comic_meta_cache.db)'.tl,
          item: metaCache,
          onClean: () => _confirmAndClean(
            context,
            categoryKey: 'comic_meta_cache',
            displayName: 'Comic metadata cache'.tl,
            expectedBytes: metaCache?.totalBytes ?? 0,
            fileCount: metaCache?.fileCount ?? 0,
          ),
        ),
        if (webview != null && webview.totalBytes > 0) ...[
          const SizedBox(height: 8),
          _buildCacheItemTile(
            context,
            id: 'webview_runtime',
            title: 'WebView 运行时缓存'.tl,
            subtitle: 'Windows/平台 WebView 组件运行缓存'.tl,
            item: webview,
            onBrowse: webview.matchedRootPaths.isNotEmpty == true
                ? () => _openBrowser(context, 'WebView 缓存'.tl, webview.matchedRootPaths.first, 'webview_runtime')
                : null,
          ),
        ],
      ],
    );
  }

  Widget _buildCacheItemTile(
    BuildContext context, {
    required String id,
    required String title,
    required String subtitle,
    required PhysicalItemRecord? item,
    VoidCallback? onClean,
    VoidCallback? onBrowse,
    String? browseLabel,
  }) {
    final totalBytes = item?.totalBytes ?? 0;
    final fileCount = item?.fileCount ?? 0;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                      const SizedBox(height: 2),
                      Text(subtitle, style: const TextStyle(fontSize: 11, color: Colors.grey)),
                    ],
                  ),
                ),
                Text(
                  '${_formatBytes(totalBytes)}\n$fileCount 项',
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (onBrowse != null)
                  TextButton.icon(
                    icon: const Icon(Icons.folder_open, size: 16),
                    label: Text(browseLabel ?? '查看文件'.tl),
                    onPressed: onBrowse,
                  ),
                if (onClean != null) ...[
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.cleaning_services, size: 16),
                    label: Text('清理'.tl),
                    onPressed: totalBytes == 0 ? null : onClean,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  // --- 3. DATABASES CATEGORY ---
  Widget _buildDatabasesCategory(BuildContext context, StorageScanSnapshot snapshot) {
    const dbKeys = [
      'local.db',
      'history.db',
      'local_favorite.db',
      'events.db',
      'cache.db',
      'tag_mapping.db',
      'cookie.db',
    ];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'SQLite 数据库及伴生文件 (-wal, -shm, -journal)'.tl,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        ...dbKeys.map((key) {
          final item = snapshot.classifiedItems[key];
          if (item == null) return const SizedBox.shrink();
          final dbGroup = item.dbGroup;

          return Card(
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: ListTile(
              leading: const Icon(Icons.storage, color: Colors.green),
              title: Text(item.displayName, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_formatBytes(item.totalBytes)} | ${'@count physical files'.tlParams({'count': item.fileCount})}',
                    style: const TextStyle(fontSize: 11),
                  ),
                  if (dbGroup != null && dbGroup.companionFiles.isNotEmpty)
                    Text(
                      '伴生: ${dbGroup.companionFiles.keys.join(", ")}',
                      style: const TextStyle(fontSize: 10, color: Colors.indigo),
                    ),
                ],
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => StorageContentDetailPage(
                      type: ContentDetailType.database,
                      title: item.displayName,
                      mainPath: dbGroup?.mainDbPath ?? (item.matchedRootPaths.isNotEmpty ? item.matchedRootPaths.first : ''),
                      totalBytes: item.totalBytes,
                      fileCount: item.fileCount,
                      dbGroup: dbGroup,
                    ),
                  ),
                );
              },
            ),
          );
        }),
        if (snapshot.classifiedItems['reading_timeline.db'] case final rtDb?)
          _buildReadOnlyReadingTimelineDbCard(rtDb),
      ],
    );
  }

  Widget _buildReadOnlyReadingTimelineDbCard(PhysicalItemRecord item) {
    final dbGroup = item.dbGroup;
    final tableRowsText = (dbGroup != null && dbGroup.tableRowCounts.isNotEmpty)
        ? dbGroup.tableRowCounts.entries
            .map((e) => '${e.key}: ${e.value ?? "不可用"}')
            .join(', ')
        : null;

    return Card(
      key: const ValueKey('readonly_reading_timeline_db_card'),
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        leading: const Icon(Icons.storage, color: Colors.teal),
        title: Text(
          item.displayName,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${_formatBytes(item.totalBytes)} | ${'@count physical files'.tlParams({'count': item.fileCount})}',
              style: const TextStyle(fontSize: 11),
            ),
            if (dbGroup != null && dbGroup.companionFiles.isNotEmpty)
              Text(
                '伴生: ${dbGroup.companionFiles.keys.join(", ")}',
                style: const TextStyle(fontSize: 10, color: Colors.indigo),
              ),
            if (item.dbRecordCount != null)
              Text(
                '记录总数: ${item.dbRecordCount} 行',
                style: const TextStyle(fontSize: 11, color: Colors.teal),
              )
            else if (item.dbRecordCountUnavailableReason != null)
              Text(
                item.dbRecordCountUnavailableReason!,
                style: const TextStyle(fontSize: 10, color: Colors.grey),
              ),
            if (tableRowsText != null)
              Text(
                '表行数: $tableRowsText',
                style: const TextStyle(fontSize: 10, color: Colors.blueGrey),
              ),
            Text(
              '受保护核心数据 · 仅只读统计'.tl,
              style: TextStyle(fontSize: 10, color: Colors.grey),
            ),
          ],
        ),
        trailing: const Icon(Icons.lock_outline, size: 18, color: Colors.grey),
        onTap: null,
      ),
    );
  }

  // --- 4. MEDIA ASSETS CATEGORY ---
  Widget _buildMediaAssetsCategory(BuildContext context, StorageScanSnapshot snapshot) {
    final customBg = snapshot.classifiedItems['custom_backgrounds'];
    final favCovers = snapshot.classifiedItems['favorite_covers'];
    final imgFav = snapshot.classifiedItems['image_favorites_media'];
    final rtMedia = snapshot.classifiedItems['reading_timeline_media'];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (customBg != null)
          _buildMediaCard(
            context,
            title: '自定义背景壁纸 (custom_backgrounds)'.tl,
            subtitle: '阅读器背景设置图片'.tl,
            item: customBg,
            onTap: () => _openBrowser(context, '自定义背景'.tl, customBg.matchedRootPaths.first, 'custom_backgrounds', grid: true),
          ),
        const SizedBox(height: 8),
        if (favCovers != null)
          _buildMediaCard(
            context,
            title: '网络收藏夹封面缓存 (favorite_covers)'.tl,
            subtitle: '离线收藏夹封面 Hash 缓存'.tl,
            item: favCovers,
            onTap: () => _openBrowser(context, '收藏夹封面'.tl, favCovers.matchedRootPaths.first, 'favorite_covers', grid: true),
          ),
        const SizedBox(height: 8),
        if (imgFav != null)
          _buildMediaCard(
            context,
            title: '单页图片收藏原图 (image_favorites_media)'.tl,
            subtitle: '离线收藏的原图切片'.tl,
            item: imgFav,
            onTap: () => _openBrowser(context, '单页图片收藏'.tl, imgFav.matchedRootPaths.first, 'image_favorites_media', grid: true),
          ),
        if (rtMedia != null)
          Card(
            key: const ValueKey('readonly_reading_timeline_media_card'),
            child: ListTile(
              leading: const Icon(Icons.photo_library_outlined, color: Colors.teal),
              title: Text(
                '阅读时间线附件原图 (reading_timeline_media)'.tl,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                '${rtMedia.note ?? '个人阅读记录原图附件（只读受保护）'.tl}\n${_formatBytes(rtMedia.totalBytes)} | ${'@count files'.tlParams({'count': rtMedia.fileCount})}',
                style: const TextStyle(fontSize: 11),
              ),
              isThreeLine: true,
              trailing: const Icon(Icons.lock_outline, size: 18, color: Colors.grey),
              onTap: null,
            ),
          ),
      ],
    );
  }

  Widget _buildMediaCard(
    BuildContext context, {
    required String title,
    required String subtitle,
    required PhysicalItemRecord item,
    required VoidCallback onTap,
  }) {
    return Card(
      child: ListTile(
        leading: const Icon(Icons.image, color: Colors.purple),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(
          '$subtitle\n${_formatBytes(item.totalBytes)} | ${'@count files'.tlParams({'count': item.fileCount})}',
          style: const TextStyle(fontSize: 11),
        ),
        isThreeLine: true,
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }

  // --- 5. IOS CONTAINER CATEGORY ---
  Widget _buildIosContainerCategory(BuildContext context, StorageScanSnapshot snapshot) {
    const iosKeys = [
      'ios_inbox',
      'ios_documents_user_files',
      'ios_webkit_data',
      'ios_http_storages',
      'ios_preferences',
      'ios_tmp_files',
    ];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: iosKeys.map((key) {
        final item = snapshot.classifiedItems[key];
        if (item == null) return const SizedBox.shrink();

        return Card(
          margin: const EdgeInsets.symmetric(vertical: 4),
          child: ListTile(
            leading: const Icon(Icons.apple, color: Colors.indigo),
            title: Text(item.displayName, style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text(
              '${item.note ?? ""}\n${_formatBytes(item.totalBytes)} | ${'@count files'.tlParams({'count': item.fileCount})}',
              style: const TextStyle(fontSize: 11),
            ),
            isThreeLine: item.note != null,
            trailing: const Icon(Icons.chevron_right),
            onTap: item.matchedRootPaths.isNotEmpty
                ? () => _openBrowser(context, item.displayName, item.matchedRootPaths.first, key)
                : null,
          ),
        );
      }).toList(),
    );
  }

  // --- 6. ALL FILES CATEGORY ---
  Widget _buildAllFilesCategory(BuildContext context, StorageScanSnapshot snapshot) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.blueGrey.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              const Icon(Icons.info_outline, size: 20, color: Colors.blueGrey),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '全部文件浏览器：可直接从任意物理扫描根下钻浏览所有目录与文件。未归类文件标注“用途待确认”，不遗漏、不丢弃。'.tl,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '物理扫描根 (${snapshot.scanRoots.length} 个根路径)'.tl,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        ...snapshot.scanRoots.map((root) {
          return Card(
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: ListTile(
              leading: Icon(
                root.isPrimary ? Icons.folder_special : Icons.folder_shared,
                color: root.isPrimary ? Colors.teal : Colors.orange,
              ),
              title: Text(root.description, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(root.path, style: const TextStyle(fontSize: 11)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _openBrowser(context, root.description, root.path, 'unclassified'),
            ),
          );
        }),
      ],
    );
  }

  void _openBrowser(BuildContext context, String title, String dirPath, String categoryId, {bool grid = false}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StorageFileBrowserPage(
          title: title,
          directoryPath: dirPath,
          categoryId: categoryId,
          initialGridMode: grid,
        ),
      ),
    );
  }

  Future<void> _confirmAndClean(
    BuildContext context, {
    required String categoryKey,
    required String displayName,
    required int expectedBytes,
    required int fileCount,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('确认清理 $displayName？'.tl),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '预计释放空间: ${_formatBytes(expectedBytes)} (${'@count files'.tlParams({'count': fileCount})})'.tl,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Text(
              '安全说明: 仅删除可再生的本地缓存与临时文件，不影响收藏夹、已下载漫画原图或个人阅读历史。'.tl,
              style: const TextStyle(fontSize: 13, color: Colors.grey),
            ),
            if (categoryKey == 'temp_transfer_files') ...[
              const SizedBox(height: 8),
              Text(
                '注意: 正在运行的下载和传输任务受保护，不会被删除。'.tl,
                style: const TextStyle(fontSize: 12, color: Colors.orange),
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
            child: Text('确认清理'.tl),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    if (!context.mounted) return;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 20),
            Text('正在清理缓存...'.tl),
          ],
        ),
      ),
    );

    StorageCleanResult result;
    try {
      switch (categoryKey) {
        case 'network_image_cache':
          result = await StorageManager().cleanNetworkImageCache();
          break;
        case 'tab_list_cache':
          result = await StorageManager().cleanTabListCache();
          break;
        case 'temp_transfer_files':
          result = await StorageManager().cleanTempTransferFiles();
          break;
        case 'log_files':
          result = await StorageManager().cleanLogFiles();
          break;
        case 'comic_meta_cache':
          result = await StorageManager().cleanMetaCache();
          break;
        default:
          throw UnsupportedError('Unknown category: $categoryKey');
      }
    } catch (e) {
      result = StorageCleanResult(
        categoryId: categoryKey,
        displayName: displayName,
        expectedBytes: expectedBytes,
        freedBytes: 0,
        freedFiles: 0,
        success: false,
        errorMessage: e.toString(),
      );
    } finally {
      if (context.mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    }

    if (!context.mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(result.success ? '清理完成'.tl : '清理未完全成功'.tl),
        content: Text(
          result.success
              ? '实际释放空间: ${_formatBytes(result.freedBytes)} (${'@count files'.tlParams({'count': result.freedFiles})})'.tl
              : '清理遇到错误: ${result.errorMessage}'.tl,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('好的'.tl),
          ),
        ],
      ),
    );
  }
}
