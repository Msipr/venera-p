import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/context.dart';
import 'package:venera/foundation/image_provider/cached_image.dart';
import 'package:venera/foundation/image_provider/local_comic_image.dart';
import 'package:venera/foundation/launcher/hero_random_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/utils/translations.dart';

/// Bookshelf-style history of generated random display
/// groups (Stage 6). Records are local-only
/// ([heroRandomGroupHistoryPrefsKey] is sync-isolated);
/// deleting here never touches favorites/history data.
class HeroRandomGroupHistoryPage extends StatefulWidget {
  const HeroRandomGroupHistoryPage({
    super.key,
    this.initialRecords,
    this.onChanged,
    this.onOpenItem,
  });

  /// Injected records (tests); null reads appdata.
  final List<HeroRandomGroupRecord>? initialRecords;

  /// Called after a delete/clear has been persisted.
  final VoidCallback? onChanged;

  /// Injected item opener (tests); null opens details.
  final void Function(HeroRandomGroupItem item)? onOpenItem;

  @override
  State<HeroRandomGroupHistoryPage> createState() =>
      _HeroRandomGroupHistoryPageState();
}

class _HeroRandomGroupHistoryPageState
    extends State<HeroRandomGroupHistoryPage> {
  late List<HeroRandomGroupRecord> _records =
      widget.initialRecords ??
      parseHeroRandomGroupRecords(
        appdata.settings[heroRandomGroupHistoryPrefsKey],
      );

  void _persist() {
    appdata.settings[heroRandomGroupHistoryPrefsKey] =
        heroRandomGroupRecordsToJson(_records, _records.length);
    // Local-only key: persist without cloud sync.
    unawaited(appdata.saveData(false).catchError((_) {}));
    widget.onChanged?.call();
  }

  void _deleteRecord(HeroRandomGroupRecord record) {
    setState(() {
      _records = [
        for (final r in _records)
          if (r.id != record.id) r,
      ];
    });
    _persist();
  }

  Future<void> _confirmClear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Clear'.tl),
        content: Text('Clear all random display history?'.tl),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('Cancel'.tl),
          ),
          TextButton(
            key: const ValueKey('hero_random_history_clear_confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text('Clear'.tl),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _records = []);
    _persist();
  }

  void _openItem(HeroRandomGroupItem item) {
    if (widget.onOpenItem != null) {
      widget.onOpenItem!(item);
      return;
    }
    if (item.id.isEmpty || item.sourceKey.isEmpty) {
      context.showMessage(message: 'Source unavailable'.tl);
      return;
    }
    if (item.sourceKey == 'local') {
      LocalComic? local;
      try {
        local = LocalManager().find(item.id, ComicType.local);
      } catch (_) {
        local = null;
      }
      if (local == null) {
        context.showMessage(message: 'Comic not found'.tl);
        return;
      }
    } else if (ComicSource.all().isNotEmpty &&
        ComicSource.find(item.sourceKey) == null) {
      context.showMessage(message: 'Source unavailable'.tl);
      return;
    }
    TabletDualPaneController.openComicFromList(
      id: item.id,
      sourceKey: item.sourceKey,
      cover: item.cover,
      title: item.title,
    );
  }

  String _sourceLabel(String summary) => switch (summary) {
    'randomFavorites' => 'Random favorites'.tl,
    'randomHistory' => 'Random history'.tl,
    'randomLocal' => 'Random local'.tl,
    'randomMixed' => 'Random mixed'.tl,
    'randomTopic' => 'Random topic'.tl,
    _ => summary,
  };

  String _formatTime(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    String p(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${p(t.month)}-${p(t.day)} ${p(t.hour)}:${p(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Random Display History'.tl),
        actions: [
          if (_records.isNotEmpty)
            IconButton(
              key: const ValueKey('hero_random_history_clear'),
              tooltip: 'Clear'.tl,
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: _confirmClear,
            ),
        ],
      ),
      body: _records.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.auto_stories_outlined,
                      size: 48,
                      color: Theme.of(context).colorScheme.outline,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'No random display groups yet'.tl,
                      key: const ValueKey('hero_random_history_empty'),
                      style: Theme.of(context).textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Random groups are recorded automatically '
                              'in random mode'
                          .tl,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  '${_records.length} ${'groups'.tl}',
                  key: const ValueKey('hero_random_history_count'),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 12),
                for (final record in _records) ...[
                  _recordCard(record),
                  const SizedBox(height: 16),
                ],
              ],
            ),
    );
  }

  Widget _recordCard(HeroRandomGroupRecord record) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: ValueKey('hero_random_history_record_${record.id}'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _sourceLabel(record.sourceSummary),
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${_formatTime(record.createdAtMs)} · '
                        '${record.items.length} ${'comics'.tl}',
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: ValueKey('hero_random_history_delete_${record.id}'),
                  tooltip: 'Delete'.tl,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _deleteRecord(record),
                ),
              ],
            ),
            const SizedBox(height: 12),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 150,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: 0.60,
              ),
              itemCount: record.items.length,
              itemBuilder: (context, i) => _itemCard(record.items[i]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder() {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(
        child: Icon(Icons.image_not_supported_outlined, color: scheme.outline),
      ),
    );
  }

  Widget _cover(HeroRandomGroupItem item) {
    ImageProvider? provider;
    try {
      if (item.sourceKey == 'local') {
        final local = LocalManager().find(item.id, ComicType.local);
        if (local != null) provider = LocalComicImageProvider(local);
      } else if (item.cover.isNotEmpty) {
        provider = CachedImageProvider(
          item.cover,
          sourceKey: item.sourceKey,
          cid: item.id,
        );
      }
    } catch (_) {
      provider = null;
    }
    if (provider == null) return _placeholder();
    return Image(
      image: provider,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => _placeholder(),
    );
  }

  Widget _itemCard(HeroRandomGroupItem item) {
    final scheme = Theme.of(context).colorScheme;
    final badge = (item.groupName != null && item.groupName!.isNotEmpty)
        ? item.groupName!
        : (item.sourceKey == 'local' ? 'Local'.tl : item.sourceKey);
    return InkWell(
      key: ValueKey('hero_random_history_item_${item.key}'),
      onTap: () => _openItem(item),
      borderRadius: BorderRadius.circular(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: AspectRatio(aspectRatio: 3 / 4, child: _cover(item)),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            item.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: 2),
          Text(
            badge,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
