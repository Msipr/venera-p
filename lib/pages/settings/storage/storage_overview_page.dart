import 'dart:io';
import 'package:flutter/material.dart';
import '../../../../foundation/storage/storage_deletion_service.dart';
import '../../../../foundation/storage/storage_manager.dart';
import '../../../../foundation/storage/storage_models.dart';
import '../../../../utils/translations.dart';
import 'storage_category_page.dart';
import 'widgets/storage_comic_card.dart';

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

enum ComicFilterType {
  all,
  downloaded,
  onlineCache,
  coverPreview,
  backgroundFavorites,
  multipleAssets,
}

enum FoldMode {
  byCount,
  none,
  foldSmaller,
  foldLarger,
}

/// Level 1: Global Storage Overview Page (Layout B).
///
/// Top: Global physical capacity & segmented breakdown (strictly physically conserved).
/// Middle Switcher:
/// - Tab 1: Comic Management (Unified Comic Storage Cards, non-mutually exclusive filters,
///   configurable folding rules, pure cover cleanup).
/// - Tab 2: System & Files (Batch clean, DBs, media, all files explorer).
class StorageOverviewPage extends StatefulWidget {
  const StorageOverviewPage({super.key});

  @override
  State<StorageOverviewPage> createState() => _StorageOverviewPageState();
}

class _StorageOverviewPageState extends State<StorageOverviewPage> {
  int _selectedTab = 0; // 0: 按漫画管理, 1: 系统与文件
  ComicFilterType _selectedFilter = ComicFilterType.all;
  ComicSortType _currentSortType = ComicSortType.bytesDesc;
  FoldMode _foldMode = FoldMode.byCount;
  int _countLimit = 50; // 20, 50, 100, 200
  int _thresholdBytes = 50 * 1024 * 1024; // 50 MB
  bool _isFoldedExpanded = false;
  bool _isPureCoverExpanded = false;
  final Set<String> _selectedPureCoverKeys = <String>{};
  bool _isBatchCleaning = false;

  List<StorageComicEntity>? _unifiedComics;
  bool _isLoadingComics = false;

