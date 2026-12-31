import 'package:flutter/material.dart';
import 'package:venera/foundation/desktop_close_snapshot.dart';
import 'package:venera/foundation/desktop_manager.dart';
import 'package:venera/foundation/desktop_workspace_records.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/utils/translations.dart';

/// Shared safe-close trigger that routes through [DesktopManager.closeDesktopWithResult]
/// and displays a clear error dialog when pre-close snapshot persistence fails.
Future<bool> runSafeCloseDesktopWithFeedback(
  BuildContext context,
  DesktopInstance desktop, {
  DesktopCloseSnapshotStore? snapshotStore,
}) async {
  final result = await DesktopManager.instance.closeDesktopWithResult(
    desktop.desktopId,
    snapshotStore: snapshotStore,
  );
  if (!result.success && context.mounted) {
    final String message;
    switch (result.status) {
      case DesktopCloseStatus.alreadyClosing:
        message = 'Desktop is already closing'.tl;
        break;
      case DesktopCloseStatus.snapshotFailed:
        message =
            '${'Failed to save desktop snapshot before closing'.tl}${result.error != null ? '\n${result.error}' : ''}';
        break;
      case DesktopCloseStatus.aborted:
      case DesktopCloseStatus.notFound:
      case DesktopCloseStatus.closed:
        return result.success;
    }
    await showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        title: Text('Closing failed'.tl),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('OK'.tl),
          ),
        ],
      ),
    );
  }
  return result.success;
}

/// Shared rename dialog for a [DesktopInstance].
Future<void> showRenameDesktopDialog(
  BuildContext context,
  DesktopInstance desktop,
) async {
  final result = await showDialog<String>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => _RenameDesktopDialog(initialName: desktop.name),
  );
  if (result != null) {
    final trimmed = result.trim();
    if (trimmed.isNotEmpty) {
      DesktopManager.instance.renameDesktop(desktop.desktopId, trimmed);
    }
  }
}

class _RenameDesktopDialog extends StatefulWidget {
  const _RenameDesktopDialog({required this.initialName});

  final String initialName;

  @override
  State<_RenameDesktopDialog> createState() => _RenameDesktopDialogState();
}

class _RenameDesktopDialogState extends State<_RenameDesktopDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Rename desktop'.tl),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: 'Desktop name'.tl,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel'.tl),
        ),
        FilledButton(onPressed: _submit, child: Text('OK'.tl)),
      ],
    );
  }
}

/// Miniature dual-pane schematic displaying a desktop's independent [splitRatio]
/// and left/right business tab presence.
class DesktopSchematicPreview extends StatelessWidget {
  const DesktopSchematicPreview({
    super.key,
    required this.splitRatio,
    required this.hasLeftBusinessTabs,
    required this.hasRightBusinessTabs,
    this.isActive = false,
    this.width = 48,
    this.height = 34,
    this.dividerKey,
  });

  final double splitRatio;
  final bool hasLeftBusinessTabs;
  final bool hasRightBusinessTabs;
  final bool isActive;
  final double width;
  final double height;
  final Key? dividerKey;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ratio = splitRatio.clamp(0.05, 0.95);
    final leftColor = hasLeftBusinessTabs
        ? (isActive
              ? cs.primary.withValues(alpha: 0.34)
              : cs.secondary.withValues(alpha: 0.28))
        : (isActive
              ? cs.primaryContainer.withValues(alpha: 0.55)
              : cs.surfaceContainerHighest.withValues(alpha: 0.55));
    final rightColor = hasRightBusinessTabs
        ? (isActive
              ? cs.primary.withValues(alpha: 0.44)
              : cs.tertiary.withValues(alpha: 0.28))
        : cs.surfaceContainerLow.withValues(alpha: 0.65);

