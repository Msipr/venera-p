import 'dart:async';
import 'package:venera/utils/translations.dart';

import 'package:flutter/material.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/events/events_page.dart';
import 'package:venera/pages/reading_timeline/entry_editor_page.dart';
import 'package:venera/pages/reading_timeline/reading_timeline_view.dart';
import 'package:venera/pages/reading_timeline/tag_management_page.dart';

/// Shared Records container switching cleanly between Reading Timeline and Reading Events.
///
/// Persists the selected child view via `appdata.settings['recordsHubTab']` locally (`saveData(false)`).
class RecordsHubPage extends StatefulWidget {
  final ReadingTimelineManager? manager;
  final Widget Function(BuildContext)? eventsViewBuilder;

  const RecordsHubPage({
    super.key,
    this.manager,
    this.eventsViewBuilder,
  });

  @override
  State<RecordsHubPage> createState() => _RecordsHubPageState();
}

class _RecordsHubPageState extends State<RecordsHubPage> {
  late String _activeTab;
  final ValueNotifier<ReadingTag?> _tagFilterNotifier = ValueNotifier<ReadingTag?>(null);

  @override
  void initState() {
    super.initState();
    _activeTab = appdata.settings.recordsHubTab;
  }

  @override
  void dispose() {
    _tagFilterNotifier.dispose();
    super.dispose();
  }

  void _selectTab(String tab) {
    if (_activeTab == tab) return;
    setState(() {
      _activeTab = tab;
    });
    appdata.settings['recordsHubTab'] = tab;
    unawaited(appdata.saveData(false));
  }

  Future<void> _openCreateMoment(BuildContext context) async {
    await ReadingEntryEditorPage.show(
      context,
      manager: widget.manager ?? ReadingTimelineManager.instance,
      initialRecordType: ReadingRecordType.moment,
      initialComicContext: ComicChapterContext.empty,
    );
  }

  Future<void> _openTagManagement(BuildContext context) async {
    final selectedTag = await Navigator.of(context).push<ReadingTag>(
      MaterialPageRoute<ReadingTag>(
        builder: (_) => TagManagementPage(
          manager: widget.manager ?? ReadingTimelineManager.instance,
        ),
      ),
    );
    if (selectedTag != null && mounted) {
      if (_activeTab != 'timeline') {
        _selectTab('timeline');
      }
      _tagFilterNotifier.value = selectedTag;
    }
  }

  @override
  Widget build(BuildContext context) {
    final topInset = App.isDesktop ? MediaQuery.of(context).padding.top : 0.0;
    final isTimeline = _activeTab != 'events';
    final effectiveManager = widget.manager ?? ReadingTimelineManager.instance;

    return Padding(
      padding: EdgeInsets.only(top: topInset),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 420;
                final segmentStyle = isCompact
                    ? ButtonStyle(
                        visualDensity: VisualDensity.compact,
                        padding: WidgetStateProperty.all(
                          const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      )
                    : null;

                return Row(
                  children: [
                    Expanded(
                      child: SegmentedButton<String>(
                        key: const ValueKey('records_hub_segmented_button'),
                        showSelectedIcon: !isCompact,
                        style: segmentStyle,
                        segments: [
                          ButtonSegment<String>(
                            value: 'timeline',
                            label: Text(
                              '评价'.tl,
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                            ),
                            icon: isCompact
                                ? null
                                : const Icon(
                                    Icons.rate_review_outlined,
                                    size: 18,
                                  ),
                          ),
                          ButtonSegment<String>(
                            value: 'events',
                            label: Text(
                              '事件'.tl,
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                            ),
                            icon: isCompact
                                ? null
                                : const Icon(
                                    Icons.event_note_outlined,
                                    size: 18,
                                  ),
                          ),
                        ],
                        selected: {isTimeline ? 'timeline' : 'events'},
                        onSelectionChanged: (selection) {
                          if (selection.isNotEmpty) {
                            _selectTab(selection.first);
                          }
                        },
                      ),
                    ),
                    if (isTimeline) ...[
                      const SizedBox(width: 6),
                      IconButton.outlined(
                        key: const ValueKey('hub_manage_tags_button'),
                        tooltip: '标签管理'.tl,
                        style: isCompact
                            ? IconButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              )
                            : null,
                        onPressed: () => _openTagManagement(context),
                        icon: const Icon(Icons.label_outline, size: 20),
                      ),
                      const SizedBox(width: 6),
                      if (isCompact)
                        IconButton.filledTonal(
                          key: const ValueKey('hub_write_moment_button'),
                          tooltip: '写记录'.tl,
                          onPressed: () => _openCreateMoment(context),
                          icon: const Icon(Icons.edit_note, size: 20),
                        )
                      else
                        FilledButton.tonalIcon(
                          key: const ValueKey('hub_write_moment_button'),
                          onPressed: () => _openCreateMoment(context),
                          icon: const Icon(Icons.edit_note, size: 18),
                          label: Text(
                            '写记录'.tl,
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                    ],
                  ],
                );
              },
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: isTimeline
                ? ReadingTimelineView(
                    key: const PageStorageKey('records_hub_timeline'),
                    manager: effectiveManager,
                    showComicHeaderOnCards: true,
                    tagFilterNotifier: _tagFilterNotifier,
                  )
                : (widget.eventsViewBuilder != null
                      ? widget.eventsViewBuilder!(context)
                      : MediaQuery.removePadding(
                          context: context,
                          removeTop: true,
                          child: const EventsPage(
                            key: PageStorageKey('events'),
                            showScaffold: false,
                          ),
                        )),
          ),
        ],
      ),
    );
  }
}