  @override
  void initState() {
    super.initState();
    StorageManager().addListener(_onStorageManagerChanged);
    _loadUnifiedComics();
    if (StorageManager().snapshot == null && !StorageManager().isScanning) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        StorageManager().scan();
      });
    }
  }

  @override
  void dispose() {
    StorageManager().removeListener(_onStorageManagerChanged);
    super.dispose();
  }

  void _onStorageManagerChanged() {
    if (mounted) {
      if (StorageManager().cachedUnifiedEntities == null) {
        _loadUnifiedComics();
      } else {
        final list = StorageManager().cachedUnifiedEntities!;
        final validPureCoverCompKeys = list
            .where((e) => e.kind == StorageComicEntityKind.coverPreviewOnly)
            .map((e) => '${e.sourceKey}:::${e.comicId}')
            .toSet();
        setState(() {
          _unifiedComics = list;
          _selectedPureCoverKeys.removeWhere((k) => !validPureCoverCompKeys.contains(k));
        });
      }
    }
  }

  Future<void> _loadUnifiedComics({bool force = false}) async {
    if (_isLoadingComics) return;
    setState(() => _isLoadingComics = true);
    try {
      final list = await StorageManager().getUnifiedComicEntities(forceRefresh: force);
      if (mounted) {
        final validPureCoverCompKeys = list
            .where((e) => e.kind == StorageComicEntityKind.coverPreviewOnly)
            .map((e) => '${e.sourceKey}:::${e.comicId}')
            .toSet();
        setState(() {
          _unifiedComics = list;
          _selectedPureCoverKeys.removeWhere((k) => !validPureCoverCompKeys.contains(k));
          _isLoadingComics = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isLoadingComics = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('存储管理'.tl),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '重新扫描'.tl,
            onPressed: StorageManager().isScanning
                ? null
                : () async {
                    StorageManager().invalidateUnifiedComicEntities();
                    await StorageManager().scan();
                    _loadUnifiedComics(force: true);
                  },
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: StorageManager(),
        builder: (context, _) {
          final manager = StorageManager();
          final snapshot = manager.snapshot;

          if (snapshot == null && manager.isScanning) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text('正在扫描设备存储...'.tl),
                ],
              ),
            );
          }

          if (snapshot == null) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('暂无存储扫描数据'.tl),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    icon: const Icon(Icons.refresh),
                    label: Text('开始扫描'.tl),
                    onPressed: () => manager.scan(),
                  ),
                ],
              ),
            );
          }

          final allComics = _unifiedComics ?? [];
          final filteredComics = allComics.where((e) => _matchesFilter(e, _selectedFilter)).toList();

          // 3. Asset separation: Substantial content vs Pure cover preview
          final substantialComics = filteredComics
              .where((e) => e.kind == StorageComicEntityKind.substantialContent)
              .toList();
          final pureCoverComics = filteredComics
              .where((e) => e.kind == StorageComicEntityKind.coverPreviewOnly)
              .toList();

          // 4. Sort substantial comics deterministically
          substantialComics.sort((a, b) => compareComics(a, b, _currentSortType));

          // 5. Apply folding strategy to substantial content
          final List<StorageComicEntity> unfoldedSubstantial;
          final List<StorageComicEntity> foldedSubstantial;

          if (_foldMode == FoldMode.none) {
            unfoldedSubstantial = substantialComics;
            foldedSubstantial = [];
          } else if (_foldMode == FoldMode.byCount) {
            if (substantialComics.length <= _countLimit) {
              unfoldedSubstantial = substantialComics;
              foldedSubstantial = [];
            } else {
              unfoldedSubstantial = substantialComics.sublist(0, _countLimit);
              foldedSubstantial = substantialComics.sublist(_countLimit);
            }
          } else if (_foldMode == FoldMode.foldSmaller) {
            unfoldedSubstantial = substantialComics.where((e) => e.associatedTotalBytes >= _thresholdBytes).toList();
            foldedSubstantial = substantialComics.where((e) => e.associatedTotalBytes < _thresholdBytes).toList();
          } else {
            unfoldedSubstantial = substantialComics.where((e) => e.associatedTotalBytes <= _thresholdBytes).toList();
            foldedSubstantial = substantialComics.where((e) => e.associatedTotalBytes > _thresholdBytes).toList();
          }

          final foldedTotalBytes = foldedSubstantial.fold<int>(0, (sum, e) => sum + e.associatedTotalBytes);
          final pureCoverTotalBytes = pureCoverComics.fold<int>(0, (sum, e) => sum + e.coverThumbnailBytes);

          return CustomScrollView(
            slivers: [
              if (manager.isScanning)
                const SliverToBoxAdapter(child: LinearProgressIndicator()),

              // 1. Top Global Fixed Section (Physically conserved)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildHeroMetricsCard(context, snapshot),
                      const SizedBox(height: 12),
                      _buildSegmentedProportionBarCard(context, snapshot),
                      const SizedBox(height: 14),
                      _buildTabSwitcher(context),
                      const SizedBox(height: 12),
                    ],
                  ),
                ),
              ),

              // 2. Tab Content
              if (_selectedTab == 0) ...[
                // TAB 1: 按漫画管理
                SliverToBoxAdapter(
                  child: _buildComicControlsSection(context, allComics, filteredComics),
                ),

                if (_isLoadingComics && allComics.isEmpty)
                  const SliverFillRemaining(
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (filteredComics.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
                      child: Center(
                        child: Text(
                          '暂无符合条件的漫画'.tl,
                          style: const TextStyle(color: Colors.grey, fontSize: 14),
                        ),
                      ),
                    ),
                  )
                else ...[
                  // 1. Unfolded Substantial Comics
                  if (unfoldedSubstantial.isNotEmpty)
                    SliverList.builder(
                      itemCount: unfoldedSubstantial.length,
                      itemBuilder: (context, index) {
                        final item = unfoldedSubstantial[index];
                        return StorageComicCard(
                          key: ValueKey('${item.sourceKey}_${item.comicId}'),
                          entity: item,
                          timeSubtitle: _getTimeSubtitleForEntity(item, _currentSortType),
                        );
                      },
                    ),

                  // 2. Folded Substantial Comics ("其余漫画".tl or Threshold Folded)
                  if (foldedSubstantial.isNotEmpty) ...[
                    SliverToBoxAdapter(
                      child: _buildFoldedGroupHeader(context, foldedSubstantial.length, foldedTotalBytes),
                    ),
                    if (_isFoldedExpanded)
                      SliverList.builder(
                        itemCount: foldedSubstantial.length,
                        itemBuilder: (context, index) {
                          final item = foldedSubstantial[index];
                          return StorageComicCard(
                            key: ValueKey('${item.sourceKey}_${item.comicId}'),
                            entity: item,
                            timeSubtitle: _getTimeSubtitleForEntity(item, _currentSortType),
                          );
                        },
                      ),
                  ],

                  // 3. Independent Pure Cover Group ("仅有封面与基础信息".tl)
                  if (pureCoverComics.isNotEmpty) ...[
                    if (_selectedFilter == ComicFilterType.all) ...[
                      SliverToBoxAdapter(
                        child: _buildPureCoverSectionHeader(context, pureCoverComics, pureCoverTotalBytes),
                      ),
                      if (_isPureCoverExpanded) ...[
                        SliverToBoxAdapter(
                          child: _buildPureCoverActionBar(context, pureCoverComics, pureCoverTotalBytes),
                        ),
                        SliverList.builder(
                          itemCount: pureCoverComics.length,
                          itemBuilder: (context, index) => _buildPureCoverListItem(context, pureCoverComics[index]),
                        ),
                      ],
                    ] else if (_selectedFilter == ComicFilterType.coverPreview) ...[
                      SliverToBoxAdapter(
                        child: _buildCoverPreviewViewPureCoverHeader(context, pureCoverComics, pureCoverTotalBytes),
                      ),
                      SliverList.builder(
                        itemCount: pureCoverComics.length,
                        itemBuilder: (context, index) => _buildPureCoverListItem(context, pureCoverComics[index]),
                      ),
                    ],
                  ],

                  const SliverToBoxAdapter(
                    child: SizedBox(height: 24),
                  ),
                ],
              ] else ...[
                // TAB 2: 系统与文件
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildQuickCleanCard(context, snapshot),
                        const SizedBox(height: 16),
                        Text(
                          '系统与文件分类'.tl,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        _buildCategoryTiles(context, snapshot),
                        const SizedBox(height: 16),
                        _buildAllFilesFallbackCard(context, snapshot),
                        const SizedBox(height: 16),
                        _buildPolicyFooter(context, snapshot),
                        const SizedBox(height: 24),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  // --- TOP FIXED GLOBAL HERO METRICS CARD ---
  Widget _buildHeroMetricsCard(BuildContext context, StorageScanSnapshot snapshot) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final containerBytes = snapshot.containerTotalBytes;
    final bool isGigabytes = containerBytes >= 1024 * 1024 * 1024;
    final String binaryText = isGigabytes
        ? '${(containerBytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GiB'
        : '${(containerBytes / (1024 * 1024)).toStringAsFixed(2)} MiB';
    final String decimalText = isGigabytes
        ? '${(containerBytes / 1000000000).toStringAsFixed(2)} GB'
        : '${(containerBytes / 1000000).toStringAsFixed(2)} MB';

    return SizedBox(
      width: double.infinity,
      child: Card(
        elevation: 2,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final titleWidget = Text(
                    '应用总物理存储'.tl,
                    style: const TextStyle(fontSize: 14, color: Colors.grey),
                  );
                  final statusWidget = _buildStatusChip(snapshot.status);

                  if (constraints.maxWidth < 240) {
                    return Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [titleWidget, statusWidget],
                    );
                  }

                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      titleWidget,
                      statusWidget,
                    ],
                  );
                },
              ),
              const SizedBox(height: 6),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    binaryText,
                    style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    '(对标系统设置: $decimalText)'.tl,
                    style: TextStyle(fontSize: 13, color: colorScheme.outline),
                  ),
                ],
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.timer_outlined, size: 14, color: colorScheme.outline),
                    const SizedBox(width: 4),
                    Text(
                      '扫描耗时: ${snapshot.durationMs} ms'.tl,
                      style: TextStyle(fontSize: 11, color: colorScheme.outline),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.inventory_2_outlined, size: 14, color: colorScheme.outline),
                    const SizedBox(width: 4),
                    Text(
                      '共计 ${'@count files'.tlParams({'count': snapshot.totalSuccessfulFiles})}'.tl,
                      style: TextStyle(fontSize: 11, color: colorScheme.outline),
                    ),
                  ],
                ),
              ],
            ),
            if (snapshot.externalTotalBytes > 0) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: Colors.amber.withValues(alpha: 0.4)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('容器外部独立存储（不计入应用容器）'.tl, style: const TextStyle(fontSize: 12)),
                    Text(
                      _formatBytes(snapshot.externalTotalBytes),
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
            ],
            if (snapshot.status == StorageScanStatus.partial) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: Colors.amber),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '部分扫描完成：存在 ${snapshot.errorCount} 处无法读取的文件/目录，结果可能不完整。'.tl,
                        style: const TextStyle(fontSize: 12, color: Colors.deepOrange),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

  // --- TOP GLOBAL SEGMENTED PROPORTION BAR ---
  Widget _buildSegmentedProportionBarCard(BuildContext context, StorageScanSnapshot snapshot) {
    final total = snapshot.totalSuccessfulBytes > 0 ? snapshot.totalSuccessfulBytes : 1;

    final comicsBytes = snapshot.classifiedItems['local_comics']?.totalBytes ?? 0;
    final cacheBytes = (snapshot.classifiedItems['network_image_cache']?.totalBytes ?? 0) +
        (snapshot.classifiedItems['comic_meta_cache.db']?.totalBytes ?? 0);

    var mediaBytes = 0;
    mediaBytes += snapshot.classifiedItems['custom_backgrounds']?.totalBytes ?? 0;
    mediaBytes += snapshot.classifiedItems['favorite_covers']?.totalBytes ?? 0;
    mediaBytes += snapshot.classifiedItems['image_favorites_media']?.totalBytes ?? 0;
    mediaBytes += snapshot.classifiedItems['reading_timeline_media']?.totalBytes ?? 0;

    var dbBytes = 0;
    for (final dbKey in [
      'local.db',
      'history.db',
      'local_favorite.db',
      'events.db',
      'cache.db',
      'tag_mapping.db',
      'cookie.db',
      'reading_timeline.db',
      'comic_sources_and_credentials',
      'app_configuration',
    ]) {
      dbBytes += snapshot.classifiedItems[dbKey]?.totalBytes ?? 0;
    }

    var iosBytes = 0;
    for (final iosKey in [
      'ios_inbox',
      'ios_documents_user_files',
      'ios_webkit_data',
      'ios_http_storages',
      'ios_preferences',
      'ios_tmp_files',
    ]) {
      iosBytes += snapshot.classifiedItems[iosKey]?.totalBytes ?? 0;
    }

    final unclassifiedBytes = snapshot.unclassifiedFiles.fold<int>(0, (sum, f) => sum + f.bytes);
    final showIosCategory = Platform.isIOS || iosBytes > 0;

    final segments = [
      _BarSegment('本地漫画'.tl, comicsBytes, Colors.green),
      _BarSegment('图片缓存'.tl, cacheBytes, Colors.blue),
      _BarSegment('封面与背景'.tl, mediaBytes, Colors.purple),
      _BarSegment('数据库与记录'.tl, dbBytes, Colors.orange),
      if (showIosCategory)
        _BarSegment('iOS系统数据'.tl, iosBytes, Colors.amber),
      _BarSegment('未归类文件'.tl, unclassifiedBytes, Colors.blueGrey),
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '存储占用占比 (Storage Breakdown)'.tl,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                height: 14,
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
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: segments.map((seg) {
                final pct = (seg.bytes / total * 100).toStringAsFixed(1);
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(color: seg.color, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        '${seg.name}: ${_formatBytes(seg.bytes)} ($pct%)',
                        style: const TextStyle(fontSize: 11),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  // --- TAB SWITCHER (LAYOUT B) ---
  Widget _buildTabSwitcher(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: SegmentedButton<int>(
        segments: [
          ButtonSegment(
            value: 0,
            label: Text('按漫画管理'.tl),
            icon: const Icon(Icons.auto_stories_outlined),
          ),
          ButtonSegment(
            value: 1,
            label: Text('系统与文件'.tl),
            icon: const Icon(Icons.folder_special_outlined),
          ),
        ],
        selected: {_selectedTab},
        onSelectionChanged: (newSelection) {
          setState(() => _selectedTab = newSelection.first);
        },
      ),
    );
  }

  // --- TAB 1: COMIC CONTROLS SECTION ---
  Widget _buildComicControlsSection(
    BuildContext context,
    List<StorageComicEntity> allComics,
    List<StorageComicEntity> filteredComics,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Non-mutually exclusive filter chips (adaptive multi-line Wrap)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _filterChip(
                ComicFilterType.all,
                '全部'.tl,
                allComics.length,
              ),
              _filterChip(
                ComicFilterType.downloaded,
                '本地下载'.tl,
                allComics.where((e) => _matchesFilter(e, ComicFilterType.downloaded)).length,
              ),
              _filterChip(
                ComicFilterType.onlineCache,
                '在线缓存'.tl,
                allComics.where((e) => _matchesFilter(e, ComicFilterType.onlineCache)).length,
              ),
              _filterChip(
                ComicFilterType.coverPreview,
                '封面预览'.tl,
                allComics.where((e) => _matchesFilter(e, ComicFilterType.coverPreview)).length,
              ),
              _filterChip(
                ComicFilterType.backgroundFavorites,
                '背景与收藏'.tl,
                allComics.where((e) => _matchesFilter(e, ComicFilterType.backgroundFavorites)).length,
              ),
              _filterChip(
                ComicFilterType.multipleAssets,
                '多种资产'.tl,
                allComics.where((e) => _matchesFilter(e, ComicFilterType.multipleAssets)).length,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        // 2. Sorting & Fold rule config action bar (Dual-pane narrow safe)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                InkWell(
                  onTap: () => _showSortDialog(context),
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.sort, size: 14, color: Theme.of(context).colorScheme.primary),
                        const SizedBox(width: 4),
                        Text(
                          '排序: ${_currentSortType.displayName}'.tl,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                InkWell(
                  onTap: () => _showFoldRuleDialog(context),
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.tune, size: 14, color: Theme.of(context).colorScheme.primary),
                        const SizedBox(width: 4),
                        Text(
                          _getFoldModeSummary(),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Theme.of(context).colorScheme.primary,
                          ),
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
    );
  }

  Widget _filterChip(ComicFilterType type, String label, int count) {
    final isSelected = _selectedFilter == type;
    return ChoiceChip(
      label: Text('$label ($count)'),
      selected: isSelected,
      onSelected: (selected) {
        if (selected) {
          setState(() {
            _selectedFilter = type;
            _selectedPureCoverKeys.clear();
          });
        }
      },
    );
  }

  String _getFoldModeSummary() {
    switch (_foldMode) {
      case FoldMode.byCount:
        return '折叠: 前 $_countLimit 本优先'.tl;
      case FoldMode.none:
        return '折叠: 不自动折叠'.tl;
      case FoldMode.foldSmaller:
        return '折叠: 低于 ${_formatBytes(_thresholdBytes)}'.tl;
      case FoldMode.foldLarger:
        return '折叠: 高于 ${_formatBytes(_thresholdBytes)}'.tl;
    }
  }

  String _formatTimestamp(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  String? _getTimeSubtitleForEntity(StorageComicEntity e, ComicSortType sortType) {
    switch (sortType) {
      case ComicSortType.lastReadDesc:
      case ComicSortType.lastReadAsc:
        if (e.lastReadTime != null && e.lastReadTime! > 0) {
          return '${'最近阅读'.tl}: ${_formatTimestamp(e.lastReadTime!)}';
        }
        return '${'最近阅读'.tl}: ${'无阅读记录'.tl}';
      case ComicSortType.localCreatedDesc:
      case ComicSortType.localCreatedAsc:
        if (e.localCreatedAt != null && e.localCreatedAt! > 0) {
          return '${'加入本地'.tl}: ${_formatTimestamp(e.localCreatedAt!)}';
        }
        return '${'加入本地'.tl}: ${'未加入本地'.tl}';
      case ComicSortType.cacheUpdatedDesc:
        if (e.lastChapterCacheUpdateTime != null && e.lastChapterCacheUpdateTime! > 0) {
          return '${'章节缓存索引'.tl}: ${_formatTimestamp(e.lastChapterCacheUpdateTime!)}';
        }
        return '${'章节缓存索引'.tl}: ${'无索引时间'.tl}';
      case ComicSortType.bytesDesc:
      case ComicSortType.bytesAsc:
        return null;
    }
  }

  // --- FOLDED GROUP HEADER CARD ---
  Widget _buildFoldedGroupHeader(
    BuildContext context,
    int foldedCount,
    int foldedTotalBytes,
  ) {
    final String label;
    if (_foldMode == FoldMode.byCount) {
      label = '其余漫画 · 已折叠 · $foldedCount 本 · ${_formatBytes(foldedTotalBytes)}'.tl;
    } else if (_foldMode == FoldMode.foldSmaller) {
      final modeDesc = '低于 ${_formatBytes(_thresholdBytes)}';
      label = '较小占用的漫画 · 已折叠 · $foldedCount 本 · ${_formatBytes(foldedTotalBytes)} · $modeDesc'.tl;
    } else {
      final modeDesc = '高于 ${_formatBytes(_thresholdBytes)}';
      label = '较大占用的漫画 · 已折叠 · $foldedCount 本 · ${_formatBytes(foldedTotalBytes)} · $modeDesc'.tl;
    }

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      child: ListTile(
        leading: Icon(
          _isFoldedExpanded ? Icons.folder_open_outlined : Icons.folder_outlined,
          color: Theme.of(context).colorScheme.primary,
        ),
        title: Text(
          label,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        trailing: IconButton(
          icon: Icon(_isFoldedExpanded ? Icons.expand_less : Icons.expand_more),
          onPressed: () {
            setState(() => _isFoldedExpanded = !_isFoldedExpanded);
          },
        ),
        onTap: () {
          setState(() => _isFoldedExpanded = !_isFoldedExpanded);
        },
      ),
    );
  }

  // --- INDEPENDENT PURE COVER SECTION HEADER (TAB 1 BOTTOM) ---
  Widget _buildPureCoverSectionHeader(
    BuildContext context,
    List<StorageComicEntity> pureCovers,
    int totalBytes,
  ) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      color: Colors.purple.withValues(alpha: 0.08),
      child: ListTile(
        leading: const Icon(
          Icons.photo_library_outlined,
          color: Colors.purple,
        ),
        title: Text(
          '仅有封面与基础信息 · 已折叠 · ${pureCovers.length} 本 · ${_formatBytes(totalBytes)}'.tl,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '仅列表浏览记录封面，无下载或正文阅读缓存'.tl,
          style: const TextStyle(fontSize: 11, color: Colors.grey),
        ),
        trailing: IconButton(
          icon: Icon(_isPureCoverExpanded ? Icons.expand_less : Icons.expand_more),
          onPressed: () {
            setState(() => _isPureCoverExpanded = !_isPureCoverExpanded);
          },
        ),
        onTap: () {
          setState(() => _isPureCoverExpanded = !_isPureCoverExpanded);
        },
      ),
    );
  }

  Widget _buildPureCoverActionBar(
    BuildContext context,
    List<StorageComicEntity> pureCovers,
    int totalBytes,
  ) {
    final allSelected = pureCovers.isNotEmpty &&
        pureCovers.every((e) => _selectedPureCoverKeys.contains('${e.sourceKey}:::${e.comicId}'));
    final selectedCount = _selectedPureCoverKeys.length;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Checkbox(
                value: allSelected,
                tristate: !allSelected && selectedCount > 0,
                onChanged: (val) {
                  setState(() {
                    if (val == true) {
                      for (final e in pureCovers) {
                        _selectedPureCoverKeys.add('${e.sourceKey}:::${e.comicId}');
                      }
                    } else {
                      for (final e in pureCovers) {
                        _selectedPureCoverKeys.remove('${e.sourceKey}:::${e.comicId}');
                      }
                    }
                  });
                },
              ),
              Text(
                allSelected ? '取消全选'.tl : '全选'.tl,
                style: const TextStyle(fontSize: 12),
              ),
              if (selectedCount > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Text(
                    '(已选 $selectedCount 本)'.tl,
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ),
            ],
          ),
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.delete_sweep_outlined, size: 16),
            label: Text(
              selectedCount > 0 ? '清理选中 ($selectedCount 本)'.tl : '一键清理全部'.tl,
              style: const TextStyle(fontSize: 12),
            ),
            onPressed: _isBatchCleaning
                ? null
                : () {
                    final targets = selectedCount > 0
                        ? pureCovers.where((e) => _selectedPureCoverKeys.contains('${e.sourceKey}:::${e.comicId}')).toList()
                        : pureCovers;
                    _handleBatchClearPureCovers(context, targets, isAll: selectedCount == 0);
                  },
          ),
        ],
      ),
    );
  }

  Widget _buildCoverPreviewViewPureCoverHeader(
    BuildContext context,
    List<StorageComicEntity> pureCovers,
    int totalBytes,
  ) {
    final allSelected = pureCovers.isNotEmpty &&
        pureCovers.every((e) => _selectedPureCoverKeys.contains('${e.sourceKey}:::${e.comicId}'));
    final selectedCount = _selectedPureCoverKeys.length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.purple.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.purple.withValues(alpha: 0.3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.photo_library_outlined, color: Colors.purple, size: 24),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '仅有封面与基础信息 (可直接清理)'.tl,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      Text(
                        '共 ${pureCovers.length} 本 · 可释放 ${_formatBytes(totalBytes)} · 仅浏览历史封面，不含正文缓存'.tl,
                        style: const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Checkbox(
                      value: allSelected,
                      tristate: !allSelected && selectedCount > 0,
                      onChanged: (val) {
                        setState(() {
                          if (val == true) {
                            for (final e in pureCovers) {
                              _selectedPureCoverKeys.add('${e.sourceKey}:::${e.comicId}');
                            }
                          } else {
                            for (final e in pureCovers) {
                              _selectedPureCoverKeys.remove('${e.sourceKey}:::${e.comicId}');
                            }
                          }
                        });
                      },
                    ),
                    Text(
                      allSelected ? '取消全选'.tl : '全选'.tl,
                      style: const TextStyle(fontSize: 12),
                    ),
                    if (selectedCount > 0)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Text(
                          '(已选 $selectedCount 本)'.tl,
                          style: const TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ),
                  ],
                ),
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                  label: Text(
                    selectedCount > 0 ? '清理选中 ($selectedCount 本)'.tl : '一键清理全部'.tl,
                    style: const TextStyle(fontSize: 12),
                  ),
                  onPressed: _isBatchCleaning
                      ? null
                      : () {
                          final targets = selectedCount > 0
                              ? pureCovers.where((e) => _selectedPureCoverKeys.contains('${e.sourceKey}:::${e.comicId}')).toList()
                              : pureCovers;
                          _handleBatchClearPureCovers(context, targets, isAll: selectedCount == 0);
                        },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPureCoverListItem(BuildContext context, StorageComicEntity entity) {
    final compKey = '${entity.sourceKey}:::${entity.comicId}';
    final isSelected = _selectedPureCoverKeys.contains(compKey);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasValidCover = entity.coverPath != null && File(entity.coverPath!).existsSync();

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          setState(() {
            if (isSelected) {
              _selectedPureCoverKeys.remove(compKey);
            } else {
              _selectedPureCoverKeys.add(compKey);
            }
          });
        },
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              Checkbox(
                value: isSelected,
                onChanged: (val) {
                  setState(() {
                    if (val == true) {
                      _selectedPureCoverKeys.add(compKey);
                    } else {
                      _selectedPureCoverKeys.remove(compKey);
                    }
                  });
                },
              ),
              const SizedBox(width: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Container(
                  width: 42,
                  height: 58,
                  color: colorScheme.surfaceContainerHighest,
                  child: hasValidCover
                      ? Image(
                          image: ResizeImage.resizeIfNeeded(120, 120, FileImage(File(entity.coverPath!))),
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Icon(Icons.broken_image, size: 20, color: Colors.grey),
                        )
                      : const Icon(Icons.photo_library_outlined, size: 20, color: Colors.grey),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entity.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${entity.sourceKey} · ${entity.coverThumbnailFiles} 张封面 · ${_formatBytes(entity.coverThumbnailBytes)}',
                      style: TextStyle(fontSize: 11, color: colorScheme.outline),
                    ),
                  ],
                ),
              ),
              FilledButton.tonal(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
                ),
                onPressed: _isBatchCleaning
                    ? null
                    : () => _handleBatchClearPureCovers(context, [entity], isAll: false),
                child: Text('清理封面缓存'.tl, style: const TextStyle(fontSize: 11)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // --- SORT SELECTION DIALOG ---
  Future<void> _showSortDialog(BuildContext context) async {
    final selected = await showDialog<ComicSortType>(
      context: context,
      useRootNavigator: false,
      builder: (ctx) {
        return AlertDialog(
          title: Text('漫画列表排序'.tl),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RadioGroup<ComicSortType>(
                  groupValue: _currentSortType,
                  onChanged: (val) {
                    if (val != null) {
                      Navigator.of(ctx).pop(val);
                    }
                  },
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: ComicSortType.values.map((type) {
                      return RadioListTile<ComicSortType>(
                        value: type,
                        title: Text(type.displayName),
                        contentPadding: EdgeInsets.zero,
                      );
                    }).toList(),
                  ),
                ),
                const Divider(),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '注：「最近章节缓存更新」仅反映章节缓存元数据更新时间，不代表漫画发布或最后阅读时间。缺失时间信息的漫画将一律排在末尾置底。'.tl,
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(ctx).colorScheme.outline,
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('取消'.tl),
            ),
          ],
        );
      },
    );

    if (selected != null && mounted) {
      setState(() => _currentSortType = selected);
    }
  }

  // --- FOLD RULE CONFIGURATION DIALOG ---
  Future<void> _showFoldRuleDialog(BuildContext context) async {
    FoldMode tempMode = _foldMode;
    int tempCount = _countLimit;
    int tempThreshold = _thresholdBytes;
    final customController = TextEditingController(
      text: (_thresholdBytes / (1024 * 1024)).round().toString(),
    );

    final updated = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            return AlertDialog(
              title: Text('漫画占用折叠规则'.tl),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '折叠仅影响主列表展示与层级整理，绝不影响实际物理统计或清理范围。'.tl,
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    const SizedBox(height: 12),
                    Text('折叠模式'.tl, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SegmentedButton<FoldMode>(
                        segments: [
                          ButtonSegment(
                            value: FoldMode.byCount,
                            label: Text('按数量'.tl),
                            tooltip: '优先展示前 N 本漫画'.tl,
                          ),
                          ButtonSegment(
                            value: FoldMode.none,
                            label: Text('不折叠'.tl),
                            tooltip: '全部平铺展开'.tl,
                          ),
                          ButtonSegment(
                            value: FoldMode.foldSmaller,
                            label: Text('折叠较小'.tl),
                            tooltip: '低于阈值归入折叠组'.tl,
                          ),
                          ButtonSegment(
                            value: FoldMode.foldLarger,
                            label: Text('折叠较大'.tl),
                            tooltip: '高于阈值归入折叠组'.tl,
                          ),
                        ],
                        selected: {tempMode},
                        onSelectionChanged: (set) => setDialogState(() => tempMode = set.first),
                      ),
                    ),
                    if (tempMode == FoldMode.byCount) ...[
                      const Divider(),
                      const SizedBox(height: 4),
                      Text('优先展示数量 (超出部分收纳进「其余漫画」)'.tl, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: [20, 50, 100, 200].map((c) {
                          final isSelected = tempCount == c;
                          return ChoiceChip(
                            label: Text('$c 本'.tl),
                            selected: isSelected,
                            onSelected: (sel) {
                              if (sel) {
                                setDialogState(() => tempCount = c);
                              }
                            },
                          );
                        }).toList(),
                      ),
                    ] else if (tempMode == FoldMode.none) ...[
                      const Divider(),
                      const SizedBox(height: 4),
                      Text('全部漫画平铺展示，不自动收纳进折叠组。'.tl, style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    ] else ...[
                      const Divider(),
                      const SizedBox(height: 4),
                      Text('折叠阈值'.tl, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: [
                          10 * 1024 * 1024,
                          50 * 1024 * 1024,
                          100 * 1024 * 1024,
                          500 * 1024 * 1024,
                          1024 * 1024 * 1024,
                        ].map((preset) {
                          final isSelected = tempThreshold == preset;
                          final mb = (preset / (1024 * 1024)).round();
                          final label = mb >= 1024 ? '1 GB' : '$mb MB';
                          return ChoiceChip(
                            label: Text(label),
                            selected: isSelected,
                            onSelected: (sel) {
                              if (sel) {
                                setDialogState(() {
                                  tempThreshold = preset;
                                  customController.text = mb.toString();
                                });
                              }
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: customController,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: '自定义阈值 (MB)'.tl,
                          suffixText: 'MB',
                          isDense: true,
                          border: const OutlineInputBorder(),
                        ),
                        onChanged: (val) {
                          final parsed = int.tryParse(val);
                          if (parsed != null && parsed > 0) {
                            setDialogState(() {
                              tempThreshold = parsed * 1024 * 1024;
                            });
                          }
                        },
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: Text('取消'.tl),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: Text('应用规则'.tl),
                ),
              ],
            );
          },
        );
      },
    );

    if (updated == true && mounted) {
      setState(() {
        _foldMode = tempMode;
        _countLimit = tempCount;
        _thresholdBytes = tempThreshold;
      });
    }
  }

  // --- BATCH CLEAR PURE COVERS (SHARED KEY & LEASE SAFE) ---
  Future<void> _handleBatchClearPureCovers(
    BuildContext context,
    List<StorageComicEntity> targets, {
    required bool isAll,
  }) async {
    if (_isBatchCleaning) return;
    if (targets.isEmpty) return;

    final allComics = _unifiedComics ?? [];
    // 1. Map all coverCacheKeys to referencing entities across ALL comics (both substantial and pure cover)
    final globalKeyRefs = <String, Set<String>>{}; // key -> Set of '$sk:::$cid'
    for (final c in allComics) {
      final compKey = '${c.sourceKey}:::${c.comicId}';
      for (final k in c.coverCacheKeys) {
        globalKeyRefs.putIfAbsent(k, () => {}).add(compKey);
      }
    }

    final targetCompositeKeys = targets.map((e) => '${e.sourceKey}:::${e.comicId}').toSet();

    // 2. Classify keys for the targeted pure cover comics
    final exclusiveKeysByComic = <String, List<String>>{}; // compKey -> keys
    final sharedSelectedKeys = <String>{}; // keys shared ONLY among selected pure-cover targets
    final preservedSharedKeys = <String>{}; // keys shared with substantial or unselected comics

    for (final entity in targets) {
      final compKey = '${entity.sourceKey}:::${entity.comicId}';
      for (final key in entity.coverCacheKeys) {
        final refs = globalKeyRefs[key] ?? {compKey};
        // Check if all references are within targetCompositeKeys
        final allRefsSelected = refs.every((r) => targetCompositeKeys.contains(r));
        if (!allRefsSelected) {
          // Key is shared with substantial comic or unselected comic! Protect it!
          preservedSharedKeys.add(key);
        } else if (refs.length == 1) {
          // Exclusive to this entity
          exclusiveKeysByComic.putIfAbsent(compKey, () => []).add(key);
        } else {
          // Shared strictly among selected pure-cover comics
          sharedSelectedKeys.add(key);
        }
      }
    }

    final totalExclusiveKeysCount = exclusiveKeysByComic.values.fold<int>(0, (sum, l) => sum + l.length);
    final totalCandidateKeysCount = totalExclusiveKeysCount + sharedSelectedKeys.length;

    // 3. Confirmation dialog (Local Navigator)
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (ctx) => AlertDialog(
        title: Text(isAll ? '一键清理全部纯封面预览缓存'.tl : '清理封面预览缓存'.tl),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '确定清理 ${targets.length} 部漫画的纯封面预览缓存吗？\n\n预计清理 ${'@count files'.tlParams({'count': totalCandidateKeysCount})}。这些仅为列表浏览记录产生的缓存，不影响任何已下载或有阅读缓存的漫画。'.tl,
              ),
              if (preservedSharedKeys.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.amber.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Colors.amber.withValues(alpha: 0.4)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.shield_outlined, size: 16, color: Colors.orange),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '其中 ${preservedSharedKeys.length} 项封面因被未选中漫画或实质内容漫画共享引用，将予以保留保护。'.tl,
                          style: const TextStyle(fontSize: 11, color: Colors.deepOrange),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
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

    // 4. Execution
    setState(() => _isBatchCleaning = true);

    int totalDeletedFiles = 0;
    int totalDeletedBytes = 0;
    int leaseConflictCount = 0;
    int downloadSkippedCount = 0;
    final otherFailures = <String>[];
    final successfullyCleanedCompKeys = <String>{};

    try {
      // Clean exclusive keys per comic (isolated lease failures)
      for (final entry in exclusiveKeysByComic.entries) {
        final compKey = entry.key;
        final keys = entry.value;
        if (keys.isEmpty) continue;

        final res = await StorageDeletionService.deletePureCoverAndPreviewCaches(
          candidateCoverKeys: keys,
        );

        totalDeletedFiles += res.deletedFiles;
        totalDeletedBytes += res.deletedBytes;

        if (res.deletedFiles > 0) {
          successfullyCleanedCompKeys.add(compKey);
        }

        for (final f in res.failures) {
          if (f.path == 'batch' || f.reason.contains('租约')) {
            leaseConflictCount++;
          } else if (f.reason.contains('下载') || f.reason.contains('写入')) {
            downloadSkippedCount++;
          } else {
            otherFailures.add(f.reason);
          }
        }
      }

      // Clean shared keys strictly among selected pure-cover comics
      if (sharedSelectedKeys.isNotEmpty) {
        final res = await StorageDeletionService.deletePureCoverAndPreviewCaches(
          candidateCoverKeys: sharedSelectedKeys,
        );
        totalDeletedFiles += res.deletedFiles;
        totalDeletedBytes += res.deletedBytes;
        for (final f in res.failures) {
          if (f.path == 'batch' || f.reason.contains('租约')) {
            leaseConflictCount++;
          } else if (f.reason.contains('下载') || f.reason.contains('写入')) {
            downloadSkippedCount++;
          } else {
            otherFailures.add(f.reason);
          }
        }
        if (res.deletedFiles > 0) {
          for (final t in targets) {
            final compKey = '${t.sourceKey}:::${t.comicId}';
            final exclusiveKeys = exclusiveKeysByComic[compKey] ?? [];
            if (exclusiveKeys.isEmpty || successfullyCleanedCompKeys.contains(compKey)) {
              if (t.coverCacheKeys.any((k) => sharedSelectedKeys.contains(k))) {
                successfullyCleanedCompKeys.add(compKey);
              }
            }
          }
        }
      }
    } finally {
      if (mounted) {
        setState(() => _isBatchCleaning = false);
      }
    }

    if (!context.mounted) return;

    // 5. Honest feedback
    if (totalDeletedFiles > 0) {
      final feedbackParts = <String>[
        '已清理纯封面缓存: 释放 ${_formatBytes(totalDeletedBytes)}'.tl,
      ];
      if (otherFailures.isNotEmpty) {
        feedbackParts.add('${otherFailures.length} 项发生异常失败'.tl);
      }
      if (preservedSharedKeys.isNotEmpty) {
        feedbackParts.add('${preservedSharedKeys.length} 项受共享保护保留'.tl);
      }
      if (leaseConflictCount > 0) {
        feedbackParts.add('$leaseConflictCount 本因租约占用跳过'.tl);
      }
      if (downloadSkippedCount > 0) {
        feedbackParts.add('$downloadSkippedCount 项因下载中跳过'.tl);
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(feedbackParts.join('，'))),
      );
    } else {
      final failParts = <String>[];
      if (otherFailures.isNotEmpty) {
        failParts.add('清理失败: ${otherFailures.length} 项发生异常 (${otherFailures.toSet().take(2).join("; ")})'.tl);
      }
      if (leaseConflictCount > 0) {
        failParts.add('清理失败: $leaseConflictCount 本待删除漫画正在阅读或转换，无法获取删除租约'.tl);
      }
      if (downloadSkippedCount > 0) {
        failParts.add('清理跳过: $downloadSkippedCount 项封面切片因正在下载或写入中跳过'.tl);
      }
      if (preservedSharedKeys.isNotEmpty && totalCandidateKeysCount == 0) {
        failParts.add('无独占缓存可清理：所有相关封面 (${preservedSharedKeys.length} 项) 均被其他有效漫画共享引用并受保护'.tl);
      }

      String failMsg;
      if (failParts.isNotEmpty) {
        failMsg = failParts.join('；');
      } else {
        failMsg = '没有符合条件的纯封面预览缓存可清理'.tl;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(failMsg)),
      );
    }

    // 6. Single unified refresh (if deleted > 0)
    if (totalDeletedFiles > 0) {
      await StorageManager().scan();
      await _loadUnifiedComics(force: true);
    }

    // Prune selected keys: remove successfully cleaned and prune any invalid/disappeared keys
    if (mounted) {
      final validPureCoverCompKeys = _unifiedComics
          ?.where((e) => e.kind == StorageComicEntityKind.coverPreviewOnly)
          .map((e) => '${e.sourceKey}:::${e.comicId}')
          .toSet();
      setState(() {
        _selectedPureCoverKeys.removeWhere((k) {
          if (successfullyCleanedCompKeys.contains(k)) return true;
          if (validPureCoverCompKeys != null && !validPureCoverCompKeys.contains(k)) return true;
          return false;
        });
      });
    }
  }

  // --- TAB 2: SYSTEM & FILES ENTRIES ---
  Widget _buildQuickCleanCard(BuildContext context, StorageScanSnapshot snapshot) {
    final netCache = snapshot.classifiedItems['network_image_cache']?.totalBytes ?? 0;
    final tabList = snapshot.classifiedItems['tab_list_cache']?.totalBytes ?? 0;
    final tempFiles = snapshot.classifiedItems['temp_transfer_files']?.totalBytes ?? 0;
    final logFiles = snapshot.classifiedItems['log_files']?.totalBytes ?? 0;
    final metaCache = snapshot.classifiedItems['comic_meta_cache.db']?.totalBytes ?? 0;

    final cleanableBytes = netCache + tabList + tempFiles + logFiles + metaCache;
    if (cleanableBytes <= 0) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.blue.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.blue.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.auto_awesome, color: Colors.blue, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '发现可释放的缓存与临时空间'.tl,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                Text(
                  '包含网络切片图片与系统日志，可释放 ${_formatBytes(cleanableBytes)}'.tl,
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ),
          ),
          FilledButton.tonal(
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => StorageCategoryPage(
                    categoryType: StorageCategoryType.cacheAndTemp,
                    snapshot: snapshot,
                  ),
                ),
              );
            },
            child: Text('前往清理'.tl),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryTiles(BuildContext context, StorageScanSnapshot snapshot) {
    final comicsBytes = snapshot.classifiedItems['local_comics']?.totalBytes ?? 0;
    final comicsFiles = snapshot.classifiedItems['local_comics']?.fileCount ?? 0;

    var cacheBytes = 0;
    var cacheFiles = 0;
    for (final k in ['network_image_cache', 'tab_list_cache', 'temp_transfer_files', 'log_files', 'webview_runtime', 'comic_meta_cache.db']) {
      cacheBytes += snapshot.classifiedItems[k]?.totalBytes ?? 0;
      cacheFiles += snapshot.classifiedItems[k]?.fileCount ?? 0;
    }

    var dbBytes = 0;
    var dbFiles = 0;
    for (final k in ['local.db', 'history.db', 'local_favorite.db', 'events.db', 'cache.db', 'tag_mapping.db', 'cookie.db', 'reading_timeline.db', 'comic_sources_and_credentials', 'app_configuration']) {
      dbBytes += snapshot.classifiedItems[k]?.totalBytes ?? 0;
      dbFiles += snapshot.classifiedItems[k]?.fileCount ?? 0;
    }

    var mediaBytes = 0;
    var mediaFiles = 0;
    for (final k in ['custom_backgrounds', 'favorite_covers', 'image_favorites_media', 'reading_timeline_media']) {
      mediaBytes += snapshot.classifiedItems[k]?.totalBytes ?? 0;
      mediaFiles += snapshot.classifiedItems[k]?.fileCount ?? 0;
    }

    var iosBytes = 0;
    var iosFiles = 0;
    for (final k in ['ios_inbox', 'ios_documents_user_files', 'ios_webkit_data', 'ios_http_storages', 'ios_preferences', 'ios_tmp_files']) {
      iosBytes += snapshot.classifiedItems[k]?.totalBytes ?? 0;
      iosFiles += snapshot.classifiedItems[k]?.fileCount ?? 0;
    }

    final showIosCategory = Platform.isIOS || iosBytes > 0;

    return Column(
      children: [
        _categoryTile(
          context,
          icon: Icons.menu_book,
          iconColor: Colors.green,
          title: '本地已下载漫画'.tl,
          subtitle: '点击切换至「按漫画管理」查看'.tl,
          bytes: comicsBytes,
          fileCount: comicsFiles,
          onTapOverride: () {
            setState(() {
              _selectedTab = 0;
              _selectedFilter = ComicFilterType.downloaded;
            });
          },
          categoryType: StorageCategoryType.comics,
          snapshot: snapshot,
        ),
        _categoryTile(
          context,
          icon: Icons.bolt,
          iconColor: Colors.blue,
          title: '可再生缓存与临时文件'.tl,
          subtitle: '网络图片、标签页缓存与运行日志'.tl,
          bytes: cacheBytes,
          fileCount: cacheFiles,
          categoryType: StorageCategoryType.cacheAndTemp,
          snapshot: snapshot,
        ),
        _categoryTile(
          context,
          icon: Icons.storage,
          iconColor: Colors.orange,
          title: '数据库与阅读记录 (只读)'.tl,
          subtitle: '核心 SQLite 库、阅读记录及伴生文件'.tl,
          bytes: dbBytes,
          fileCount: dbFiles,
          categoryType: StorageCategoryType.databases,
          snapshot: snapshot,
        ),
        _categoryTile(
          context,
          icon: Icons.photo_library,
          iconColor: Colors.purple,
          title: '封面、背景与收藏资产'.tl,
          subtitle: '收藏夹封面、自定义背景、单页收藏与时间线附件'.tl,
          bytes: mediaBytes,
          fileCount: mediaFiles,
          categoryType: StorageCategoryType.mediaAssets,
          snapshot: snapshot,
        ),
        if (showIosCategory)
          _categoryTile(
            context,
            icon: Icons.apple,
            iconColor: Colors.indigo,
            title: 'iOS 容器托管数据 (只读)'.tl,
            subtitle: 'Documents、WebKit、HTTPStorages与tmp'.tl,
            bytes: iosBytes,
            fileCount: iosFiles,
            categoryType: StorageCategoryType.iosContainer,
            snapshot: snapshot,
          ),
      ],
    );
  }

  Widget _categoryTile(
    BuildContext context, {
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required int bytes,
    required int fileCount,
    required StorageCategoryType categoryType,
    required StorageScanSnapshot snapshot,
    VoidCallback? onTapOverride,
  }) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        leading: Icon(icon, color: iconColor),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
        subtitle: Text(
          '$subtitle\n${_formatBytes(bytes)} | ${'@count files'.tlParams({'count': fileCount})}',
          style: const TextStyle(fontSize: 11),
        ),
        isThreeLine: true,
        trailing: const Icon(Icons.chevron_right),
        onTap: onTapOverride ??
            () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => StorageCategoryPage(
                    categoryType: categoryType,
                    snapshot: snapshot,
                  ),
                ),
              );
            },
      ),
    );
  }

  Widget _buildAllFilesFallbackCard(BuildContext context, StorageScanSnapshot snapshot) {
    return Card(
      color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      child: ListTile(
        leading: const Icon(Icons.folder_copy_outlined, size: 28, color: Colors.blueGrey),
        title: Text(
          '全部物理文件 (All Files Explorer)'.tl,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
        ),
        subtitle: Text(
          '按目录层级浏览或查看全部已扫描文件。未归类物理文件标注“用途待确认”，不隐藏、不丢弃。'.tl,
          style: const TextStyle(fontSize: 11),
        ),
        trailing: const Icon(Icons.arrow_forward),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => StorageCategoryPage(
                categoryType: StorageCategoryType.allFiles,
                snapshot: snapshot,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildPolicyFooter(BuildContext context, StorageScanSnapshot snapshot) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.verified_outlined, size: 16, color: Colors.green),
                const SizedBox(width: 6),
                Text(
                  '物理守恒验证: ${snapshot.isPhysicallyConserved ? "完全守恒".tl : "不守恒".tl}'.tl,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '扫描根路径: ${snapshot.scanRoots.map((r) => r.path).join(", ")}'.tl,
              style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.outline),
            ),
            const SizedBox(height: 4),
            Text(
              Platform.isIOS
                  ? '注：iOS 系统「设置 → iPhone 存储空间」采用十进制标准（1 GB = 1,000,000,000 字节）。此处为应用数据容器逻辑文件大小，不包含只读 App 安装包本体 (Bundle) 以及 APFS 物理块分配/系统 Purgeable 缓存差异。'.tl
                  : '注：此处统计为应用私有数据目录与外部存储的实际文件逻辑大小，不包含只读安装包自身以及文件系统块分配开销。对标系统设置采用十进制标准（1 GB = 1,000,000,000 字节）。'.tl,
              style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.outline),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusChip(StorageScanStatus status) {
    switch (status) {
      case StorageScanStatus.scanning:
        return Chip(
          label: Text('扫描中...'.tl, style: TextStyle(fontSize: 11)),
          avatar: SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        );
      case StorageScanStatus.complete:
        return Chip(
          label: Text('扫描完成'.tl, style: TextStyle(fontSize: 11, color: Colors.green)),
          avatar: Icon(Icons.check_circle, size: 14, color: Colors.green),
        );
      case StorageScanStatus.partial:
        return Chip(
          label: Text('部分完成'.tl, style: TextStyle(fontSize: 11, color: Colors.deepOrange)),
          avatar: Icon(Icons.error_outline, size: 14, color: Colors.deepOrange),
        );
    }
  }

  bool _matchesFilter(StorageComicEntity e, ComicFilterType filter) {
    switch (filter) {
      case ComicFilterType.all:
        return true;
      case ComicFilterType.downloaded:
        return e.isDownloaded || e.downloadedFiles > 0;
      case ComicFilterType.onlineCache:
        return e.readingCacheFiles > 0;
      case ComicFilterType.coverPreview:
        return e.coverThumbnailFiles > 0;
      case ComicFilterType.backgroundFavorites:
        return e.backgroundFiles > 0 || e.imageFavoritesFiles > 0 || e.favoriteCoverFiles > 0;
      case ComicFilterType.multipleAssets:
        return e.hasMultipleAssetTypes;
    }
  }
}

class _BarSegment {
  final String name;
  final int bytes;
  final Color color;

  _BarSegment(this.name, this.bytes, this.color);
}