    return Container(
      width: width,
      height: height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isActive ? cs.primary : cs.outlineVariant,
          width: isActive ? 2.0 : 1.0,
        ),
        color: cs.surface,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final innerW = constraints.maxWidth;
          final innerH = constraints.maxHeight;
          const dividerW = 1.5;
          final leftW = ((innerW - dividerW) * ratio).clamp(
            0.0,
            innerW - dividerW,
          );
          return Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                width: leftW,
                height: innerH,
                child: ColoredBox(color: leftColor),
              ),
              Positioned(
                left: leftW + dividerW,
                top: 0,
                right: 0,
                height: innerH,
                child: ColoredBox(color: rightColor),
              ),
              Positioned(
                key: dividerKey,
                left: leftW,
                top: 0,
                width: dividerW,
                height: innerH,
                child: ColoredBox(color: isActive ? cs.primary : cs.outline),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Application-level modal desktop multitasking overview & closed snapshot drawer.
class DesktopOverviewSheet extends StatefulWidget {
  const DesktopOverviewSheet({
    super.key,
    this.initialShowSnapshots = false,
    this.snapshotStore,
  });

  final bool initialShowSnapshots;
  final DesktopCloseSnapshotStore? snapshotStore;

  static Future<void> show(
    BuildContext context, {
    bool initialShowSnapshots = false,
    DesktopCloseSnapshotStore? snapshotStore,
  }) {
    return showDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      builder: (ctx) => Dialog.fullscreen(
        child: DesktopOverviewSheet(
          initialShowSnapshots: initialShowSnapshots,
          snapshotStore: snapshotStore,
        ),
      ),
    );
  }

  @override
  State<DesktopOverviewSheet> createState() => _DesktopOverviewSheetState();
}

class _DesktopOverviewSheetState extends State<DesktopOverviewSheet> {
  late bool _showSnapshots = widget.initialShowSnapshots;
  bool _loadingSnapshots = false;
  List<DesktopCloseSnapshotEntry> _snapshotEntries = const [];

  DesktopCloseSnapshotStore get _store =>
      widget.snapshotStore ?? DesktopCloseSnapshotStore.instance;

