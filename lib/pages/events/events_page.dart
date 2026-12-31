import 'dart:async';
import 'package:venera/utils/translations.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/event_manager.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/pages/events/activity/activity_card.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/pages/events/activity_aggregator.dart';
import 'package:venera/pages/events/activity_model.dart';
import 'package:venera/pages/reader/reader.dart';

enum ActivityFilter { all, reading, browse, favorite, search, capture }

class _ActivityDisplayEntry {
  const _ActivityDisplayEntry.header(this.label) : activity = null;
  const _ActivityDisplayEntry.activity(this.activity) : label = null;

  final String? label;
  final Activity? activity;

  bool get isHeader => label != null;
}

class EventsPage extends StatefulWidget {
  const EventsPage({super.key, this.showScaffold = true});

  final bool showScaffold;

  @override
  State<EventsPage> createState() => _EventsPageState();
}

class _EventsPageState extends State<EventsPage> {
  static const int _windowBatchSize = 300;
  static const int _scrollThresholdPx = 200;

  List<EventRecord> _rawEvents = [];
  List<Activity> _rawActivities = [];
  ActivityFilter _currentTypeFilter = ActivityFilter.all;
  String _searchQuery = '';
  bool _isSearchExpanded = false;
  bool _isLoading = false;
  bool _isLoadingMore = false;
  bool _isSilentRefreshing = false;
  bool _hasMoreEvents = true;
  int _eventOffset = 0;
  final ScrollController _scrollController = ScrollController();

