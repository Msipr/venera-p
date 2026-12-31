part of 'tab_system.dart';

class WorkspaceHistoryRecord {
  static const int currentVersion = 1;
  static const String paneLeft = 'left';
  static const String paneRight = 'right';

  WorkspaceHistoryRecord({
    String? id,
    required String paneSide,
    required this.paneSession,
    int? savedAt,
    String trigger = 'auto',
    String? fingerprint,
    this.version = currentVersion,
  })  : id = (id != null && id.trim().isNotEmpty) ? id : const Uuid().v4(),
        paneSide = normalizePaneSide(paneSide),
        savedAt = savedAt ?? DateTime.now().millisecondsSinceEpoch,
        trigger = trigger == 'manual' ? 'manual' : 'auto',
        fingerprint = (fingerprint != null && fingerprint.trim().isNotEmpty)
            ? fingerprint
            : computeFingerprint(paneSide, paneSession);

  final int version;
  final String id;
  final String paneSide;
  final TabPaneSessionData paneSession;
  final int savedAt;
  final String trigger;
  final String fingerprint;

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

  String get tabTitlesSummary => paneSession.tabs
      .map((t) => t.intent.title)
      .where((title) => title.isNotEmpty)
      .join(', ');

  static String normalizePaneSide(String? paneSide) {
    if (paneSide == paneRight) return paneRight;
    return paneLeft;
  }

  static String computeFingerprint(
    String paneSide,
    TabPaneSessionData paneSession,
  ) {
    final normalizedSide = normalizePaneSide(paneSide);
    final canonical = {
      'paneSide': normalizedSide,
      'activeIndex': paneSession.activeIndex,
      'activeTabId': paneSession.activeTabId,
      'isHomeActive': paneSession.isHomeActive,
      'tabs': paneSession.tabs
          .map((t) => _canonicalizeJson(t.toJson()))
          .toList(),
    };
    return jsonEncode(canonical);
  }

  static dynamic _canonicalizeJson(dynamic value) {
    if (value is Map) {
      final sortedKeys = value.keys.map((k) => k.toString()).toList()..sort();
      final result = <String, dynamic>{};
      for (final key in sortedKeys) {
        final rawKey = value.containsKey(key)
            ? key
            : value.keys.firstWhere((k) => k.toString() == key);
        result[key] = _canonicalizeJson(value[rawKey]);
      }
      return result;
    }
    if (value is List) {
      return value.map(_canonicalizeJson).toList();
    }
    return value;
  }

  Map<String, dynamic> toJson() => {
        'version': version,
        'id': id,
        'paneSide': paneSide,
        'paneSession': paneSession.toJson(),
        'savedAt': savedAt,
        'trigger': trigger,
        'fingerprint': fingerprint,
      };

  static WorkspaceHistoryRecord? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    try {
      final ver = json['version'];
      if (ver != null && ver != currentVersion) {
        Log.warning(
          'WorkspaceHistoryRecord',
          'Unsupported workspace history version: $ver',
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
      final computedFingerprint = computeFingerprint(
        resolvedSide,
        parsedPaneSession,
      );

      return WorkspaceHistoryRecord(
        version: ver is num ? ver.toInt() : currentVersion,
        id: json['id'] as String?,
        paneSide: resolvedSide,
        paneSession: parsedPaneSession,
        savedAt: (json['savedAt'] as num?)?.toInt(),
        trigger: json['trigger'] as String? ?? 'auto',
        fingerprint: computedFingerprint,
      );
    } catch (e, st) {
      Log.error(
        'WorkspaceHistoryRecord',
        'Failed to parse workspace history json: $e\n$st',
      );
      return null;
    }
  }
}

class WorkspaceHistoryManager with ChangeNotifier {
  static final WorkspaceHistoryManager instance = WorkspaceHistoryManager._();
  WorkspaceHistoryManager._();

  static const int maxRecordsPerSide = 5;

  final List<WorkspaceHistoryRecord> _leftRecords = [];
  final List<WorkspaceHistoryRecord> _rightRecords = [];

  List<WorkspaceHistoryRecord> get leftRecords =>
      List.unmodifiable(_leftRecords);
  List<WorkspaceHistoryRecord> get rightRecords =>
      List.unmodifiable(_rightRecords);

  List<WorkspaceHistoryRecord> recordsForPane(String paneSide) {
    init();
    return WorkspaceHistoryRecord.normalizePaneSide(paneSide) ==
            WorkspaceHistoryRecord.paneRight
        ? rightRecords
        : leftRecords;
  }

