import 'package:flutter/material.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/reading_stats.dart';
import 'package:venera/foundation/tag_mapping.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/utils/tags_translation.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/utils/time.dart';

class ReadingStatsPage extends StatefulWidget {
  const ReadingStatsPage({super.key, this.routeObserver});

  final RouteObserver<PageRoute<dynamic>>? routeObserver;

  @override
  State<ReadingStatsPage> createState() => _ReadingStatsPageState();
}

class _ReadingStatsPageState extends State<ReadingStatsPage> with RouteAware {
  String? _selectedSource;
  String _selectedDimension = 'genre';
  String _selectedTimeRange = 'all';
  List<String> _sources = [];
  List<Map<String, dynamic>> _topComics = [];
  List<Map<String, dynamic>> _topTags = [];
  List<History> _topComicHistories = [];
  Map<String, ComicMetaRecord> _metaByKey = const {};

  String get _readingStatsDisplayMode =>
      (appdata.settings['readingStatsDisplayMode'] ?? 'list') as String;

  @override
  void initState() {
    super.initState();
    _loadSources();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute && widget.routeObserver != null) {
      widget.routeObserver!.subscribe(this, route);
    }
  }

  @override
  void dispose() {
    if (widget.routeObserver != null) {
      widget.routeObserver!.unsubscribe(this);
    }
    super.dispose();
  }

  @override
  void didPopNext() {
    super.didPopNext();
    if (mounted) {
      _loadSources();
    }
  }

  void _loadSources() {
    final db = LocalManager().db;
    final rows = db.select('''
      SELECT source_key FROM reading_sessions
      UNION
      SELECT source_key FROM reading_stats
      ORDER BY source_key;
    ''');
    _sources = rows.map((r) => r['source_key'] as String).toList();
    // add 'All' option at front
    _sources.insert(0, 'all');
    if (_selectedSource == null && _sources.isNotEmpty) {
      _selectedSource = _sources.first;
    }
    setState(() {});
    if (_selectedSource != null) {
      _refreshData();
    }
  }

  int? _getStartTime() {
    final now = DateTime.now();
    switch (_selectedTimeRange) {
      case 'today':
        return DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
      case 'week':
        return DateTime(
          now.year,
          now.month,
          now.day,
        ).subtract(Duration(days: now.weekday - 1)).millisecondsSinceEpoch;
      case 'month':
        return DateTime(now.year, now.month, 1).millisecondsSinceEpoch;
      default:
        return null;
    }
  }

  Future<List<Map<String, dynamic>>> _loadTopComics() async {
    if (_selectedSource == null) return const <Map<String, dynamic>>[];
    try {
      final db = LocalManager().db;
      if (_selectedSource == 'all') {
        if (_getStartTime() != null) {
          final rows = db.select(
            'SELECT source_key, comic_id, SUM(seconds) as total_seconds, MAX(last_read_at) as last_read_at FROM reading_sessions WHERE last_read_at >= ? GROUP BY source_key, comic_id ORDER BY total_seconds DESC LIMIT ?;',
            [_getStartTime()!, _limitOrDefault(50)],
          );
          return rows
              .map(
                (r) => {
                  'source_key': r['source_key'],
                  'comic_id': r['comic_id'],
                  'total_seconds': (r['total_seconds'] as int?) ?? 0,
                  'last_read_at': r['last_read_at'],
                },
              )
              .toList();
        }

        final rows = db.select(
          'SELECT source_key, comic_id, total_seconds, last_read_at FROM reading_stats ORDER BY total_seconds DESC LIMIT ?;',
          [_limitOrDefault(50)],
        );
        return rows
            .map(
              (r) => {
                'source_key': r['source_key'],
                'comic_id': r['comic_id'],
                'total_seconds': r['total_seconds'],
                'last_read_at': r['last_read_at'],
              },
            )
            .toList();
      }

      final rows = await ReadingStatsManager().getTopComics(
        _selectedSource!,
        limit: 50,
        startTime: _getStartTime(),
      );
      return rows
          .map(
            (r) => {
              'source_key': _selectedSource,
              'comic_id': r['comic_id'],
              'total_seconds': r['total_seconds'],
              'last_read_at': r['last_read_at'],
            },
          )
          .toList();
    } catch (e, s) {
      Log.error(
        'ReadingStatsPage',
        'Failed to load Top Comics for ${_selectedSource ?? "all"}',
        s,
      );
      return const <Map<String, dynamic>>[];
    }
  }

  Future<List<History>> _loadComicHistories(
    List<Map<String, dynamic>> rows,
  ) async {
    final histories = <History>[];
    try {
      for (final row in rows) {
        final sourceKey = row['source_key'] as String? ?? 'local';
        final cid = row['comic_id'] as String? ?? '';
        History? h;
        try {
          final ct = ComicType.fromKey(sourceKey);
          h = HistoryManager().find(cid, ct);
        } catch (_) {
          h = null;
        }
        final meta = _metaByKey['$sourceKey@$cid'];
        if (h == null) {
          h = History.fromMap({
            'type': ComicType.fromKey(sourceKey).value,
            'time': DateTime.now().millisecondsSinceEpoch,
            'title': (meta?.title?.isNotEmpty ?? false) ? meta!.title! : cid,
            'subtitle': meta?.author ?? meta?.subtitle ?? '',
            'cover': meta?.cover ?? '',
            'ep': 0,
            'page': 0,
            'id': cid,
            'readEpisode': <String>[],
            'max_page': meta?.maxPage,
          });
        } else {
          // History non-empty fields win; metadata only fills blanks.
          if (h.title.isEmpty && (meta?.title?.isNotEmpty ?? false)) {
            h.title = meta!.title!;
          }
          if (h.cover.isEmpty && (meta?.cover?.isNotEmpty ?? false)) {
            h.cover = meta!.cover!;
          }
          if (h.subtitle.isEmpty && (meta?.author?.isNotEmpty ?? false)) {
            h.subtitle = meta!.author!;
          }
        }
        histories.add(h);
      }
    } catch (e, s) {
      Log.error('ReadingStatsPage', 'Failed to build Top Comics histories', s);
    }
    return histories;
  }

  Future<List<Map<String, dynamic>>> _loadTopTags() async {
    if (_selectedSource == null) return const <Map<String, dynamic>>[];
    try {
      var rtags = await ReadingStatsManager().getTopTags(
        _selectedSource ?? 'all',
        limit: 50,
        dimension: _selectedDimension,
        startTime: _getStartTime(),
      );
      final mapper = TagMappingManager();
      final Map<String, Map<String, int>> ag = {};
      for (final row in rtags) {
        final raw = (row['tag'] as String?) ?? '';
        final mapped = mapper.resolveCanonicalTag(raw) ?? raw;
        final displayTag = mapped == raw
            ? TagsTranslation.translateTag(raw)
            : mapped;
        final secs = (row['total_seconds'] as int?) ?? 0;
        final cnt = (row['comic_count'] as int?) ?? 0;
        ag.putIfAbsent(displayTag, () => {'total': 0, 'count': 0});
        ag[displayTag]!['total'] = ag[displayTag]!['total']! + secs;
        ag[displayTag]!['count'] = ag[displayTag]!['count']! + cnt;
      }
      final items = ag.entries
          .map(
            (e) => {
              'tag': e.key,
              'total_seconds': e.value['total'],
              'comic_count': e.value['count'],
            },
          )
          .toList();
      items.sort(
        (a, b) =>
            (b['total_seconds'] as int).compareTo(a['total_seconds'] as int),
      );
      return items;
    } catch (e, s) {
      Log.error(
        'ReadingStatsPage',
        'Failed to load Top Tags for ${_selectedSource ?? "all"}',
        s,
      );
      return const <Map<String, dynamic>>[];
    }
  }

  Future<void> _switchDimension(String newDim) async {
    if (newDim == _selectedDimension) return;
    setState(() => _selectedDimension = newDim);
    final nextTags = await _loadTopTags();
    if (!mounted) return;
    setState(() => _topTags = nextTags);
  }

  void _refreshData() async {
    if (_selectedSource == null) return;
    final nextTopComics = await _loadTopComics();
    // One batch metadata lookup for the whole ranking pool (never
    // per-row queries inside build()).
    try {
      _metaByKey = ComicMetaCache().getByKeys(
        nextTopComics.map(
          (r) =>
              '${r['source_key'] as String? ?? 'local'}@${r['comic_id'] as String? ?? ''}',
        ),
      );
    } catch (_) {
      _metaByKey = const {};
    }
    final nextTopTags = await _loadTopTags();
    final nextHistories = await _loadComicHistories(nextTopComics);
    if (!mounted) return;
    setState(() {
      _topComics = nextTopComics;
      _topTags = nextTopTags;
      _topComicHistories = nextHistories;
    });
  }

  _ComicDisplayData _displayForRow(Map<String, dynamic> row) {
    final sourceKey = (row['source_key'] as String?) ?? 'local';
    final comicId = (row['comic_id'] as String?) ?? '';
    final totalSeconds = (row['total_seconds'] as int?) ?? 0;
    History? history;
    try {
      final ct = ComicType.fromKey(sourceKey);
      history = HistoryManager().find(comicId, ct);
    } catch (_) {
      history = null;
    }
    final meta = _metaByKey['$sourceKey@$comicId'];
    history ??= History.fromMap({
      'type': ComicType.fromKey(sourceKey).value,
      'time': DateTime.now().millisecondsSinceEpoch,
      'title': (meta?.title?.isNotEmpty ?? false) ? meta!.title! : comicId,
      'subtitle': meta?.author ?? meta?.subtitle ?? '',
      'cover': meta?.cover ?? '',
      'ep': 0,
      'page': 0,
      'id': comicId,
      'readEpisode': <String>[],
      'max_page': meta?.maxPage,
    });
    final title = history.title.isNotEmpty
        ? history.title
        : ((meta?.title?.isNotEmpty ?? false) ? meta!.title! : comicId);
    final cover = history.cover.isNotEmpty
        ? history.cover
        : (meta?.cover ?? '');
    if (history.cover.isEmpty && cover.isNotEmpty) history.cover = cover;
    return _ComicDisplayData(
      sourceKey: sourceKey,
      comicId: comicId,
      title: title,
      subtitle: history.subtitle,
      author: (meta?.author?.isNotEmpty ?? false) ? meta!.author : null,
      totalSeconds: totalSeconds,
      history: history,
    );
  }

  List<_ComicDisplayData> _buildComicDisplayRows() {
    return _topComics.map(_displayForRow).toList();
  }

  Map<String, dynamic> _getOverviewData() {
    final displayRows = _buildComicDisplayRows();
    final totalSeconds = displayRows.fold<int>(
      0,
      (sum, row) => sum + row.totalSeconds,
    );
    final uniqueComics = <String>{};
    for (final row in displayRows) {
      uniqueComics.add('${row.sourceKey}|${row.comicId}');
    }

    String longestTitle = '暂无记录'.tl;
    int longestSeconds = 0;
    if (displayRows.isNotEmpty) {
      final row = displayRows.reduce(
        (a, b) => a.totalSeconds >= b.totalSeconds ? a : b,
      );
      longestSeconds = row.totalSeconds;
      longestTitle = row.title;
    }

    return {
      'totalSeconds': totalSeconds,
      'comicCount': uniqueComics.length,
      'longestTitle': longestTitle,
      'longestSeconds': longestSeconds,
    };
  }

  Widget _buildTopComicsList() {
    final displayRows = _buildComicDisplayRows();
    final maxValue = displayRows.isEmpty
        ? 1.0
        : displayRows
              .map((e) => e.totalSeconds)
              .reduce((a, b) => a > b ? a : b)
              .toDouble();

    return SliverList(
      delegate: SliverChildBuilderDelegate((context, index) {
        final row = displayRows[index];
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                child: Text(
                  '${index + 1}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if ((row.author?.isNotEmpty ?? false) &&
                        row.author != row.subtitle)
                      Text(
                        row.author!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                      ),
                    if (row.subtitle.isNotEmpty)
                      Text(
                        row.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                      ),
                    const SizedBox(height: 4),
                    HorizontalBarChart(
                      label: '',
                      value: row.totalSeconds.toDouble(),
                      maxValue: maxValue,
                      height: 8,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 90,
                child: Text(
                  formatReadingDuration(row.totalSeconds),
                  textAlign: TextAlign.right,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ],
          ),
        );
      }, childCount: displayRows.length),
    );
  }

  int _limitOrDefault(int v) => v;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12.0),
      child: SmoothCustomScrollView(
        slivers: [
          SliverAppbar(
            title: Text('Reading Stats'.tl),
            actions: [
              IconButton(
                icon: const Icon(Icons.refresh),
                onPressed: _refreshData,
                tooltip: 'Refresh'.tl,
              ),
            ],
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 12.0,
                vertical: 8.0,
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 420;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Source: '),
                          if (_sources.isEmpty) const Text('No data'),
                          if (_sources.isNotEmpty)
                            DropdownButton<String>(
                              value: _selectedSource,
                              items: _sources
                                  .map(
                                    (s) => DropdownMenuItem(
                                      value: s,
                                      child: Text(
                                        s,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v == null) return;
                                setState(() => _selectedSource = v);
                                _refreshData();
                              },
                            ),
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('Time: '.tl),
                          DropdownButton<String>(
                            value: _selectedTimeRange,
                            items: [
                              DropdownMenuItem(
                                value: 'all',
                                child: Text('All'.tl),
                              ),
                              DropdownMenuItem(
                                value: 'today',
                                child: Text('Today'.tl),
                              ),
                              DropdownMenuItem(
                                value: 'week',
                                child: Text('This week'.tl),
                              ),
                              DropdownMenuItem(
                                value: 'month',
                                child: Text('This month'.tl),
                              ),
                            ],
                            onChanged: (v) {
                              if (v == null || v == _selectedTimeRange) return;
                              setState(() => _selectedTimeRange = v);
                              _refreshData();
                            },
                          ),
                        ],
                      ),
                      if (compact) const SizedBox(width: 0, height: 0),
                    ],
                  );
                },
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final overview = _getOverviewData();
                    final entries = <Widget>[
                      _SummaryMetric(
                        label: '总阅读时长'.tl,
                        value: formatReadingDuration(
                          (overview['totalSeconds'] as int?) ?? 0,
                        ),
                        highlight: true,
                      ),
                      _SummaryMetric(
                        label: '漫画数'.tl,
                        value: '${overview['comicCount']}',
                      ),
                      _SummaryMetric(
                        label: '最久的一部'.tl,
                        value: overview['longestTitle'] as String,
                        subtitle: formatReadingDuration(
                          (overview['longestSeconds'] as int?) ?? 0,
                        ),
                      ),
                    ];

                    final crossAxisCount = constraints.maxWidth > 720 ? 3 : 1;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final entry in entries)
                          SizedBox(
                            width:
                                (constraints.maxWidth -
                                    (crossAxisCount - 1) * 12) /
                                crossAxisCount,
                            child: entry,
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Top Comics'.tl,
                      style: const TextStyle(fontSize: 16),
                    ),
                  ),
                  DropdownButton<String>(
                    value: _readingStatsDisplayMode,
                    items: const [
                      DropdownMenuItem(value: 'list', child: Text('List')),
                      DropdownMenuItem(value: 'card', child: Text('Card')),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      appdata.settings['readingStatsDisplayMode'] = value;
                      appdata.saveData();
                      setState(() {});
                    },
                  ),
                ],
              ),
            ),
          ),
          if (_readingStatsDisplayMode == 'list')
            _buildTopComicsList()
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 12.0),
              sliver: SliverGridComics(
                filterScope: FilterScope.local,
                comics: _topComicHistories,
                badgeBuilder: (c) => ComicSource.find(c.sourceKey)?.name,
                overlayBuilder: (c) {
                  final match = _topComics.firstWhere(
                    (entry) =>
                        (entry['source_key'] as String? ?? 'local') ==
                            c.sourceKey &&
                        (entry['comic_id'] as String? ?? '') == c.id,
                    orElse: () => <String, dynamic>{},
                  );
                  final totalSeconds = (match['total_seconds'] as int?) ?? 0;
                  if (totalSeconds <= 0) return const SizedBox.shrink();

                  final isDetailed =
                      appdata.settings['comicDisplayMode'] == 'detailed';

                  String label;
                  if (isDetailed) {
                    label = formatReadingDuration(totalSeconds);
                  } else {
                    if (totalSeconds < 3600) {
                      final m = totalSeconds ~/ 60;
                      final s = totalSeconds % 60;
                      label = '$m:${s.toString().padLeft(2, '0')}';
                    } else {
                      final h = totalSeconds ~/ 3600;
                      final m = (totalSeconds % 3600) ~/ 60;
                      label = '$h h $m m';
                    }
                  }

                  final paddingH = isDetailed ? 5.0 : 3.5;
                  final paddingV = isDetailed ? 1.5 : 1.0;
                  final radius = isDetailed ? 4.0 : 3.0;
                  final fontSize = isDetailed ? 11.0 : 9.5;

                  return Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: paddingH,
                      vertical: paddingV,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(radius),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: fontSize,
                        fontWeight: FontWeight.w500,
                        color: Colors.white,
                      ),
                    ),
                  );
                },
                menuBuilder: (c) => [],
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(
                left: 12.0,
                top: 12.0,
                bottom: 8.0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Top Tags'.tl, style: const TextStyle(fontSize: 16)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        label: Text('Genres'.tl),
                        selected: _selectedDimension == 'genre',
                        onSelected: (_) => _switchDimension('genre'),
                      ),
                      ChoiceChip(
                        label: Text('Region'.tl),
                        selected: _selectedDimension == 'region',
                        onSelected: (_) => _switchDimension('region'),
                      ),
                      ...LocalManager()
                          .getAllDefinedDimensions()
                          .where((d) => d != 'genre' && d != 'region')
                          .map(
                            (dimension) => ChoiceChip(
                              label: Text(dimension),
                              selected: _selectedDimension == dimension,
                              onSelected: (_) => _switchDimension(dimension),
                            ),
                          ),
                      ChoiceChip(
                        label: Text('All'.tl),
                        selected: _selectedDimension == 'all',
                        onSelected: (_) => _switchDimension('all'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          SliverList(
            delegate: SliverChildBuilderDelegate((context, i) {
              final row = _topTags[i];
              final total = (row['total_seconds'] as int?) ?? 0;
              final count = (row['comic_count'] as int?) ?? 0;
              final maxValue = _topTags.isEmpty
                  ? 1.0
                  : (_topTags
                            .map((item) => (item['total_seconds'] as int?) ?? 0)
                            .reduce((a, b) => a > b ? a : b))
                        .toDouble();
              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(row['tag'] ?? ''),
                          const SizedBox(height: 4),
                          HorizontalBarChart(
                            label: '',
                            value: total.toDouble(),
                            maxValue: maxValue,
                            height: 8,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${formatReadingDuration(total)} • $count comics',
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }, childCount: _topTags.length),
          ),
        ],
      ),
    );
  }
}