  Timer? _debounceTimer;
  int _refreshSeq = 0;
  bool _hasPendingRefresh = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScroll);
    EventManager().addListener(_onEventManagerUpdated);
    _loadWindow(reset: true);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    EventManager().removeListener(_onEventManagerUpdated);
    _debounceTimer?.cancel();
    super.dispose();
  }

  void _onEventManagerUpdated() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 300), () {
      if (mounted) {
        _silentRefresh();
      }
    });
  }

  Future<void> _silentRefresh() async {
    if (_isLoading || _isLoadingMore || _isSilentRefreshing) {
      _hasPendingRefresh = true;
      return;
    }

    _hasPendingRefresh = false;
    final currentSeq = ++_refreshSeq;
    _isSilentRefreshing = true;

    final currentCount = _rawEvents.length;
    final queryLimit =
        currentCount > _windowBatchSize ? currentCount : _windowBatchSize;

    try {
      final events = await EventManager().getEvents(
        limit: queryLimit,
        offset: 0,
      );

      if (!mounted || currentSeq != _refreshSeq) {
        return;
      }

      _rawEvents = List<EventRecord>.from(events);
      _eventOffset = _rawEvents.length;
      _hasMoreEvents = events.length >= queryLimit;
      _rawActivities = ActivityAggregator.resolve(_rawEvents);

      if (mounted) {
        setState(() {});
      }
    } finally {
      _isSilentRefreshing = false;
      if (mounted && _hasPendingRefresh) {
        _hasPendingRefresh = false;
        _silentRefresh();
      }
    }
  }

  Future<void> _loadWindow({bool reset = false}) async {
    if (_isLoading || _isLoadingMore) {
      return;
    }

    final willReset = reset || _rawEvents.isEmpty;
    if (willReset) {
      _eventOffset = 0;
      _hasMoreEvents = true;
      _refreshSeq++;
    }

    setState(() {
      if (willReset) {
        _isLoading = true;
      } else {
        _isLoadingMore = true;
      }
    });

    try {
      final events = await EventManager().getEvents(
        limit: _windowBatchSize,
        offset: willReset ? 0 : _eventOffset,
      );

      if (!mounted) {
        return;
      }

      if (willReset) {
        _rawEvents = List<EventRecord>.from(events);
      } else {
        _rawEvents.addAll(events);
      }

      _eventOffset = _rawEvents.length;
      _hasMoreEvents = events.length >= _windowBatchSize;
      _rawActivities = ActivityAggregator.resolve(_rawEvents);

      if (mounted) {
        setState(() {});
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isLoadingMore = false;
        });
        if (_hasPendingRefresh) {
          _hasPendingRefresh = false;
          _silentRefresh();
        }
      }
    }
  }

  Future<void> _refresh() async {
    await _loadWindow(reset: true);
  }

  Future<void> _loadMoreIfNeeded() async {
    if (_isLoading || _isLoadingMore || _isSilentRefreshing || !_hasMoreEvents) {
      return;
    }
    await _loadWindow();
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) {
      return;
    }

    final position = _scrollController.position;
    if (position.extentAfter <= _scrollThresholdPx) {
      _loadMoreIfNeeded();
    }
  }

  List<Activity> _filterActivities(List<Activity> source) {
    final query = _searchQuery.trim().toLowerCase();
    final filtered = source.where((activity) {
      switch (_currentTypeFilter) {
        case ActivityFilter.all:
          return true;
        case ActivityFilter.reading:
          return activity is ReadingActivity;
        case ActivityFilter.browse:
          return activity is BrowseActivity;
        case ActivityFilter.favorite:
          return activity is FavoriteActivity ||
              activity is ImageFavoriteActivity ||
              (activity is ReadingActivity &&
                  activity.collectedImages.isNotEmpty);
        case ActivityFilter.search:
          return activity is SearchActivity;
        case ActivityFilter.capture:
          return activity is ImageCaptureActivity;
      }
    }).toList();

    if (query.isEmpty) {
      return filtered;
    }

    return filtered.where((activity) {
      final values = <String>[];

      switch (activity) {
        case ReadingActivity(
          :final title,
          :final comicId,
          :final chapterId,
          :final sourceKey,
        ):
          values.addAll([title, comicId, chapterId ?? '', sourceKey ?? '']);
          break;
        case BrowseActivity(:final items):
          for (final item in items) {
            values.addAll([item.title, item.comicId, item.sourceKey ?? '']);
          }
          break;
        case FavoriteActivity(:final items):
          for (final item in items) {
            values.addAll([item.title, item.comicId, item.sourceKey ?? '']);
          }
          break;
        case ImageFavoriteActivity(
          :final title,
          :final comicId,
          :final chapterId,
          :final epName,
          :final sourceKey,
        ):
          values.addAll([
            title,
            comicId,
            chapterId ?? '',
            epName,
            sourceKey ?? '',
          ]);
          break;
        case SearchActivity(:final query, :final sourceKey):
          values.addAll([query, sourceKey ?? '']);
          break;
        case ImageCaptureActivity(
          :final title,
          :final comicId,
          :final sourceKey,
        ):
          values.addAll([title, comicId, sourceKey ?? '']);
          break;
        case FallbackActivity(
          :final rawType,
          :final description,
          :final sourceKey,
        ):
          values.addAll([rawType, description, sourceKey ?? '']);
          break;
        default:
          break;
      }

      return values.any((value) => value.toLowerCase().contains(query));
    }).toList();
  }

  List<_ActivityDisplayEntry> _buildDisplayEntries() {
    final visibleActivities = _filterActivities(_rawActivities);
    final groups = <String, List<Activity>>{
      'Today': <Activity>[],
      'Yesterday': <Activity>[],
      'Older': <Activity>[],
    };

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));

    for (final activity in visibleActivities) {
      final localDate = DateTime.fromMillisecondsSinceEpoch(
        activity.timestamp,
      ).toLocal();
      final date = DateTime(localDate.year, localDate.month, localDate.day);
      final label = date == today
          ? 'Today'
          : (date == yesterday ? 'Yesterday' : 'Older');
      groups[label]!.add(activity);
    }

    final entries = <_ActivityDisplayEntry>[];
    for (final label in ['Today', 'Yesterday', 'Older']) {
      final items = groups[label]!;
      if (items.isEmpty) {
        continue;
      }
      entries.add(_ActivityDisplayEntry.header(label));
      for (final activity in items) {
        entries.add(_ActivityDisplayEntry.activity(activity));
      }
    }

    return entries;
  }

  void _openComic({
    required String id,
    required String sourceKey,
    String? title,
    String? cover,
  }) {
    if (id.isEmpty || sourceKey.isEmpty) {
      return;
    }
    TabletDualPaneController.openComicFromList(
      id: id,
      sourceKey: sourceKey,
      title: title,
      cover: cover,
    );
  }

  void _openReader({
    required String id,
    required String sourceKey,
    int? chapter,
    int? page,
  }) {
    if (id.isEmpty || sourceKey.isEmpty) {
      return;
    }
    App.rootContext.to(
      () => ReaderWithLoading(
        id: id,
        sourceKey: sourceKey,
        initialEp: chapter,
        initialPage: page,
      ),
    );
  }

  void _openSearch(SearchActivity activity) {
    if (activity.isAggregatedSearch) {
      TabRouter.openAggregatedSearch(
        keyword: activity.query,
        fallbackContext: context,
      );
      return;
    }

    final sourceKey = activity.sourceKey ?? '';
    final options = activity.rawOptions.whereType<String>().toList(
      growable: false,
    );
    TabRouter.openSearch(
      text: activity.query,
      sourceKey: sourceKey.isEmpty ? 'all' : sourceKey,
      options: options.isEmpty ? null : options,
      fallbackContext: context,
    );
  }

  void _openBrowseItem(BrowseComicItem item) {
    final sourceKey = item.sourceKey ?? '';
    if (sourceKey.isEmpty) {
      return;
    }
    _openComic(
      id: item.comicId,
      sourceKey: sourceKey,
      title: item.title,
      cover: item.cover,
    );
  }

  void _openReadingActivity(ReadingActivity activity) {
    if (activity.comicId.isEmpty || (activity.sourceKey ?? '').isEmpty) {
      return;
    }
    _openReader(
      id: activity.comicId,
      sourceKey: activity.sourceKey ?? '',
      chapter: int.tryParse(activity.chapterId ?? ''),
      page: activity.page,
    );
  }

  void _openImageAttachment(
    Activity activity,
    ImageFavoriteAttachment attachment,
  ) {
    final comicId = switch (activity) {
      ReadingActivity(:final comicId) => comicId,
      ImageFavoriteActivity(:final comicId) => comicId,
      _ => null,
    };
    final sourceKey = switch (activity) {
      ReadingActivity(:final sourceKey) => sourceKey,
      ImageFavoriteActivity(:final sourceKey) => sourceKey,
      _ => null,
    };
    if ((comicId ?? '').isEmpty || (sourceKey ?? '').isEmpty) {
      return;
    }
    _openReader(
      id: comicId!,
      sourceKey: sourceKey!,
      chapter:
          attachment.ep ??
          int.tryParse(
            (switch (activity) {
                  ReadingActivity(:final chapterId) => chapterId,
                  ImageFavoriteActivity(:final chapterId) => chapterId,
                  _ => null,
                }) ??
                '',
          ),
      page: attachment.page,
    );
  }

  void _openFallback(FallbackActivity activity) {
    final metadata = activity.rawMetadata ?? const <String, dynamic>{};
    final comicId =
        (metadata['comicId'] ?? metadata['comic_id'] ?? metadata['id'])
            as String?;
    final sourceKey =
        (metadata['sourceKey'] ?? metadata['source_key']) as String?;
    if ((comicId ?? '').isEmpty || (sourceKey ?? '').isEmpty) {
      return;
    }
    _openComic(
      id: comicId!,
      sourceKey: sourceKey!,
      title: metadata['title'] as String?,
      cover: metadata['cover'] as String?,
    );
  }

  Widget _buildFilterBar() {
    final filters = <ActivityFilter, String>{
      ActivityFilter.all: '全部'.tl,
      ActivityFilter.reading: '阅读'.tl,
      ActivityFilter.browse: '浏览'.tl,
      ActivityFilter.favorite: '收藏'.tl,
      ActivityFilter.search: '搜索'.tl,
      ActivityFilter.capture: '抓取'.tl,
    };

    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
            width: 0.6,
          ),
        ),
      ),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: filters.length,
        itemBuilder: (context, index) {
          final entry = filters.entries.elementAt(index);
          final isSelected = _currentTypeFilter == entry.key;
          return ChoiceChip(
            label: Text(entry.value),
            selected: isSelected,
            onSelected: (_) => setState(() {
              _currentTypeFilter = entry.key;
            }),
            showCheckmark: false,
          );
        },
        separatorBuilder: (_, __) => const SizedBox(width: 8),
      ),
    );
  }

  Widget _buildSearchField() {
    return SizedBox(
      width: 220,
      child: TextField(
        autofocus: true,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: 'Search activities',
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 10,
          ),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(999)),
          filled: true,
        ),
        onChanged: (value) {
          setState(() {
            _searchQuery = value;
          });
        },
      ),
    );
  }

  Widget _buildPageBody(BuildContext context) {
    final displayEntries = _buildDisplayEntries();

    if (_isLoading && _rawEvents.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_rawEvents.isEmpty) {
      return Center(child: Text('暂无活动记录'.tl));
    }

    if (displayEntries.isEmpty) {
      return Center(child: Text('没有匹配的活动'.tl));
    }

    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView.builder(
        controller: _scrollController,
        itemCount: displayEntries.length + (_isLoadingMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (_isLoadingMore && index == displayEntries.length) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            );
          }

          final entry = displayEntries[index];
          if (entry.isHeader) {
            return Container(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
              child: Text(
                entry.label ?? '',
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
            );
          }

          final activity = entry.activity!;
          return ActivityCard(
            key: ValueKey(activity.id),
            activity: activity,
            onSearchActivityTap: (searchActivity) =>
                _openSearch(searchActivity),
            onBrowseComicTap: (item) => _openBrowseItem(item),
            onFavoriteActivityTap: (favoriteActivity) {
              if (favoriteActivity.items.isEmpty) {
                return;
              }
              _openBrowseItem(favoriteActivity.items.first);
            },
            onFallbackTap: (fallbackActivity) =>
                _openFallback(fallbackActivity),
            onReadingComicTap: (readingActivity) => _openComic(
              id: readingActivity.comicId,
              sourceKey: readingActivity.sourceKey ?? '',
              title: readingActivity.title,
              cover: readingActivity.cover,
            ),
            onContinueReading: activity is ReadingActivity
                ? () => _openReadingActivity(activity)
                : null,
            onImageTap: (attachment) =>
                _openImageAttachment(activity, attachment),
            onImageFavoriteActivityTap: (favoriteActivity) => _openComic(
              id: favoriteActivity.comicId,
              sourceKey: favoriteActivity.sourceKey ?? '',
              title: favoriteActivity.title,
            ),
            onImageCaptureComicTap: (captureActivity) => _openComic(
              id: captureActivity.comicId,
              sourceKey: captureActivity.sourceKey ?? '',
              title: captureActivity.title,
              cover: captureActivity.cover,
            ),
            onImageCaptureImageTap: (captureActivity) {
              final file = File(captureActivity.imagePath);
              if (!file.existsSync()) {
                return;
              }
              showDialog(
                context: context,
                builder: (dialogContext) => Dialog.fullscreen(
                  child: SafeArea(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: InteractiveViewer(
                            child: Image.file(file, fit: BoxFit.contain),
                          ),
                        ),
                        Positioned(
                          top: 12,
                          right: 12,
                          child: IconButton(
                            onPressed: () => Navigator.of(dialogContext).pop(),
                            icon: const Icon(Icons.close),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.showScaffold) {
      final topInset = App.isDesktop ? MediaQuery.of(context).padding.top : 0.0;
      return Padding(
        padding: EdgeInsets.only(top: topInset),
        child: Column(
          children: [
            _buildFilterBar(),
            Expanded(child: _buildPageBody(context)),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Activity Feed'),
        actions: [
          if (_isSearchExpanded)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: _buildSearchField(),
            )
          else
            IconButton(
              tooltip: 'Search',
              onPressed: () {
                setState(() {
                  _isSearchExpanded = !_isSearchExpanded;
                  if (!_isSearchExpanded) {
                    _searchQuery = '';
                  }
                });
              },
              icon: const Icon(Icons.search),
            ),
        ],
      ),
      body: Column(
        children: [
          _buildFilterBar(),
          Expanded(child: _buildPageBody(context)),
        ],
      ),
    );
  }
}