  List<WorkspaceHistoryRecord> get allRecords {
    init();
    final combined = <WorkspaceHistoryRecord>[
      ..._leftRecords,
      ..._rightRecords,
    ];
    combined.sort((a, b) => b.savedAt.compareTo(a.savedAt));
    return List.unmodifiable(combined);
  }

  bool _initialized = false;

  void init() {
    if (_initialized) return;
    _initialized = true;
    _loadPool(
      raw: appdata.settings['workspaceHistoryLeft'],
      target: _leftRecords,
      expectedSide: WorkspaceHistoryRecord.paneLeft,
    );
    _loadPool(
      raw: appdata.settings['workspaceHistoryRight'],
      target: _rightRecords,
      expectedSide: WorkspaceHistoryRecord.paneRight,
    );
  }

  void _loadPool({
    required dynamic raw,
    required List<WorkspaceHistoryRecord> target,
    required String expectedSide,
  }) {
    if (raw is! List) return;
    final seenFingerprints = <String>{};
    for (final item in raw) {
      if (item is! Map) continue;
      final parsed = WorkspaceHistoryRecord.fromJson(
        Map<String, dynamic>.from(item),
      );
      if (parsed == null || parsed.paneSession.tabs.isEmpty) continue;
      final normalized = parsed.paneSide == expectedSide
          ? parsed
          : WorkspaceHistoryRecord(
              version: parsed.version,
              id: parsed.id,
              paneSide: expectedSide,
              paneSession: parsed.paneSession,
              savedAt: parsed.savedAt,
              trigger: parsed.trigger,
            );
      if (seenFingerprints.add(normalized.fingerprint)) {
        target.add(normalized);
        if (target.length >= maxRecordsPerSide) {
          break;
        }
      }
    }
  }

  WorkspaceHistoryRecord? recordPaneSession({
    required String paneSide,
    required TabPaneSessionData paneSession,
    String trigger = 'auto',
    int? savedAt,
  }) {
    init();
    if (paneSession.tabs.isEmpty) return null;

    final side = WorkspaceHistoryRecord.normalizePaneSide(paneSide);
    final pool = side == WorkspaceHistoryRecord.paneRight
        ? _rightRecords
        : _leftRecords;
    final fingerprint = WorkspaceHistoryRecord.computeFingerprint(
      side,
      paneSession,
    );
    final timestamp = savedAt ?? DateTime.now().millisecondsSinceEpoch;

    final existingIndex = pool.indexWhere((r) => r.fingerprint == fingerprint);
    final WorkspaceHistoryRecord record;
    if (existingIndex >= 0) {
      final existing = pool.removeAt(existingIndex);
      record = WorkspaceHistoryRecord(
        id: existing.id,
        paneSide: side,
        paneSession: paneSession,
        savedAt: timestamp,
        trigger: trigger,
        fingerprint: fingerprint,
      );
    } else {
      record = WorkspaceHistoryRecord(
        paneSide: side,
        paneSession: paneSession,
        savedAt: timestamp,
        trigger: trigger,
        fingerprint: fingerprint,
      );
    }

    pool.insert(0, record);
    while (pool.length > maxRecordsPerSide) {
      pool.removeLast();
    }

    _persistPool(side);
    notifyListeners();
    return record;
  }

