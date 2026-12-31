part of 'tab_system.dart';

class WorkspaceBookmark {
  static const int currentVersion = 1;
  static const String paneLeft = 'left';
  static const String paneRight = 'right';

  WorkspaceBookmark({
    String? id,
    required String paneSide,
    String? name,
    required this.paneSession,
    int? createdAt,
    int? updatedAt,
    this.version = currentVersion,
  })  : id = (id != null && id.trim().isNotEmpty) ? id : const Uuid().v4(),
        paneSide = normalizePaneSide(paneSide),
        createdAt = createdAt ?? updatedAt ?? DateTime.now().millisecondsSinceEpoch,
        updatedAt = updatedAt ?? createdAt ?? DateTime.now().millisecondsSinceEpoch,
        name = (name != null && name.trim().isNotEmpty)
            ? name.trim()
            : defaultNameFor(
                paneSide: paneSide,
                timestampMs:
                    createdAt ?? updatedAt ?? DateTime.now().millisecondsSinceEpoch,
              );

  final int version;
  final String id;
  final String paneSide; // Locked: 'left' | 'right'
  final String name;
  final TabPaneSessionData paneSession;
  final int createdAt;
  final int updatedAt;

  bool get isLeft => paneSide == paneLeft;
  bool get isRight => paneSide == paneRight;
  int get tabCount => paneSession.tabs.length;

  TabSessionEntry? get activeTabEntry {
    if (paneSession.tabs.isEmpty) return null;
    if (!paneSession.isHomeActive && paneSession.activeTabId != null) {
      for (final entry in paneSession.tabs) {
        if (entry.id == paneSession.activeTabId) {
          return entry;
        }
      }
    }
    return paneSession.tabs.first;
  }

  static String normalizePaneSide(String? paneSide) {
    if (paneSide == paneRight) return paneRight;
    return paneLeft;
  }