class _ComicDisplayData {
  const _ComicDisplayData({
    required this.sourceKey,
    required this.comicId,
    required this.title,
    required this.subtitle,
    this.author,
    required this.totalSeconds,
    required this.history,
  });

  final String sourceKey;
  final String comicId;
  final String title;
  final String subtitle;
  final String? author;
  final int totalSeconds;
  final History history;
}

class HorizontalBarChart extends StatelessWidget {
  const HorizontalBarChart({
    super.key,
    required this.label,
    required this.value,
    required this.maxValue,
    this.height = 8,
  });

  final String label;
  final double value;
  final double maxValue;
  final double height;

  @override
  Widget build(BuildContext context) {
    final safeMax = maxValue <= 0 ? 1.0 : maxValue;
    final ratio = (value / safeMax).clamp(0.0, 1.0);
    return Row(
      children: [
        if (label.isNotEmpty) ...[
          SizedBox(width: 80, child: Text(label)),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Container(
            height: height,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(height / 2),
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: ratio,
                child: Container(
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary,
                    borderRadius: BorderRadius.circular(height / 2),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({
    required this.label,
    required this.value,
    this.subtitle,
    this.highlight = false,
  });

  final String label;
  final String value;
  final String? subtitle;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: style.labelMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          value,
          style: (highlight ? style.headlineSmall : style.titleLarge)?.copyWith(
            fontWeight: highlight ? FontWeight.w700 : FontWeight.w600,
          ),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(
            subtitle!,
            style: style.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}