  WorkspaceHistoryRecord? saveCurrentPane(
    String paneSide, {
    TabPaneController? controller,
    String trigger = 'manual',
    int? savedAt,
  }) {
    final side = WorkspaceHistoryRecord.normalizePaneSide(paneSide);
    TabPaneController? targetController = controller;
    if (targetController == null) {
      if (side == WorkspaceHistoryRecord.paneRight) {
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

    return recordPaneSession(
      paneSide: side,
      paneSession: paneSession,
      trigger: trigger,
      savedAt: savedAt,
    );
  }

  WorkspaceHistoryRecord? saveManualForController(
    TabPaneController controller, {
    int? savedAt,
  }) {
    final side = controller.name == WorkspaceHistoryRecord.paneRight
        ? WorkspaceHistoryRecord.paneRight
        : WorkspaceHistoryRecord.paneLeft;
    return saveCurrentPane(
      side,
      controller: controller,
      trigger: 'manual',
      savedAt: savedAt,
    );
  }

  void removeRecord(String id) {
    init();
    var changed = false;
    final leftBefore = _leftRecords.length;
    _leftRecords.removeWhere((r) => r.id == id);
    if (_leftRecords.length != leftBefore) {
      _persistPool(WorkspaceHistoryRecord.paneLeft);
      changed = true;
    }

    final rightBefore = _rightRecords.length;
    _rightRecords.removeWhere((r) => r.id == id);
    if (_rightRecords.length != rightBefore) {
      _persistPool(WorkspaceHistoryRecord.paneRight);
      changed = true;
    }

    if (changed) {
      notifyListeners();
    }
  }

  void clearPane(String paneSide) {
    init();
    final side = WorkspaceHistoryRecord.normalizePaneSide(paneSide);
    final pool = side == WorkspaceHistoryRecord.paneRight
        ? _rightRecords
        : _leftRecords;
    if (pool.isEmpty) return;
    pool.clear();
    _persistPool(side);
    notifyListeners();
  }

  void clearAll() {
    init();
    final hadAny = _leftRecords.isNotEmpty || _rightRecords.isNotEmpty;
    _leftRecords.clear();
    _rightRecords.clear();
    _persistPool(WorkspaceHistoryRecord.paneLeft);
    _persistPool(WorkspaceHistoryRecord.paneRight);
    if (hadAny) {
      notifyListeners();
    }
  }

  /// Rebuilds records clearing [groupId] (fingerprint recomputed, dedup
  /// merged), syncs settings keys without persisting. Returns the prior
  /// record lists for transaction rollback.
  ({List<WorkspaceHistoryRecord> left, List<WorkspaceHistoryRecord> right})
  clearGroupInternal(String groupId) {
    init();
    final prior = (
      left: List<WorkspaceHistoryRecord>.of(_leftRecords),
      right: List<WorkspaceHistoryRecord>.of(_rightRecords),
    );
    List<WorkspaceHistoryRecord> rebuild(
      List<WorkspaceHistoryRecord> pool,
    ) {
      final seen = <String>{};
      final out = <WorkspaceHistoryRecord>[];
      for (final r in pool) {
        final session = r.paneSession.withoutGroup(groupId);
        final rebuilt = identical(session, r.paneSession)
            ? r
            : WorkspaceHistoryRecord(
                version: r.version,
                id: r.id,
                paneSide: r.paneSide,
                paneSession: session,
                savedAt: r.savedAt,
                trigger: r.trigger,
              );
        if (seen.add(rebuilt.fingerprint)) out.add(rebuilt);
      }
      return out;
    }

    _leftRecords
      ..clear()
      ..addAll(rebuild(prior.left));
    _rightRecords
      ..clear()
      ..addAll(rebuild(prior.right));
    syncSettingsInternal();
    return prior;
  }

  void restoreRecordsInternal(
    List<WorkspaceHistoryRecord> left,
    List<WorkspaceHistoryRecord> right,
  ) {
    // Inverse-patch merge: prior records replace same-id entries, while
    // records created during transaction IO are preserved.
    List<WorkspaceHistoryRecord> merge(
      List<WorkspaceHistoryRecord> prior,
      List<WorkspaceHistoryRecord> current,
    ) {
      final priorIds = prior.map((r) => r.id).toSet();
      final seen = <String>{};
      final out = <WorkspaceHistoryRecord>[];
      for (final r in [...prior, ...current.where((r) => !priorIds.contains(r.id))]) {
        if (seen.add(r.fingerprint)) out.add(r);
      }
      return out;
    }

    final mergedLeft = merge(left, _leftRecords);
    final mergedRight = merge(right, _rightRecords);
    _leftRecords
      ..clear()
      ..addAll(mergedLeft);
    _rightRecords
      ..clear()
      ..addAll(mergedRight);
    syncSettingsInternal();
  }

  void syncSettingsInternal() {
    appdata.settings['workspaceHistoryLeft'] =
        _leftRecords.map((r) => r.toJson()).toList();
    appdata.settings['workspaceHistoryRight'] =
        _rightRecords.map((r) => r.toJson()).toList();
  }

  void notifyRecordsChanged() => notifyListeners();

  void _persistPool(String side) {
    if (side == WorkspaceHistoryRecord.paneRight) {
      appdata.settings['workspaceHistoryRight'] =
          _rightRecords.map((r) => r.toJson()).toList();
    } else {
      appdata.settings['workspaceHistoryLeft'] =
          _leftRecords.map((r) => r.toJson()).toList();
    }
    appdata.saveData(false);
  }

  @visibleForTesting
  void resetForTest({bool clearPersisted = false}) {
    _leftRecords.clear();
    _rightRecords.clear();
    _initialized = false;
    if (clearPersisted) {
      appdata.settings['workspaceHistoryLeft'] = <Map<String, dynamic>>[];
      appdata.settings['workspaceHistoryRight'] = <Map<String, dynamic>>[];
    }
  }
}