  @override
  void initState() {
    super.initState();
    _store.addListener(_onStoreChanged);
    if (_showSnapshots) {
      _refreshSnapshots();
    }
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChanged);
    super.dispose();
  }

  void _onStoreChanged() {
    if (_showSnapshots && mounted) {
      _refreshSnapshots();
    }
  }

  Future<void> _refreshSnapshots() async {
    setState(() => _loadingSnapshots = true);
    try {
      final list = await _store.listEntries();
      if (!mounted) return;
      setState(() {
        _snapshotEntries = list;
        _loadingSnapshots = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingSnapshots = false);
    }
  }

  Future<void> _handleRestoreSnapshot(
    DesktopCloseSnapshotEntry entry, {
    bool replaceCurrent = false,
  }) async {
    TabRouter.ensureSessionProvidersInitialized();
    final res = await DesktopManager.instance.restoreFromCloseSnapshot(
      entry,
      snapshotStore: _store,
      replaceCurrent: replaceCurrent,
    );
    if (!mounted) return;
    if (res.success) {
      Navigator.of(context, rootNavigator: true).pop();
      return;
    }
    final String detail;
    switch (res.status) {
      case DesktopRestoreStatus.unsupportedVersion:
        detail = 'Unsupported snapshot version'.tl;
        break;
      case DesktopRestoreStatus.corruptSnapshot:
        detail = 'Corrupt snapshot'.tl;
        break;
      case DesktopRestoreStatus.restoreFailed:
      case DesktopRestoreStatus.restored:
        detail = 'Restore failed'.tl;
        break;
    }
    await showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        title: Text('Restore failed'.tl),
        content: Text(detail),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('OK'.tl),
          ),
        ],
      ),
    );
  }

  Future<void> _handleBookmarkDesktop(DesktopInstance desktop) async {
    try {
      await DesktopManager.instance.bookmarkDesktop(
        desktop.desktopId,
        snapshotStore: _store,
      );
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Desktop bookmarked'.tl)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('${'Bookmark failed'.tl}: $e')));
      }
    }
  }

  Future<void> _handleRenameBookmark(DesktopCloseSnapshotEntry entry) async {
    final controller = TextEditingController(text: entry.snapshot?.name ?? '');
    final name = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        title: Text('Rename bookmark'.tl),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Cancel'.tl),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: Text('OK'.tl),
          ),
        ],
      ),
    );
    if (name != null && name.trim().isNotEmpty) {
      await _store.renameBookmark(entry, name);
      await _refreshSnapshots();
    }
  }

  Future<void> _handleDeleteSnapshot(DesktopCloseSnapshotEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        title: Text('Delete'.tl),
        content: Text('Delete this snapshot?'.tl),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Cancel'.tl),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('Delete'.tl),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _store.deleteEntry(entry);
      await _refreshSnapshots();
    }
  }

  String _formatTimestamp(int millis) {
    if (millis <= 0) return '--';
    final dt = DateTime.fromMillisecondsSinceEpoch(millis);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).width < 520;
    return Scaffold(
      appBar: AppBar(
        leading: _showSnapshots
            ? IconButton(
                tooltip: 'Back'.tl,
                icon: const Icon(Icons.arrow_back),
                onPressed: () => setState(() => _showSnapshots = false),
              )
            : IconButton(
                tooltip: 'Close'.tl,
                icon: const Icon(Icons.close),
                onPressed: () =>
                    Navigator.of(context, rootNavigator: true).pop(),
              ),
        title: ListenableBuilder(
          listenable: DesktopManager.instance,
          builder: (context, _) {
            if (_showSnapshots) {
              return Text('Closed snapshots'.tl);
            }
            return Text(
              '${'Desktops'.tl} (${DesktopManager.instance.desktopCount})',
            );
          },
        ),
        actions: _showSnapshots
            ? [
                IconButton(
                  tooltip: 'Close'.tl,
                  icon: const Icon(Icons.close),
                  onPressed: () =>
                      Navigator.of(context, rootNavigator: true).pop(),
                ),
              ]
            : [
                if (compact) ...[
                  IconButton(
                    key: const ValueKey('desktop-overview-snapshots-btn'),
                    tooltip: 'Closed snapshots'.tl,
                    onPressed: () {
                      setState(() => _showSnapshots = true);
                      _refreshSnapshots();
                    },
                    icon: const Icon(Icons.history),
                  ),
                  IconButton.filledTonal(
                    key: const ValueKey('desktop-overview-new-btn'),
                    tooltip: 'New desktop'.tl,
                    onPressed: () {
                      DesktopManager.instance.createDesktop();
                    },
                    icon: const Icon(Icons.add),
                  ),
                  const SizedBox(width: 8),
                ] else ...[
                  TextButton.icon(
                    key: const ValueKey('desktop-overview-snapshots-btn'),
                    onPressed: () {
                      setState(() => _showSnapshots = true);
                      _refreshSnapshots();
                    },
                    icon: const Icon(Icons.history),
                    label: Text('Closed snapshots'.tl),
                  ),
                  const SizedBox(width: 4),
                  FilledButton.tonalIcon(
                    key: const ValueKey('desktop-overview-new-btn'),
                    onPressed: () {
                      DesktopManager.instance.createDesktop();
                    },
                    icon: const Icon(Icons.add),
                    label: Text('New desktop'.tl),
                  ),
                  const SizedBox(width: 12),
                ],
              ],
      ),
      body: _showSnapshots ? _buildSnapshotsBody(cs) : _buildDesktopsBody(cs),
    );
  }

  Widget _buildDesktopsBody(ColorScheme cs) {
    return ListenableBuilder(
      listenable: DesktopManager.instance,
      builder: (context, _) {
        final manager = DesktopManager.instance;
        final desktops = manager.desktops;
        return ReorderableListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          buildDefaultDragHandles: false,
          itemCount: desktops.length,
          onReorder: (oldIndex, newIndex) {
            var targetIndex = newIndex;
            if (targetIndex > oldIndex) {
              targetIndex -= 1;
            }
            manager.reorderDesktop(oldIndex, targetIndex);
          },
          itemBuilder: (context, index) {
            final desktop = desktops[index];
            final isActive = desktop.desktopId == manager.activeDesktopId;
            return _DesktopOverviewCard(
              key: ValueKey('desktop-overview-card-${desktop.desktopId}'),
              index: index,
              desktop: desktop,
              isActive: isActive,
              isClosing: manager.isClosingDesktop(desktop.desktopId),
              onTap: () {
                manager.switchDesktop(desktop.desktopId);
                Navigator.of(context, rootNavigator: true).pop();
              },
              onRename: () => showRenameDesktopDialog(context, desktop),
              onBookmark: () => _handleBookmarkDesktop(desktop),
              onClose: () => runSafeCloseDesktopWithFeedback(
                context,
                desktop,
                snapshotStore: _store,
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSnapshotsBody(ColorScheme cs) {
    if (_loadingSnapshots) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_snapshotEntries.isEmpty) {
      return Center(
        child: Text(
          'No closed snapshots'.tl,
          style: TextStyle(color: cs.onSurfaceVariant),
        ),
      );
    }
    final unified = unifiedWorkspaceRecords(_snapshotEntries);
    final paneCount = unified
        .where((r) => r.scope == WorkspaceRecordScope.pane)
        .length;
    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      itemCount: _snapshotEntries.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        if (index == 0) {
          return ListTile(
            key: const ValueKey('unified-workspace-records-summary'),
            leading: const Icon(Icons.layers_outlined),
            title: Text(
              '${'Desktop'.tl}: ${_snapshotEntries.length} · Pane: $paneCount',
            ),
            subtitle: Text(
              'Desktop records restore to a new desktop by default'.tl,
            ),
          );
        }
        final entry = _snapshotEntries[index - 1];
        if (!entry.isValid) {
          final reasonLabel = entry.isUnsupportedVersion
              ? 'Unsupported snapshot version'.tl
              : 'Corrupt snapshot'.tl;
          return Card(
            key: ValueKey('closed-snapshot-invalid-${entry.snapshotId}'),
            child: ListTile(
              leading: Icon(Icons.error_outline, color: cs.error),
              title: Text(reasonLabel),
              subtitle: Text(
                '${'Cannot restore'.tl} · ${_formatTimestamp(entry.sortTimestamp)}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: IconButton(
                key: ValueKey('closed-snapshot-delete-${entry.snapshotId}'),
                tooltip: 'Delete'.tl,
                icon: Icon(Icons.delete_outline, color: cs.error),
                onPressed: () => _handleDeleteSnapshot(entry),
              ),
            ),
          );
        }

        final snap = entry.snapshot!;
        final leftSummary = snap.leftActiveSummary ?? 'Home'.tl;
        final rightSummary = snap.rightActiveSummary ?? '-';
        return Card(
          key: ValueKey('closed-snapshot-card-${snap.snapshotId}'),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                DesktopSchematicPreview(
                  splitRatio: snap.splitRatio,
                  hasLeftBusinessTabs: snap.leftNonHomeCount > 0,
                  hasRightBusinessTabs: snap.rightTabCount > 0,
                  width: 52,
                  height: 36,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${snap.isBookmark ? '★' : '◷'} ${snap.name} · ${'Desktop'.tl}',
                        style: Theme.of(context).textTheme.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _formatTimestamp(snap.closedAt),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Left: @left · Right: @right'.tlParams({
                          'left': '${snap.leftNonHomeCount} ($leftSummary)',
                          'right': '${snap.rightTabCount} ($rightSummary)',
                        }),
                        style: Theme.of(context).textTheme.bodySmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  key: ValueKey('closed-snapshot-restore-${snap.snapshotId}'),
                  onPressed: () => _handleRestoreSnapshot(entry),
                  child: Text('Restore'.tl),
                ),
                PopupMenuButton<String>(
                  key: ValueKey('closed-snapshot-menu-${snap.snapshotId}'),
                  onSelected: (v) {
                    if (v == 'replace') {
                      _handleRestoreSnapshot(entry, replaceCurrent: true);
                    } else if (v == 'rename') {
                      _handleRenameBookmark(entry);
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'replace',
                      child: Text('Replace current desktop'.tl),
                    ),
                    if (snap.isBookmark)
                      PopupMenuItem(
                        value: 'rename',
                        child: Text('Rename bookmark'.tl),
                      ),
                  ],
                ),
                const SizedBox(width: 4),
                IconButton(
                  key: ValueKey('closed-snapshot-delete-${snap.snapshotId}'),
                  tooltip: 'Delete'.tl,
                  icon: Icon(Icons.delete_outline, color: cs.error),
                  onPressed: () => _handleDeleteSnapshot(entry),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DesktopOverviewCard extends StatelessWidget {
  const _DesktopOverviewCard({
    super.key,
    required this.index,
    required this.desktop,
    required this.isActive,
    required this.isClosing,
    required this.onTap,
    required this.onRename,
    required this.onClose,
    required this.onBookmark,
  });

  final int index;
  final DesktopInstance desktop;
  final bool isActive;
  final bool isClosing;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onClose;
  final VoidCallback onBookmark;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([
        desktop,
        desktop.leftController,
        desktop.rightController,
      ]),
      builder: (context, _) {
        final leftNonHome = desktop.leftController.tabs
            .where((t) => !t.isHome)
            .length;
        final rightCount = desktop.rightController.tabs.length;
        final leftActiveTitle =
            desktop.leftController.activeTab?.title ?? 'Home'.tl;
        final rightActiveTitle =
            desktop.rightController.activeTab?.title ?? '-';
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: isActive ? cs.primary : cs.outlineVariant,
              width: isActive ? 2.0 : 1.0,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  DesktopSchematicPreview(
                    splitRatio: desktop.splitRatio,
                    hasLeftBusinessTabs: leftNonHome > 0,
                    hasRightBusinessTabs: rightCount > 0,
                    isActive: isActive,
                    width: 56,
                    height: 38,
                    dividerKey: ValueKey(
                      'overview-divider-${desktop.desktopId}',
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                desktop.name,
                                style: Theme.of(context).textTheme.titleMedium,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (isActive) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: cs.primaryContainer,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  'Active'.tl,
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(color: cs.onPrimaryContainer),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Left: @left · Right: @right'.tlParams({
                            'left': '$leftNonHome ($leftActiveTitle)',
                            'right': '$rightCount ($rightActiveTitle)',
                          }),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: ValueKey(
                      'desktop-overview-bookmark-${desktop.desktopId}',
                    ),
                    tooltip: 'Bookmark desktop'.tl,
                    icon: const Icon(Icons.bookmark_add_outlined, size: 20),
                    onPressed: onBookmark,
                  ),
                  IconButton(
                    key: ValueKey(
                      'desktop-overview-rename-${desktop.desktopId}',
                    ),
                    tooltip: 'Rename'.tl,
                    icon: const Icon(Icons.edit_outlined, size: 20),
                    onPressed: onRename,
                  ),
                  IconButton(
                    key: ValueKey(
                      'desktop-overview-close-${desktop.desktopId}',
                    ),
                    tooltip: 'Close desktop'.tl,
                    icon: isClosing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.close, size: 20),
                    onPressed: isClosing ? null : onClose,
                  ),
                  ReorderableDragStartListener(
                    index: index,
                    child: const Padding(
                      padding: EdgeInsets.all(6),
                      child: Icon(Icons.drag_handle),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
