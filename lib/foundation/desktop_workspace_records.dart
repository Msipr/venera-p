import 'package:venera/foundation/desktop_close_snapshot.dart';
import 'package:venera/foundation/tab_system.dart';

enum WorkspaceRecordScope { pane, desktop }

enum WorkspaceRecordKind { history, bookmark }

/// Unified view over pane-level and desktop-level history/bookmarks.
/// Restore dispatch: pane -> target pane only (existing tab_overview flow);
/// desktop -> new desktop by default (DesktopManager.restoreFromCloseSnapshot).
class UnifiedWorkspaceRecord {
  const UnifiedWorkspaceRecord({
    required this.id,
    required this.scope,
    required this.kind,
    required this.name,
    required this.savedAt,
    required this.tabCount,
    this.paneSide,
    this.desktopEntry,
  });
  final String id;
  final WorkspaceRecordScope scope;
  final WorkspaceRecordKind kind;
  final String name;
  final int savedAt;
  final int tabCount;
  final String? paneSide;
  final DesktopCloseSnapshotEntry? desktopEntry;
}

List<UnifiedWorkspaceRecord> unifiedWorkspaceRecords(
  List<DesktopCloseSnapshotEntry> desktopEntries,
) {
  final out = <UnifiedWorkspaceRecord>[];
  for (final r in WorkspaceHistoryManager.instance.allRecords) {
    out.add(
      UnifiedWorkspaceRecord(
        id: r.id,
        scope: WorkspaceRecordScope.pane,
        kind: WorkspaceRecordKind.history,
        name: r.tabTitlesSummary.isEmpty ? 'Pane history' : r.tabTitlesSummary,
        savedAt: r.savedAt,
        tabCount: r.tabCount,
        paneSide: r.paneSide,
      ),
    );
  }
  for (final b in WorkspaceBookmarkManager.instance.bookmarks) {
    out.add(
      UnifiedWorkspaceRecord(
        id: b.id,
        scope: WorkspaceRecordScope.pane,
        kind: WorkspaceRecordKind.bookmark,
        name: b.name,
        savedAt: b.updatedAt,
        tabCount: b.tabCount,
        paneSide: b.paneSide,
      ),
    );
  }
  for (final e in desktopEntries) {
    final s = e.snapshot;
    if (s == null) continue;
    out.add(
      UnifiedWorkspaceRecord(
        id: s.snapshotId,
        scope: WorkspaceRecordScope.desktop,
        kind: s.isBookmark
            ? WorkspaceRecordKind.bookmark
            : WorkspaceRecordKind.history,
        name: s.name,
        savedAt: s.closedAt,
        tabCount: s.totalBusinessTabCount,
        desktopEntry: e,
      ),
    );
  }
  out.sort((a, b) => b.savedAt.compareTo(a.savedAt));
  return out;
}