  static String formatTimestamp(int timestampMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(timestampMs);
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  static String defaultNameFor({
    required String paneSide,
    int? timestampMs,
  }) {
    final side = normalizePaneSide(paneSide);
    final ts = timestampMs ?? DateTime.now().millisecondsSinceEpoch;
    final prefix = side == paneRight ? '右侧工作区' : '左侧工作区';
    return '$prefix · ${formatTimestamp(ts)}';
  }

  WorkspaceBookmark copyWithName(String newName, {int? updatedAt}) {
    final trimmed = newName.trim();
    return WorkspaceBookmark(
      version: version,
      id: id,
      paneSide: paneSide,
      name: trimmed.isNotEmpty ? trimmed : name,
      paneSession: paneSession,
      createdAt: createdAt,
      updatedAt: updatedAt ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  Map<String, dynamic> toJson() => {
        'version': version,
        'id': id,
        'paneSide': paneSide,
        'name': name,
        'paneSession': paneSession.toJson(),
        'createdAt': createdAt,
        'updatedAt': updatedAt,
      };

  static WorkspaceBookmark? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    try {
      final ver = json['version'];
      if (ver != null && ver != currentVersion) {
        Log.warning(
          'WorkspaceBookmark',
          'Unsupported workspace bookmark version: $ver',
        );
        return null;
      }

      TabPaneSessionData? parsedPaneSession;
      if (json['paneSession'] is Map) {
        parsedPaneSession = TabPaneSessionData.fromJson(
          Map<String, dynamic>.from(json['paneSession'] as Map),
        );
      } else if (json['tabs'] is List) {
        parsedPaneSession = TabPaneSessionData.fromJson(json);
      }
      if (parsedPaneSession == null) return null;

      final resolvedSide = normalizePaneSide(
        json['paneSide']?.toString() ?? parsedPaneSession.paneName,
      );
      final now = DateTime.now().millisecondsSinceEpoch;
      final created = (json['createdAt'] as num?)?.toInt() ??
          (json['savedAt'] as num?)?.toInt() ??
          (json['updatedAt'] as num?)?.toInt() ??
          now;
      final updated = (json['updatedAt'] as num?)?.toInt() ?? created;

      return WorkspaceBookmark(
        version: ver is num ? ver.toInt() : currentVersion,
        id: json['id'] as String?,
        paneSide: resolvedSide,
        name: json['name'] as String?,
        paneSession: parsedPaneSession,
        createdAt: created,
        updatedAt: updated,
      );
    } catch (e, st) {
      Log.error(
        'WorkspaceBookmark',
        'Failed to parse workspace bookmark json: $e\n$st',
      );
      return null;
    }
  }
}

class WorkspaceBookmarkManager with ChangeNotifier {
  static final WorkspaceBookmarkManager instance = WorkspaceBookmarkManager._();
  WorkspaceBookmarkManager._();

  final List<WorkspaceBookmark> _bookmarks = [];
  List<WorkspaceBookmark> get bookmarks {
    init();
    return List.unmodifiable(_bookmarks);
  }

  List<WorkspaceBookmark> get leftBookmarks {
    init();
    return List.unmodifiable(_bookmarks.where((b) => b.isLeft));
  }

  List<WorkspaceBookmark> get rightBookmarks {
    init();
    return List.unmodifiable(_bookmarks.where((b) => b.isRight));
  }

  List<WorkspaceBookmark> bookmarksForPane(String paneSide) {
    init();
    return WorkspaceBookmark.normalizePaneSide(paneSide) ==
            WorkspaceBookmark.paneRight
        ? rightBookmarks
        : leftBookmarks;
  }

  bool _initialized = false;

  void init() {
    if (_initialized) return;
    _initialized = true;
    final raw = appdata.settings['workspaceBookmarks'];
    if (raw is! List) return;
    for (final item in raw) {
      if (item is! Map) continue;
      final parsed = WorkspaceBookmark.fromJson(
        Map<String, dynamic>.from(item),
      );
      if (parsed == null || parsed.paneSession.tabs.isEmpty) continue;
      _bookmarks.add(parsed);
    }
  }

  WorkspaceBookmark? savePaneSession({
    required String paneSide,
    required TabPaneSessionData paneSession,
    String? name,
    int? savedAt,
  }) {
    init();
    if (paneSession.tabs.isEmpty) return null;

    final side = WorkspaceBookmark.normalizePaneSide(paneSide);
    final ts = savedAt ?? DateTime.now().millisecondsSinceEpoch;
    final bookmark = WorkspaceBookmark(
      paneSide: side,
      name: name,
      paneSession: paneSession,
      createdAt: ts,
      updatedAt: ts,
    );

    _bookmarks.insert(0, bookmark);
    _persist();
    notifyListeners();
    return bookmark;
  }

  WorkspaceBookmark? saveCurrentPane(
    String paneSide, {
    TabPaneController? controller,
    String? name,
    int? savedAt,
  }) {
    final side = WorkspaceBookmark.normalizePaneSide(paneSide);
    TabPaneController? targetController = controller;
    if (targetController == null) {
      if (side == WorkspaceBookmark.paneRight) {
        if (!TabSessionManager.instance.isRightPaneAvailable) {
          return null;
        }
        targetController = TabSessionManager.rightControllerProvider?.call();
      } else {
        final isDual = TabSessionManager.isDualPaneProvider?.call() ?? false;
        targetController = TabSessionManager.leftControllerProvider?.call() ??
            (!isDual ? TabSessionManager.singleControllerProvider?.call() : null);
      }
    }
    if (targetController == null) return null;

    final active = targetController.activeTab;
    if (active != null && !active.isHome && active.isHydrated) {
      active.captureLatestSnapshot();
    }

    final paneSession = TabSessionManager.instance.dumpPaneSession(
      targetController,
    );
    if (paneSession == null || paneSession.tabs.isEmpty) {
      return null;
    }

    return savePaneSession(
      paneSide: side,
      paneSession: paneSession,
      name: name,
      savedAt: savedAt,
    );
  }

  WorkspaceBookmark? saveManualForController(
    TabPaneController controller, {
    String? name,
    int? savedAt,
  }) {
    final side = controller.name == WorkspaceBookmark.paneRight
        ? WorkspaceBookmark.paneRight
        : WorkspaceBookmark.paneLeft;
    return saveCurrentPane(
      side,
      controller: controller,
      name: name,
      savedAt: savedAt,
    );
  }

  bool renameBookmark(String id, String newName, {int? updatedAt}) {
    init();
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return false;
    final idx = _bookmarks.indexWhere((b) => b.id == id);
    if (idx < 0) return false;
    _bookmarks[idx] = _bookmarks[idx].copyWithName(
      trimmed,
      updatedAt: updatedAt,
    );
    _persist();
    notifyListeners();
    return true;
  }

  void removeBookmark(String id) {
    init();
    final before = _bookmarks.length;
    _bookmarks.removeWhere((b) => b.id == id);
    if (_bookmarks.length != before) {
      _persist();
      notifyListeners();
    }
  }

  void clearAll() {
    init();
    if (_bookmarks.isEmpty) return;
    _bookmarks.clear();
    _persist();
    notifyListeners();
  }

  /// Rebuilds bookmarks clearing [groupId] (id/name/times preserved),
  /// syncs settings without persisting. Returns prior list for rollback.
  List<WorkspaceBookmark> clearGroupInternal(String groupId) {
    init();
    final prior = List<WorkspaceBookmark>.of(_bookmarks);
    for (var i = 0; i < _bookmarks.length; i++) {
      final b = _bookmarks[i];
      final session = b.paneSession.withoutGroup(groupId);
      if (!identical(session, b.paneSession)) {
        _bookmarks[i] = WorkspaceBookmark(
          version: b.version,
          id: b.id,
          paneSide: b.paneSide,
          name: b.name,
          paneSession: session,
          createdAt: b.createdAt,
          updatedAt: b.updatedAt,
        );
      }
    }
    syncSettingsInternal();
    return prior;
  }

  void restoreBookmarksInternal(List<WorkspaceBookmark> prior) {
    // Inverse-patch merge by id: preserve bookmarks created during IO.
    final priorIds = prior.map((b) => b.id).toSet();
    final merged = [
      ...prior,
      ..._bookmarks.where((b) => !priorIds.contains(b.id)),
    ];
    _bookmarks
      ..clear()
      ..addAll(merged);
    syncSettingsInternal();
  }

  void syncSettingsInternal() {
    appdata.settings['workspaceBookmarks'] =
        _bookmarks.map((b) => b.toJson()).toList();
  }

  void notifyBookmarksChanged() => notifyListeners();

  void _persist() {
    appdata.settings['workspaceBookmarks'] =
        _bookmarks.map((b) => b.toJson()).toList();
    appdata.saveData(false);
  }

  @visibleForTesting
  void resetForTest({bool clearPersisted = false}) {
    _bookmarks.clear();
    _initialized = false;
    if (clearPersisted) {
      appdata.settings['workspaceBookmarks'] = <Map<String, dynamic>>[];
    }
  }
}
