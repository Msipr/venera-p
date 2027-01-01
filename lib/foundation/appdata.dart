import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_filter.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/init.dart';
import 'package:venera/utils/io.dart';

class SearchFavoriteItem {
  final String id;
  final String query;
  final String sourceKey;
  final List<String> options;
  final bool isAggregated;
  final int createdAt;
  String? alias;

  SearchFavoriteItem({
    required this.id,
    required this.query,
    required this.sourceKey,
    required this.options,
    required this.isAggregated,
    required this.createdAt,
    this.alias,
  });

  bool matchesKey({
    required String query,
    required String sourceKey,
    required List<String> options,
    required bool isAggregated,
  }) {
    if (this.query != query) return false;
    if (this.sourceKey != sourceKey) return false;
    if (this.isAggregated != isAggregated) return false;
    if (this.options.length != options.length) return false;
    for (int i = 0; i < options.length; i++) {
      if (this.options[i] != options[i]) return false;
    }
    return true;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'query': query,
      'sourceKey': sourceKey,
      'options': options,
      'isAggregated': isAggregated,
      'createdAt': createdAt,
      'alias': alias,
    };
  }

  factory SearchFavoriteItem.fromJson(Map<String, dynamic> json) {
    return SearchFavoriteItem(
      id: json['id'] as String? ?? const Uuid().v4(),
      query: json['query'] as String? ?? '',
      sourceKey: json['sourceKey'] as String? ?? '',
      options:
          (json['options'] as List?)?.map((e) => e.toString()).toList() ?? [],
      isAggregated: json['isAggregated'] as bool? ?? false,
      createdAt:
          json['createdAt'] as int? ?? DateTime.now().millisecondsSinceEpoch,
      alias: json['alias'] as String?,
    );
  }
}

enum SearchFavoriteAddResult { added, updated, limitReached }

/// Structured outcome for [Appdata.triggerBestEffortSync].
///
/// [cloudSyncScheduled] strictly reports whether a background upload task was
/// dispatched/completed without error; it never claims remote cloud sync
/// succeeded when WebDAV is unconfigured or runs asynchronously.
@immutable
class TranslationSyncResult {
  const TranslationSyncResult({
    required this.localSaved,
    required this.syncDataSaved,
    required this.cloudSyncScheduled,
    this.syncWarning,
  });

  final bool localSaved;
  final bool syncDataSaved;
  final bool cloudSyncScheduled;
  final String? syncWarning;

  bool get hasWarning => syncWarning != null && syncWarning!.isNotEmpty;
}

class Appdata with Init {
  Appdata._create();

  final Settings settings = Settings._create();

  bool get tabRestoreSessionOnLaunch => settings.tabRestoreSessionOnLaunch;
  set tabRestoreSessionOnLaunch(bool value) =>
      settings.tabRestoreSessionOnLaunch = value;

  Map<String, dynamic>? get tabCurrentSession => settings.tabCurrentSession;
  set tabCurrentSession(Map<String, dynamic>? value) =>
      settings.tabCurrentSession = value;

  Map<String, dynamic>? get tabLastSession => settings.tabLastSession;
  set tabLastSession(Map<String, dynamic>? value) =>
      settings.tabLastSession = value;

  var searchHistory = <String>[];
  var searchFavorites = <SearchFavoriteItem>[];

  Future<void> _ioQueue = Future<void>.value();

  // Phase 1C-1 persistence gate: while a group-delete transaction is in
  // flight, ordinary persist requests are deferred and coalesced so no
  // intermediate transaction state reaches disk. The transaction itself
  // writes through [saveLocalSettingsAtomicallySnapshot].
  bool _persistGateActive = false;
  bool _deferredSaveSync = false;
  final List<Completer<void>> _deferredSaveWaiters = [];
  final List<Map<String, dynamic>> _deferredSyncData = [];

  bool get isPersistGateActive => _persistGateActive;

  void beginPersistGate() {
    _persistGateActive = true;
  }

  /// Closes the gate, applies any deferred sync downloads, then runs one
  /// coalesced deferred save (if any persist was requested meanwhile).
  Future<void> endPersistGate() async {
    _persistGateActive = false;
    final pendingSync = List.of(_deferredSyncData);
    _deferredSyncData.clear();
    for (final data in pendingSync) {
      syncData(data);
    }
    if (_deferredSaveWaiters.isEmpty) return;
    final waiters = List.of(_deferredSaveWaiters);
    _deferredSaveWaiters.clear();
    final sync = _deferredSaveSync;
    _deferredSaveSync = false;
    try {
      await _saveDataNow(sync);
      for (final w in waiters) {
        if (!w.isCompleted) w.complete();
      }
    } catch (e, st) {
      for (final w in waiters) {
        if (!w.isCompleted) w.completeError(e, st);
      }
      rethrow;
    }
  }

  static int _atomicWriteSeq = 0;

  @visibleForTesting
  Future<void> Function(File tempFile, String content)? debugWriteTempFileHook;

  @visibleForTesting
  Future<void> Function(File tempFile, String targetPath)?
  debugRenameTempFileHook;

  @visibleForTesting
  Future<void> Function(File tempFile, String content)? debugWriteSyncDataHook;

  Future<T> _runSerializedIo<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    // Keep the shared queue tail out of transient UI/test zones.
    final next = Zone.root.run(Completer<void>.new);
    final prev = _ioQueue;
    _ioQueue = next.future;
    prev.whenComplete(() async {
      try {
        final result = await action();
        if (!next.isCompleted) {
          next.complete();
        }
        completer.complete(result);
      } catch (e, s) {
        if (!next.isCompleted) {
          next.complete();
        }
        completer.completeError(e, s);
      }
    });
    return completer.future;
  }

  Future<void> _writeStringAtomically(
    String targetPath,
    String content, {
    Future<void> Function(File tempFile, String content)? writeHook,
    Future<void> Function(File tempFile, String targetPath)? renameHook,
  }) async {
    final targetFile = File(targetPath);
    final parentDir = targetFile.parent;
    if (!await parentDir.exists()) {
      await parentDir.create(recursive: true);
    }
    final seq = ++_atomicWriteSeq;
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final tempFile = File('${targetFile.path}.tmp.$pid.${stamp}_$seq');
    try {
      if (writeHook != null) {
        await writeHook(tempFile, content);
      } else {
        final raf = await tempFile.open(mode: FileMode.write);
        try {
          await raf.writeString(content);
          await raf.flush();
        } finally {
          await raf.close();
        }
      }
      if (renameHook != null) {
        await renameHook(tempFile, targetFile.path);
      } else {
        await tempFile.rename(targetFile.path);
      }
    } catch (_) {
      await tempFile.deleteIgnoreError();
      rethrow;
    }
  }

  /// Atomically persists the complete [Appdata] JSON (`toJson()`) to
  /// `appdata.json` via a same-directory temp file + flush + rename.
  ///
  /// Never writes `syncdata.json` or invokes `DataSync().uploadData()`.
  Future<void> saveLocalSettingsAtomically() async {
    if (!App.isInitialized || App.dataPath.isEmpty) {
      throw StateError('Appdata storage is not initialized');
    }
    if (_preserveCorruptAppdata) {
      throw StateError(
        'Corrupt appdata.json is preserved untouched this session',
      );
    }
    await _runSerializedIo(() async {
      final json = toJson();
      final data = jsonEncode(json);
      final targetPath = FilePath.join(App.dataPath, 'appdata.json');
      await _writeStringAtomically(
        targetPath,
        data,
        writeHook: debugWriteTempFileHook,
        renameHook: debugRenameTempFileHook,
      );
    });
  }

  /// Privileged transaction write: atomically persists exactly [content]
  /// (a frozen JSON snapshot captured synchronously by the caller) to
  /// `appdata.json`. Bypasses the persistence gate; content is never
  /// re-evaluated from live state while queued.
  Future<void> saveLocalSettingsAtomicallySnapshot(String content) async {
    if (!App.isInitialized || App.dataPath.isEmpty) {
      throw StateError('Appdata storage is not initialized');
    }
    if (_preserveCorruptAppdata) {
      throw StateError(
        'Corrupt appdata.json is preserved untouched this session',
      );
    }
    await _runSerializedIo(() async {
      final targetPath = FilePath.join(App.dataPath, 'appdata.json');
      await _writeStringAtomically(
        targetPath,
        content,
        writeHook: debugWriteTempFileHook,
        renameHook: debugRenameTempFileHook,
      );
    });
  }

  /// Phase 1C-2H.6: the single source of truth for device-local tab
  /// settings keys. Every WebDAV boundary must use this exact list:
  /// [buildSyncJson] (upload exclusion), [_disableSync] (inbound
  /// apply-loop exclusion) and [syncData] (inbound strip). Keeping
  /// three hand-maintained copies previously let the inbound strip
  /// miss `tabIdleThresholdDays` (only the apply loop saved it).
  static const _localOnlyTabSettingsKeys = [
    'tabGroups', // local-only custom tab groups (Phase 1C-1)
    'tabGroupsV2', // local-only unified tab groups (Phase 1C-2H.1)
    'tabPinnedSources', // local-only pinned sources (Phase 1C-2G.4)
    'tabSourceDisplayPrefs', // local-only source display prefs (2G.4)
    'tabSourceCollapsePrefs', // local-only source collapse (2G.3)
    'tabSourceViewPrefs', // local-only source view mode (2G.3)
    'tabGroupOverlayPrefs', // local-only group overlay memory (2H.3)
    'tabTempUngroupedPrefs', // local-only temp-ungrouped records (2H.4)
    'tabIdleThresholdDays', // local-only idle threshold (Phase 1C-2E)
    'tabIdleEnabled', // Stage I-1 idle master switch
    'tabBarHideIdleTabs', // Stage I-1 tab-bar idle hiding (later stage UI)
    'tabIdleApplyToAutoGroups', // Stage I-1
    'tabIdleApplyToCustomGroups', // Stage I-1
    'tabIdleExemptTabIds', // Stage I-1 per-tab exemptions
    'tabIdleNullBaselinePrefs', // Stage I-1 untimestamped baselines
    'tabAutoGroupSortPrefs', // local-only unpinned auto group order (2I)
    'gestureButtonsPrefs', // local-only floating gesture buttons (2J)
    'listScrollDirectionPrefs', // local-only list scroll direction
    'readerBadgesPrefs', // local-only reader corner badges
    'dualPaneLayoutMode',
    'dualPaneVerticalRatio',
    'dualPaneDetailTarget',
    'dualPaneDetailFirst',
    'tabBarPosition',
    'tabBarPositionLeft',
    'tabBarPositionRight',
    'tabBarVerticalWidth',
    'smartDualPaneLayout',
    'smartLeftRightDetailLayout',
    'smartDetailSplitRatio',
    'smartDetailActionsAboveChapters',
    'themeSystemPrefs', // local-only theme system
    'localComicDetailsPrefs', // local-only detail snapshots/bindings
    'localComicOptimization', // local-only optimization toggle
    'customIconsPrefs', // local-only custom icons (device-local image paths)
    'heroRandomGroupHistoryPrefs', // local-only random display groups
  ];

  /// Unified sync-isolation list (43 keys): the 36 local-only keys above
  /// plus credential/device/script keys that must never leave this device
  /// via cloud sync. Single source of truth for outbound [buildSyncJson],
  /// inbound [syncData], and the settings sync-badge query API below.
  /// `enableCustomImageProcessing` is paired with its script
  /// `customImageProcessing`: syncing the switch without the script (or
  /// uploading the script without applying it) is never intended.
  static const syncIsolatedSettingsKeys = <String>[
    'proxy',
    'authorizationRequired',
    'customImageProcessing',
    'enableCustomImageProcessing',
    'webdav',
    'disableSyncFields',
    'deviceId',
    ..._localOnlyTabSettingsKeys,
  ];

  /// Whether [key] is excluded from cloud sync in both directions.
  /// UI sync badges must use this instead of a hardcoded copy.
  static bool isLocalOnlySetting(String key) =>
      syncIsolatedSettingsKeys.contains(key);

  /// Whether the user additionally excluded [key] via disableSyncFields.
  bool isUserExcludedFromSync(String key) => splitField(
    (settings['disableSyncFields'] as String?) ?? '',
  ).contains(key);

  /// Settings keys whose nested entries may carry a local-only `groupId`.
  static const groupBearingSettingsKeys = [
    'tabCurrentSession',
    'tabLastSession',
    'tabClosedHistoryRecords',
    'workspaceHistoryLeft',
    'workspaceHistoryRight',
    'workspaceBookmarks',
  ];

  static void _stripLastActivatedAt(dynamic node) {
    if (node is Map) {
      node.remove('lastActivatedAt');
      for (final v in node.values) {
        _stripLastActivatedAt(v);
      }
    } else if (node is List) {
      for (final v in node) {
        _stripLastActivatedAt(v);
      }
    }
  }

  static void _stripGroupIds(dynamic node) {
    if (node is Map) {
      node.remove('groupId');
      for (final v in node.values) {
        _stripGroupIds(v);
      }
    } else if (node is List) {
      for (final v in node) {
        _stripGroupIds(v);
      }
    }
  }

  /// Builds the cloud-sync export JSON: a deep copy of [toJson] with all
  /// local-only tab-group data removed (`settings.tabGroups` and every
  /// nested `groupId` under group-bearing keys) plus user-selected
  /// `disableSyncFields`. Local `appdata.json` keeps full group data;
  /// manual backup export (`exportAppData(false)`) is unaffected.
  Map<String, dynamic> buildSyncJson() {
    final copy = jsonDecode(jsonEncode(toJson())) as Map<String, dynamic>;
    final syncSettings = copy['settings'] as Map<String, dynamic>;
    // 1. Read disableSyncFields first (it is itself isolated below) and
    //    remove the user-selected fields.
    final disableSyncFields =
        (syncSettings['disableSyncFields'] as String?) ?? '';
    for (final field in splitField(disableSyncFields)) {
      syncSettings.remove(field);
    }
    // 2. Remove the unified 43-key isolation list.
    for (final key in syncIsolatedSettingsKeys) {
      syncSettings.remove(key);
    }
    // 3. Nested groupId / lastActivatedAt are local-only at any nesting
    //    level and in any container (2H.6: not only group-bearing keys,
    //    so a future container cannot leak them). The only legitimate
    //    groupId-bearing definition key, tabGroupsV2, is removed above.
    _stripGroupIds(syncSettings);
    _stripLastActivatedAt(syncSettings);
    return copy;
  }

  /// Best-effort sync helper invoked only after [saveLocalSettingsAtomically]
  /// succeeds. Never throws and never rolls back local metadata or credentials.
  Future<TranslationSyncResult> triggerBestEffortSync({
    @visibleForTesting Future<Res<bool>> Function()? uploadTrigger,
  }) async {
    if (!App.isInitialized || App.dataPath.isEmpty) {
      return const TranslationSyncResult(
        localSaved: true,
        syncDataSaved: false,
        cloudSyncScheduled: false,
        syncWarning: 'Appdata storage is not initialized',
      );
    }

    try {
      await _runSerializedIo(() async {
        final data4sync = jsonEncode(buildSyncJson());
        final syncPath = FilePath.join(App.dataPath, 'syncdata.json');
        await _writeStringAtomically(
          syncPath,
          data4sync,
          writeHook: debugWriteSyncDataHook,
        );
      });
    } catch (e) {
      final warning = 'Failed to update syncdata.json: $e';
      Log.warning('Appdata', warning);
      return TranslationSyncResult(
        localSaved: true,
        syncDataSaved: false,
        cloudSyncScheduled: false,
        syncWarning: warning,
      );
    }

    final webdavConfig = settings['webdav'];
    final hasWebdavConfigured = webdavConfig is List && webdavConfig.isNotEmpty;
    if (uploadTrigger == null && !hasWebdavConfigured) {
      return const TranslationSyncResult(
        localSaved: true,
        syncDataSaved: true,
        cloudSyncScheduled: false,
      );
    }

    try {
      final res = await (uploadTrigger ?? () => DataSync().uploadData())();
      if (res.error) {
        final reason = (res.errorMessage ?? 'Unknown sync error').trim();
        final warning = 'Cloud sync warning: $reason';
        Log.warning('Appdata', warning);
        return TranslationSyncResult(
          localSaved: true,
          syncDataSaved: true,
          cloudSyncScheduled: false,
          syncWarning: warning,
        );
      }
      return const TranslationSyncResult(
        localSaved: true,
        syncDataSaved: true,
        cloudSyncScheduled: true,
      );
    } catch (e) {
      final warning = 'Cloud sync scheduling failed: $e';
      Log.warning('Appdata', warning);
      return TranslationSyncResult(
        localSaved: true,
        syncDataSaved: true,
        cloudSyncScheduled: false,
        syncWarning: warning,
      );
    }
  }

  Future<void> saveData([bool sync = true]) async {
    if (!App.isInitialized || App.dataPath.isEmpty) {
      return;
    }
    if (_persistGateActive) {
      // Deferred and coalesced by [endPersistGate]; intermediate
      // transaction state must not reach disk.
      _deferredSaveSync = _deferredSaveSync || sync;
      final waiter = Completer<void>();
      _deferredSaveWaiters.add(waiter);
      return waiter.future;
    }
    await _saveDataNow(sync);
  }

  /// Set when `appdata.json` failed to load and could not be quarantined
  /// by rename. While set, saves must not overwrite the only (corrupt)
  /// copy; in-memory defaults keep the app usable for this session.
  bool _preserveCorruptAppdata = false;

  /// Same protection for a corrupt `implicitData.json` that could not be
  /// quarantined by rename.
  bool _preserveCorruptImplicitData = false;

  Future<void> _saveDataNow(bool sync) async {
    if (_preserveCorruptAppdata) {
      Log.warning(
        'Appdata',
        'Save skipped: corrupt appdata.json could not be quarantined '
            'and is preserved untouched',
      );
      return;
    }
    await _runSerializedIo(() async {
      var json = toJson();
      var data = jsonEncode(json);
      // Atomic write (temp file + flush + rename): a process kill
      // mid-save can no longer leave a truncated appdata.json. On
      // failure the original file stays intact and the error
      // propagates; there is no non-atomic fallback.
      await _writeStringAtomically(
        FilePath.join(App.dataPath, 'appdata.json'),
        data,
        writeHook: debugWriteTempFileHook,
        renameHook: debugRenameTempFileHook,
      );
      // Always write the sanitized sync export so local-only tab-group
      // data can never leak through a full appdata upload, even when
      // disableSyncFields is empty.
      var data4sync = jsonEncode(buildSyncJson());
      await _writeStringAtomically(
        FilePath.join(App.dataPath, 'syncdata.json'),
        data4sync,
        writeHook: debugWriteSyncDataHook,
      );
    });
    if (sync) {
      DataSync().uploadData();
    }
  }

  void addSearchHistory(String keyword) {
    if (searchHistory.contains(keyword)) {
      searchHistory.remove(keyword);
    }
    searchHistory.insert(0, keyword);
    if (searchHistory.length > 50) {
      searchHistory.removeLast();
    }
    saveData();
  }

  void removeSearchHistory(String keyword) {
    searchHistory.remove(keyword);
    saveData();
  }

  void clearSearchHistory() {
    searchHistory.clear();
    saveData();
  }

  SearchFavoriteAddResult addSearchFavorite({
    required String query,
    required String sourceKey,
    required List<String> options,
    required bool isAggregated,
    String? alias,
  }) {
    final existingIndex = searchFavorites.indexWhere(
      (item) => item.matchesKey(
        query: query,
        sourceKey: sourceKey,
        options: options,
        isAggregated: isAggregated,
      ),
    );

    if (existingIndex != -1) {
      final existing = searchFavorites.removeAt(existingIndex);
      final updatedItem = SearchFavoriteItem(
        id: existing.id,
        query: query,
        sourceKey: sourceKey,
        options: List.from(options),
        isAggregated: isAggregated,
        createdAt: DateTime.now().millisecondsSinceEpoch,
        alias: existing.alias,
      );
      searchFavorites.insert(0, updatedItem);
      saveData();
      return SearchFavoriteAddResult.updated;
    }

    if (searchFavorites.length >= 100) {
      return SearchFavoriteAddResult.limitReached;
    }

    final newItem = SearchFavoriteItem(
      id: const Uuid().v4(),
      query: query,
      sourceKey: sourceKey,
      options: List.from(options),
      isAggregated: isAggregated,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      alias: alias,
    );
    searchFavorites.insert(0, newItem);
    saveData();
    return SearchFavoriteAddResult.added;
  }

  void removeSearchFavorite(String id) {
    searchFavorites.removeWhere((item) => item.id == id);
    saveData();
  }

  void updateSearchFavoriteAlias(String id, String? alias) {
    final index = searchFavorites.indexWhere((item) => item.id == id);
    if (index != -1) {
      searchFavorites[index].alias = (alias != null && alias.trim().isNotEmpty)
          ? alias.trim()
          : null;
      saveData();
    }
  }

  Map<String, dynamic> toJson() {
    return {
      'settings': settings._data,
      'searchHistory': searchHistory,
      'searchFavorites': searchFavorites.map((e) => e.toJson()).toList(),
    };
  }

  List<String> splitField(String merged) {
    return merged
        .split(',')
        .map((field) => field.trim())
        .where((field) => field.isNotEmpty)
        .toList();
  }

  /// Inbound isolation uses exactly the unified outbound list.
  static const _disableSync = syncIsolatedSettingsKeys;

  static void _collectGroupIds(dynamic node, Map<String, String> out) {
    if (node is Map) {
      final gid = node['groupId'];
      if (gid is String && gid.isNotEmpty) {
        for (final idKey in const ['id', 'tabId']) {
          final id = node[idKey];
          if (id is String && id.isNotEmpty) out[id] = gid;
        }
      }
      for (final v in node.values) {
        _collectGroupIds(v, out);
      }
    } else if (node is List) {
      for (final v in node) {
        _collectGroupIds(v, out);
      }
    }
  }

  static void _backfillGroupIds(
    dynamic node,
    Map<String, String> local,
    Set<String> validGroups,
  ) {
    if (node is Map) {
      for (final idKey in const ['id', 'tabId']) {
        final id = node[idKey];
        if (id is String && local.containsKey(id)) {
          final gid = local[id]!;
          if (validGroups.contains(gid)) {
            node['groupId'] = gid;
          }
          break;
        }
      }
      for (final v in node.values) {
        _backfillGroupIds(v, local, validGroups);
      }
    } else if (node is List) {
      for (final v in node) {
        _backfillGroupIds(v, local, validGroups);
      }
    }
  }

  // Phase 1C-2A: collect/backfill local lastActivatedAt scoped by the
  // real sub-container identity, never by array index and never by a
  // flat per-settings-key id map:
  //  - tabCurrentSession/tabLastSession: singlePane|leftPane|rightPane
  //    scope + entry id (TabSessionEntry.id; no tabId field exists).
  //  - workspaceHistoryLeft/Right/workspaceBookmarks: record id +
  //    paneSession scope + entry id.
  //  - tabClosedHistoryRecords: the record's own id (TabClosedRecord.id,
  //    intent at top level).
  // Only the `id` field is an identity; a stray `tabId` is ignored so
  // id/tabId values can never cross-match. Duplicate ids inside the
  // exact same scope are indistinguishable in the stored structure;
  // the last collected value wins deterministically (no max()).
  static String _lastActivatedScope(String scope, String segment) =>
      scope.isEmpty ? segment : '$scope\u0000$segment';

  static void _collectLastActivatedAt(
    dynamic node,
    Map<String, int> out, [
    String scope = '',
  ]) {
    if (node is Map) {
      final id = node['id'];
      if (node.containsKey('intent') && id is String && id.isNotEmpty) {
        final v = node['lastActivatedAt'];
        if (v is int && v > 0) {
          out[_lastActivatedScope(scope, 'id:$id')] = v;
        }
        return;
      }
      for (final e in node.entries) {
        var child = scope;
        final key = e.key.toString();
        if (key == 'singlePane' || key == 'leftPane' || key == 'rightPane') {
          child = _lastActivatedScope(scope, key);
        } else if (key == 'paneSession' || key == 'tabs') {
          if (id is String && id.isNotEmpty) {
            child = _lastActivatedScope(scope, 'record:$id');
          }
          child = _lastActivatedScope(child, key);
          final paneName = node['paneName'];
          if (key == 'tabs' && paneName is String && paneName.isNotEmpty) {
            child = _lastActivatedScope(child, 'pane:$paneName');
          }
        }
        _collectLastActivatedAt(e.value, out, child);
      }
    } else if (node is List) {
      for (final v in node) {
        _collectLastActivatedAt(v, out, scope);
      }
    }
  }

  static void _backfillLastActivatedAt(
    dynamic node,
    Map<String, int> local, [
    String scope = '',
  ]) {
    if (node is Map) {
      final id = node['id'];
      if (node.containsKey('intent') && id is String && id.isNotEmpty) {
        final v = local[_lastActivatedScope(scope, 'id:$id')];
        if (v != null) node['lastActivatedAt'] = v;
        return;
      }
      for (final e in node.entries) {
        var child = scope;
        final key = e.key.toString();
        if (key == 'singlePane' || key == 'leftPane' || key == 'rightPane') {
          child = _lastActivatedScope(scope, key);
        } else if (key == 'paneSession' || key == 'tabs') {
          if (id is String && id.isNotEmpty) {
            child = _lastActivatedScope(scope, 'record:$id');
          }
          child = _lastActivatedScope(child, key);
          final paneName = node['paneName'];
          if (key == 'tabs' && paneName is String && paneName.isNotEmpty) {
            child = _lastActivatedScope(child, 'pane:$paneName');
          }
        }
        _backfillLastActivatedAt(e.value, local, child);
      }
    } else if (node is List) {
      for (final v in node) {
        _backfillLastActivatedAt(v, local, scope);
      }
    }
  }

  /// Sync data from another device.
  ///
  /// Local-only tab groups are protected: incoming `tabGroups` and nested
  /// `groupId` values are stripped, local definitions are never
  /// overwritten, and local group assignments are backfilled by stable
  /// tab/record id after the remote session structure is applied.
  void syncData(Map<String, dynamic> data) {
    if (_persistGateActive) {
      _deferredSyncData.add(data);
      return;
    }
    // Snapshot local group assignments before any overwrite.
    final localGroupIds = <String, String>{};
    for (final key in groupBearingSettingsKeys) {
      _collectGroupIds(settings._data[key], localGroupIds);
    }
    final localLastActivated = <String, Map<String, int>>{};
    for (final key in groupBearingSettingsKeys) {
      final m = <String, int>{};
      _collectLastActivatedAt(settings._data[key], m);
      localLastActivated[key] = m;
    }
    final validGroups = <String>{};
    final localGroups = settings._data['tabGroups'];
    if (localGroups is List) {
      for (final g in localGroups) {
        if (g is Map && g['id'] is String) validGroups.add(g['id'] as String);
      }
    }
    // Phase 1C-2H.2: V2-only custom groups (created after migration,
    // absent from old tabGroups) are equally valid local definitions;
    // without this their member assignments would be dropped by the
    // backfill below. Parsed inline to avoid an import cycle.
    final localV2 = settings._data['tabGroupsV2'];
    if (localV2 is Map && localV2['groups'] is List) {
      for (final g in localV2['groups'] as List) {
        if (g is Map &&
            g['originType'] == 'custom' &&
            g['groupId'] is String &&
            (g['groupId'] as String).isNotEmpty) {
          validGroups.add(g['groupId'] as String);
        }
      }
    }
    final appliedSyncKeys = <String>{};
    settings.diagnosticSource = 'syncData';
    if (data['settings'] is Map) {
      // Sanitize incoming group data (old/other devices must not inject
      // group definitions or assignments into this device).
      final incoming = data['settings'] as Map;
      for (final key in syncIsolatedSettingsKeys) {
        incoming.remove(key);
      }
      // Remote nested groupId / lastActivatedAt must never be
      // injected, in any container (2H.6); local values are
      // backfilled by stable id below.
      _stripGroupIds(incoming);
      _stripLastActivatedAt(incoming);
      var settings = data['settings'] as Map<String, dynamic>;

      List<String> customDisableSync = splitField(
        this.settings["disableSyncFields"] as String,
      );

      for (var key in settings.keys) {
        if (Settings._translationTargetGroupKeys.contains(key)) {
          continue;
        }
        if (!_disableSync.contains(key) && !customDisableSync.contains(key)) {
          this.settings[key] = settings[key];
          appliedSyncKeys.add(key);
        }
      }

      final disableTargetGroupSync = Settings._translationTargetGroupKeys.any(
        (k) => customDisableSync.contains(k),
      );
      if (!disableTargetGroupSync) {
        _syncTranslationTargetGroup(settings);
      }
    }
    searchHistory = List.from(data['searchHistory'] ?? []);
    if (data.containsKey('searchFavorites') &&
        data['searchFavorites'] is List) {
      final list = <SearchFavoriteItem>[];
      for (var e in data['searchFavorites']) {
        try {
          if (e is Map<String, dynamic>) {
            list.add(SearchFavoriteItem.fromJson(e));
          } else if (e is Map) {
            list.add(SearchFavoriteItem.fromJson(Map<String, dynamic>.from(e)));
          }
        } catch (_) {
          // Skip invalid elements without throwing
        }
      }
      searchFavorites = list;
    }
    // Backfill local group assignments onto the applied remote structure.
    for (final key in groupBearingSettingsKeys) {
      _backfillGroupIds(settings._data[key], localGroupIds, validGroups);
      // Keys excluded by disableSyncFields (or absent remotely) were
      // not overwritten; never rewrite their existing timestamps.
      if (appliedSyncKeys.contains(key)) {
        _backfillLastActivatedAt(
          settings._data[key],
          localLastActivated[key] ?? const {},
        );
      }
    }
    settings.diagnosticSource = 'settings[]=';
    ComicFilter.instance.invalidate();
    saveData();
  }

  /// Strategy B atomic 3-field merge for remote cloud sync (`DataSync`).
  ///
  /// Capability boundaries:
  /// 1. Relies on legacy clients preserving unknown keys (`translationTargetLanguages`
  ///    and `translationTargetLanguagesSyncedPrimary`). If a legacy client strips
  ///    unknown fields, this falls back to single-field migration.
  /// 2. `DataSync` uses whole-snapshot `dataVersion` replacement; concurrent
  ///    offline edits across multiple devices cannot be losslessly merged.
  void _syncTranslationTargetGroup(Map<String, dynamic> remoteSettings) {
    settings.applyTranslationTargetGroupStrategyB(
      remoteSettings,
      notify: true,
      skipIfAbsent: true,
    );
  }

  var implicitData = <String, dynamic>{};

  Future<void> writeImplicitData() async {
    if (_preserveCorruptImplicitData) {
      Log.warning(
        'Appdata',
        'Implicit data save skipped: corrupt implicitData.json could '
            'not be quarantined and is preserved untouched',
      );
      return;
    }
    await _runSerializedIo(() async {
      await _writeStringAtomically(
        FilePath.join(App.dataPath, 'implicitData.json'),
        jsonEncode(implicitData),
      );
    });
  }

  /// Renames a corrupt data file aside (`<name>.corrupt-<timestamp>`)
  /// so its original bytes survive for investigation. Returns the
  /// quarantine file name, or null when the rename failed and the
  /// original file was left exactly where it was.
  Future<String?> _quarantineCorruptFile(File file) async {
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final target = File('${file.path}.corrupt-$stamp');
    try {
      await file.rename(target.path);
      return target.path.split(Platform.pathSeparator).last;
    } catch (e) {
      Log.error(
        'Appdata',
        'Failed to quarantine corrupt ${file.path.split(Platform.pathSeparator).last}; '
            'original file preserved untouched',
        e,
      );
      return null;
    }
  }

  @override
  Future<void> doInit() async {
    settings.resetTranslationTargetGroupDefaults(notify: false);
    var dataPath = (await getApplicationSupportDirectory()).path;
    var file = File(FilePath.join(dataPath, 'appdata.json'));
    var appdataLoadFailed = false;
    if (await file.exists()) {
      try {
        var decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map) {
          throw const FormatException('appdata.json root is not an object');
        }
        var json = Map<String, dynamic>.from(decoded);
        bool hasApplyToLocal = false;
        if (json['settings'] is Map) {
          final rawSettings = Map<String, dynamic>.from(
            json['settings'] as Map,
          );
          hasApplyToLocal = rawSettings.containsKey('comicFilterApplyToLocal');
          if (!rawSettings.containsKey('ocrAutoRecognizeMode')) {
            settings._removeKey('ocrAutoRecognizeMode');
          }
          if (!rawSettings.containsKey('translationAutoMode')) {
            settings._removeKey('translationAutoMode');
          }
          settings.diagnosticSource = 'doInit';
          try {
            settings.applyFromJson(rawSettings);
          } finally {
            settings.diagnosticSource = 'settings[]=';
          }
        }
        if (!hasApplyToLocal) {
          final blocked = settings['blockedWords'];
          final hasBlockedWords = blocked is List && blocked.isNotEmpty;
          settings['comicFilterApplyToLocal'] = hasBlockedWords;
        }
        // Missing or malformed optional fields must not fail the whole
        // file: settings above are already applied and stay valid.
        final rawHistory = json['searchHistory'];
        searchHistory = rawHistory is List
            ? List<String>.from(rawHistory.whereType<String>())
            : <String>[];
        if (json['searchFavorites'] is List) {
          final list = <SearchFavoriteItem>[];
          for (var e in json['searchFavorites']) {
            try {
              if (e is Map<String, dynamic>) {
                list.add(SearchFavoriteItem.fromJson(e));
              } else if (e is Map) {
                list.add(
                  SearchFavoriteItem.fromJson(Map<String, dynamic>.from(e)),
                );
              }
            } catch (_) {
              // Skip invalid items silently
            }
          }
          searchFavorites = list;
        }
      } catch (e) {
        appdataLoadFailed = true;
        Log.error("Appdata", "Failed to load appdata", e);
        // Never delete the only copy. Quarantine the corrupt file by
        // rename so its bytes survive for investigation; if the rename
        // fails, preserve it in place and block saves from overwriting
        // it. Either way this session runs on in-memory defaults and
        // must not auto-write them over the corrupt file.
        final quarantined = await _quarantineCorruptFile(file);
        if (quarantined != null) {
          Log.warning(
            "Appdata",
            "Corrupt appdata.json quarantined as $quarantined; "
                "running on in-memory defaults",
          );
        } else {
          _preserveCorruptAppdata = true;
          Log.warning(
            "Appdata",
            "Corrupt appdata.json preserved in place; saves are blocked "
                "from overwriting it this session",
          );
        }
        settings.resetToDefaultsForCorruptLoad();
        searchHistory = <String>[];
        searchFavorites = <SearchFavoriteItem>[];
      }
    }
    if ((settings["deviceId"] as String).isEmpty) {
      settings._data["deviceId"] = const Uuid().v4();
      // After a corrupt load, defaults stay in memory only: writing
      // them now would replace the quarantined/preserved evidence
      // state with a fresh file before the user changes anything.
      if (!appdataLoadFailed) {
        await saveData(false);
      }
    }
    try {
      var implicitDataFile = File(FilePath.join(dataPath, 'implicitData.json'));
      if (await implicitDataFile.exists()) {
        var decoded = jsonDecode(await implicitDataFile.readAsString());
        if (decoded is! Map) {
          throw const FormatException(
            'implicitData.json root is not an object',
          );
        }
        implicitData = Map<String, dynamic>.from(decoded);
      }
    } catch (e) {
      Log.error("Appdata", "Failed to load implicit data", e);
      var implicitDataFile = File(FilePath.join(dataPath, 'implicitData.json'));
      final quarantined = await _quarantineCorruptFile(implicitDataFile);
      if (quarantined != null) {
        Log.warning(
          "Appdata",
          "Corrupt implicitData.json quarantined as $quarantined; "
              "running on in-memory defaults",
        );
      } else {
        _preserveCorruptImplicitData = true;
        Log.warning(
          "Appdata",
          "Corrupt implicitData.json preserved in place; saves are "
              "blocked from overwriting it this session",
        );
      }
      implicitData = <String, dynamic>{};
    }
    ComicFilter.instance.invalidate();
  }

  @visibleForTesting
  Future<void> reloadFromDiskForTesting() => doInit();
}

final appdata = Appdata._create();

enum OcrAutoRecognizeMode {
  off('off'),
  visibleOnly('visibleOnly'),
  visibleAndPreload('visibleAndPreload');

  const OcrAutoRecognizeMode(this.wireName);

  final String wireName;

  bool get includesVisible =>
      this == OcrAutoRecognizeMode.visibleOnly ||
      this == OcrAutoRecognizeMode.visibleAndPreload;

  bool get includesPreload => this == OcrAutoRecognizeMode.visibleAndPreload;

  static OcrAutoRecognizeMode fromWireName(Object? value) {
    if (value is String) {
      for (final mode in OcrAutoRecognizeMode.values) {
        if (mode.wireName == value) {
          return mode;
        }
      }
    }
    return OcrAutoRecognizeMode.off;
  }
}

enum TranslationAutoMode {
  off('off'),
  visibleOnly('visibleOnly'),
  visibleAndPreload('visibleAndPreload');

  const TranslationAutoMode(this.wireName);

  final String wireName;

  bool get includesVisible =>
      this == TranslationAutoMode.visibleOnly ||
      this == TranslationAutoMode.visibleAndPreload;

  bool get includesPreload => this == TranslationAutoMode.visibleAndPreload;

  static TranslationAutoMode fromWireName(Object? value) {
    if (value is String) {
      for (final mode in TranslationAutoMode.values) {
        if (mode.wireName == value) {
          return mode;
        }
      }
    }
    return TranslationAutoMode.off;
  }
}

class NavConfigNotifier extends ChangeNotifier {
  NavConfigNotifier._();

  static final instance = NavConfigNotifier._();

  void notifyChange() {
    notifyListeners();
  }
}

class Settings with ChangeNotifier {
  Settings._create();

  /// Fresh-install defaults, before any archive is applied (L-1).
  static Settings freshDefaults() => Settings._create();

  /// Fields watched by the state-loss diagnostics (iOS investigation).
  /// Changes log only a summary (bool value, list length, map key
  /// count), never the full config or other user data.
  static const diagnosticWatchedKeys = <String>{
    'launcherHomeEnabled',
    'launcherHomeConfig',
    'explore_pages',
    'categories',
  };

  /// Write source attributed in diagnostic logs. Callers that apply
  /// bulk state (disk load, cloud sync) set this around their writes
  /// and restore the default afterwards.
  String diagnosticSource = 'settings[]=';

  static String _diagnosticSummary(String key, dynamic value) {
    if (value == null) return 'null';
    if (value is bool) return '$value';
    if (value is List) return 'list(len=${value.length})';
    if (value is Map) {
      final homeStyle = value['homeStyle'];
      return homeStyle is String
          ? 'map(keys=${value.length},homeStyle=$homeStyle)'
          : 'map(keys=${value.length})';
    }
    return value.runtimeType.toString();
  }

  static bool _isDiagnosticDefault(String key, dynamic value) {
    return switch (key) {
      'launcherHomeEnabled' => value != true,
      'launcherHomeConfig' => value is! Map,
      _ => value is! List || value.isEmpty,
    };
  }

  void _logDiagnosticChange(String key, dynamic oldValue, dynamic newValue) {
    final oldSummary = _diagnosticSummary(key, oldValue);
    final newSummary = _diagnosticSummary(key, newValue);
    if (oldSummary == newSummary) return;
    final fellBackToDefault =
        _isDiagnosticDefault(key, newValue) &&
        !_isDiagnosticDefault(key, oldValue);
    Log.info(
      'StateDiag',
      'source=$diagnosticSource key=$key '
          'old=$oldSummary new=$newSummary '
          'defaultFallback=$fellBackToDefault',
    );
  }

  /// Restores every setting to its fresh-install default in memory
  /// after a corrupt `appdata.json` load. Disk state is handled by
  /// the caller (quarantine/preserve); this never writes to disk.
  void resetToDefaultsForCorruptLoad() {
    final before = <String, dynamic>{
      for (final key in diagnosticWatchedKeys) key: _data[key],
    };
    final defaults = Settings._create()._data;
    _data
      ..clear()
      ..addAll(defaults);
    final previousSource = diagnosticSource;
    diagnosticSource = 'doInit-corrupt-load';
    for (final key in diagnosticWatchedKeys) {
      _logDiagnosticChange(key, before[key], _data[key]);
    }
    diagnosticSource = previousSource;
    notifyListeners();
    NavConfigNotifier.instance.notifyChange();
  }

  final _data = <String, dynamic>{
    'comicDisplayMode': 'detailed', // detailed, brief
    'comicTileScale': 1.00, // 0.75-1.25
    'recordsHubTab': 'timeline', // timeline, events
    'eventsEnabled': true,
    'comicMetaCacheEnabled': true,
    'comicMetaCacheLimitMB': 100, // 0 = unlimited
    'eventsCustomDisplaySettings': false,
    'eventsDisplayMode': 'detailed', // detailed, brief
    'eventsTileScale': 1.0, // 0.75-1.25
    'color': 'system', // red, pink, purple, green, orange, blue
    'theme_mode': 'system', // light, dark, system
    'fullscreenMode': false,
    'tabletDualPaneEnabled':
        true, // L-1 fresh-install default (see dualPaneLayoutMode)
    'tabletDualPaneRatio': 0.42,
    'tabletDefaultDetailSide': 'right', // left, right
    'dualPaneLayoutMode':
        null, // L-1: null+enabled=true => horizontal; original, horizontal, vertical, auto
    'dualPaneVerticalRatio': 0.55,
    'dualPaneDetailTarget': 'fixed', // fixed, opposite
    'dualPaneDetailFirst': false,
    'smartDualPaneLayout':
        'auto', // auto, off, force (legacy bool migrated on load)
    'smartLeftRightDetailLayout': 'auto', // auto, off, force
    'smartDetailSplitRatio': 0.55,
    'smartDetailActionsAboveChapters': true,
    'launcherHomeEnabled': false,
    'detailKenBurns': false,
    'detailKenBurnsStyle': 'auto',
    'detailKenBurnsSpeed': 'standard',
    'detailKenBurnsBreathing': true,
    'launcherHomeConfig': null,
    'heroRandomGroupHistoryPrefs': <Map<String, dynamic>>[],
    'topicScopeConfigPrefs': <String, dynamic>{},
    'customTopicsPrefs': <dynamic>[],
    'comicAliasGroupsPrefs': <dynamic>[],
    'topicAiConfigPrefs': <String, dynamic>{},
    'tabsEnabled': false,
    'tabletTabMode': 'listPaneOnly', // listPaneOnly, bothPanes
    'listResultOpenMode': 'newTab', // newTab, currentTab
    'comicDetailOpenMode': 'currentTab', // currentTab, newTab
    'readerTabBarMode': 'autoHide', // autoHide, alwaysShow, hidden
    'tabBarPosition': 'top', // top, bottom, left, right
    'tabBarPositionLeft': 'follow', // follow global, or top/bottom/left/right
    'tabBarPositionRight': 'follow',
    'tabBarVerticalWidth': 168.0, // vertical tab sidebar width
    'tabPreviewEnabled': true,
    'tabCardSize': 'adaptive', // compact, adaptive, large
    'tabReorderMode': 'insertion', // insertion, swapping
    'tabSwipeDismissEnabled': true,
    'tabHistoryEnabled': true,
    'tabHistoryMaxCount': 100,
    'tabIdleThresholdDays': 3,
    'tabIdleEnabled': true,
    'tabBarHideIdleTabs': true,
    'tabIdleApplyToAutoGroups': true,
    'tabIdleApplyToCustomGroups': true,
    'tabIdleExemptTabIds': <String>[],
    'tabIdleNullBaselinePrefs': <String, dynamic>{},
    'tabSourceCollapsePrefs': null, // versioned local-only (2G.3)
    'tabSourceViewPrefs': null, // versioned local-only (2G.3)
    'tabPinnedSources': null, // versioned local-only (2G.4 A)
    'tabSourceDisplayPrefs': null, // versioned local-only (2G.4 B)
    'tabGroupsV2': null, // versioned local-only unified groups (2H.1)
    'tabGroupOverlayPrefs': null, // versioned local-only overlay memory (2H.3)
    'tabTempUngroupedPrefs': null, // versioned local-only temp-ungrouped (2H.4)
    'tabAutoGroupSortPrefs': null, // versioned local-only auto sort (2I)
    'tabHistoryRecordReader': true,
    'tabBookmarks': <Map<String, dynamic>>[],
    'tabGroups':
        <Map<String, dynamic>>[], // local-only custom tab groups (Phase 1C-1)
    'tabHistoryRecords': <Map<String, dynamic>>[],
    'tabRestoreSessionOnLaunch': true,
    'tabCurrentSession': null,
    'tabLastSession': null,
    'workspaceHistoryLeft': <Map<String, dynamic>>[],
    'workspaceHistoryRight': <Map<String, dynamic>>[],
    'workspaceBookmarks': <Map<String, dynamic>>[],
    'navPosition': 'original', // original, left, right
    'navBehavior': 'auto', // original, compact, labeled, auto, overlay
    'navStatusShowTime': true,
    'navStatusButtonEnabled': true,
    'navStatusLayout': 'auto', // auto, vertical, horizontal
    'navStatusDisplayMode':
        'dualRing', // dualRing, singleRingBattery, singleRingDownload
    'navStatusHideIdleInnerRing': false,
    'navStatusShowBattery': true,
    'navStatusShowCharging': true,
    'navStatusShowLowBatteryAlert': true,
    'navStatusShowDownloads': true,
    'navStatusShowDownloadAlerts': true,
    'navStatusBatteryListenMode':
        'onVisible', // realtime, periodic, onVisible, onResumed, disabled
    'navStatusDownloadListenMode': 'onVisible', // realtime, onVisible, disabled
    'navStatusRefreshMode': 'threshold', // realtime, threshold, onStateChange
    'navStatusBatteryStepThreshold': 5, // 1, 2, 5, 10
    'navStatusAnimationEnabled': true,
    'navStatusBatteryMoveAnimation': true,
    'navStatusRingProgressAnimation': true,
    'navStatusBadgeAnimation': true,
    'navStatusTimeAnimationEnabled': true,
    'navStatusTimeRefreshMode': 'minute', // second, minute, fiveMinute
    'navStatusAnimationDuration': 250, // in ms
    'navStatusPerformanceProfile':
        'balanced', // staticPowerSave, balanced, responsive, custom
    'edgeSwipeEnabled': false,
    'edgeSwipeWidth': 24.0, // 8.0 - 48.0 dp
    'quickNavEnabled': true,
    'quickNavReaderPagingEnabled': true,
    'quickNavReadKeepSidebar': true,
    'quickNavPageBoundary': 'off',
    'quickNavPreloadScreens': 0,
    'quickNavPrefetchPages': 0,
    'newFavoriteAddTo': 'end', // start, end
    'moveFavoriteAfterRead': 'none', // none, end, start
    'proxy': 'system', // direct, system, proxy string
    'explore_pages': [],
    'categories': [],
    'favorites': [],
    'searchSources': null,
    'showFavoriteStatusOnTile': true,
    'showHistoryStatusOnTile': false,
    'blockedWords': [],
    'blockedCommentWords': [],
    'comicFilterRules': [],
    'comicFilterEnabled': true,
    'comicFilterStrictInclude': false,
    'comicFilterApplyToLocal': false,
    'defaultSearchTarget': null,
    'autoPageTurningInterval': 5, // in seconds
    'readerMode': 'galleryLeftToRight', // values of [ReaderMode]
    'readerScreenPicNumberForLandscape': 1, // 1 - 5
    'readerScreenPicNumberForPortrait': 1, // 1 - 5
    'enableTapToTurnPages': true,
    'continuousChapterTransition': true,
    'reverseTapToTurnPages': false,
    'enablePageAnimation': true,
    'language': 'system', // system, zh-CN, zh-TW, en-US
    'cacheSize': 2048, // in MB
    'downloadThreads': 5,
    'enableLongPressToZoom': true,
    'longPressZoomPosition': "press", // press, center
    'checkUpdateOnStart': false,
    'limitImageWidth': true,
    'webdav': [], // empty means not configured
    "disableSyncFields": "", // "field1, field2, ..."
    'dataVersion': 0,
    'quickFavorite': null,
    'enableTurnPageByVolumeKey': true,
    'enableClockAndBatteryInfoInReader': true,
    'quickCollectImage': 'No', // No, DoubleTap, Swipe
    'authorizationRequired': false,
    'onClickFavorite': 'viewDetail', // viewDetail, read
    'enableDnsOverrides': false,
    'dnsOverrides': {},
    'enableCustomImageProcessing': false,
    'customImageProcessing': defaultCustomImageProcessing,
    'sni': true,
    'autoAddLanguageFilter': 'none', // none, chinese, english, japanese
    'comicSourceListUrl': '',
    'preloadImageCount': 4,
    'followUpdatesFolder': null,
    'initialPage': '0',
    'comicListDisplayMode': 'paging', // paging, continuous
    'readingStatsDisplayMode': 'list', // list, card
    'enableSwipeBack':
        true, // enable left-edge swipe back in single-column settings
    'showPageNumberInReader': true,
    'showSingleImageOnFirstPage': false,
    'enableDoubleTapToZoom': true,
    'enableTagMapping': false,
    'reverseChapterOrder': false,
    'showSystemStatusBar': false,
    'comicSpecificSettings': <String, Map<String, dynamic>>{},
    'deviceSpecificSettings': <String, Map<String, dynamic>>{},
    'deviceId': '',
    'ignoreBadCertificate': false,
    'redactLogs': true,
    'readerScrollSpeed': 1.0, // 0.5 - 3.0
    'localFavoritesFirst': true,
    'autoCloseFavoritePanel': false,
    'showChapterComments': true, // show chapter comments in reader
    'showChapterCommentsAtEnd':
        false, // show chapter comments at end of chapter
    'skipFrontPages': 0,
    'skipEndPages': 0,
    'spreadSplitStrategy':
        0, // 0: original, 1: fixedRatio, 2: verticalAnchor, 3: smart
    'spreadSplitOrder': 0, // 0: auto, 1: rightToLeft, 2: leftToRight
    'spreadSplitOffset': 0.0,
    'spreadSplitLeftInset': 0.0,
    'spreadSplitRightInset': 0.0,
    'spreadSplitAspectRatioThreshold': 1.2,
    'enableMarginAlign': true,
    'readerBackgroundMode':
        0, // 0: off, 1: follow current page, 2: unified chapter
    'imageProcessingRecipe': <String, dynamic>{'enabled': false},
    'processingExecutionMode': 'local_only',
    'processingCapabilityTier': 'auto',
    'collabServerEnabled': false,
    'collabServerPort': 18765,
    'collabServerHost': '',
    'collabServerClientPort': 18765,
    'collabTimeoutMs': 8000,
    'collabPairingToken': '',
    'ocrSourceLanguage': 'en-US',
    'ocrRecognitionLanguages': <String>[],
    'ocrRecognitionLevel': 'accurate',
    'ocrUsesLanguageCorrection': true,
    'ocrAutomaticallyDetectsLanguage': false,
    'ocrDebugMode': false,
    'ocrDebugIncludeText': false,
    'ocrAutoRecognize': false,
    'ocrMinimumTextHeight': null,
    'ocrRegionOfInterest': null,
    'ocrRevision': null,
    'ocrOrientationOverride': null,
    'ocrCustomWords': <String>[],
    'translationOverlayEnabled': false,
    'translationAutoMode': 'off',
    'translationTextOrientationMode':
        0, // 0: auto, 1: force horizontal, 2: force vertical
    'ocrOverlayMode':
        0, // 0: hidden, 1: outline, 2: outline + translucent bottom
    'showTranslationCoverageRegions': false,
    'translationProviders': <dynamic>[],
    'activeTranslationProviderId': '',
    'translationSourceLanguage': 'en',
    'translationTargetLanguage': 'zh-CN',
    'translationTargetLanguages': <String>['zh-CN'],
    'translationTargetLanguagesSyncedPrimary': 'zh-CN',
    'pendingTranslationCredentialCleanups': <dynamic>[],
  };

  static const String defaultTranslationTargetLanguage = 'zh-CN';
  static const List<String> defaultTranslationTargetLanguages = <String>[
    'zh-CN',
  ];
  static const Set<String> _translationTargetGroupKeys = <String>{
    'translationTargetLanguage',
    'translationTargetLanguages',
    'translationTargetLanguagesSyncedPrimary',
  };

  /// Normalizes a raw target language list: keeps non-empty trimmed strings,
  /// preserves first-seen order, and deduplicates case-insensitively.
  static List<String> normalizeTranslationTargetLanguages(
    Iterable<dynamic>? raw,
  ) {
    if (raw == null) return const <String>[];
    final result = <String>[];
    final seenLower = <String>{};
    for (final item in raw) {
      if (item is! String) continue;
      final trimmed = item.trim();
      if (trimmed.isEmpty) continue;
      if (seenLower.add(trimmed.toLowerCase())) {
        result.add(trimmed);
      }
    }
    return result;
  }

  /// Atomically writes the 3 translation target language fields directly to
  /// [_data] without triggering intermediate `operator []=` side effects.
  void setTranslationTargetLanguagesAtomically(
    List<String> languages, {
    String? syncedPrimaryOverride,
    bool notify = true,
  }) {
    final normalized = normalizeTranslationTargetLanguages(languages);
    final effective = normalized.isNotEmpty
        ? normalized
        : List<String>.from(defaultTranslationTargetLanguages);
    final overrideTrimmed = syncedPrimaryOverride?.trim();
    final syncedPrimary =
        (overrideTrimmed != null && overrideTrimmed.isNotEmpty)
        ? overrideTrimmed
        : effective.first;

    _data['translationTargetLanguages'] = List<String>.unmodifiable(effective);
    _data['translationTargetLanguage'] = effective.first;
    _data['translationTargetLanguagesSyncedPrimary'] = syncedPrimary;

    if (notify) {
      notifyListeners();
      NavConfigNotifier.instance.notifyChange();
    }
  }

  /// Resets the 3 translation target language fields to defaults (e.g. before
  /// disk reload to prevent singleton state leaking across loads).
  void resetTranslationTargetGroupDefaults({bool notify = false}) {
    setTranslationTargetLanguagesAtomically(
      defaultTranslationTargetLanguages,
      notify: notify,
    );
  }

  static const Object _noValue = Object();

  /// Restores raw snapshot values for translation preference fields during
  /// transactional rollback in [TranslationPreferencesStore].
  ///
  /// Restores all fields silently before emitting a single combined
  /// notification so listeners never observe a half-rolled-back state.
  void restoreTranslationTargetGroupRaw({
    Object? sourceLanguage = _noValue,
    dynamic targetLanguage,
    dynamic targetLanguages,
    dynamic syncedPrimary,
    bool notify = true,
  }) {
    if (!identical(sourceLanguage, _noValue)) {
      _data['translationSourceLanguage'] = sourceLanguage;
    }
    _data['translationTargetLanguage'] = targetLanguage;
    _data['translationTargetLanguages'] = targetLanguages;
    _data['translationTargetLanguagesSyncedPrimary'] = syncedPrimary;
    if (notify) {
      notifyListeners();
      NavConfigNotifier.instance.notifyChange();
    }
  }

  /// Unified Strategy B 3-field resolution used by both local JSON loading
  /// ([applyFromJson]) and cloud sync ([Appdata._syncTranslationTargetGroup]).
  ///
  /// Concurrent offline edits on multiple devices remain bounded by `DataSync`
  /// whole-snapshot `dataVersion` replacement and cannot be losslessly merged.
  void applyTranslationTargetGroupStrategyB(
    Map<String, dynamic> sourceSettings, {
    required bool notify,
    bool skipIfAbsent = false,
  }) {
    if (skipIfAbsent &&
        !_translationTargetGroupKeys.any(sourceSettings.containsKey)) {
      return;
    }

    final rawList = sourceSettings['translationTargetLanguages'];
    final rawLegacy = sourceSettings['translationTargetLanguage'];
    final rawSyncedPrimary =
        sourceSettings['translationTargetLanguagesSyncedPrimary'];

    final normalizedList = rawList is Iterable
        ? normalizeTranslationTargetLanguages(rawList)
        : <String>[];
    final legacyTrimmed = (rawLegacy is String && rawLegacy.trim().isNotEmpty)
        ? rawLegacy.trim()
        : null;
    final syncedTrimmed =
        (rawSyncedPrimary is String && rawSyncedPrimary.trim().isNotEmpty)
        ? rawSyncedPrimary.trim()
        : null;

    if (normalizedList.isEmpty) {
      final migrated = legacyTrimmed ?? defaultTranslationTargetLanguage;
      setTranslationTargetLanguagesAtomically(<String>[
        migrated,
      ], notify: notify);
      return;
    }

    if (syncedTrimmed == null) {
      setTranslationTargetLanguagesAtomically(normalizedList, notify: notify);
      return;
    }

    if (legacyTrimmed != null &&
        legacyTrimmed.toLowerCase() != syncedTrimmed.toLowerCase()) {
      final merged = normalizeTranslationTargetLanguages(<String>[
        legacyTrimmed,
        ...normalizedList,
      ]);
      setTranslationTargetLanguagesAtomically(merged, notify: notify);
      return;
    }

    setTranslationTargetLanguagesAtomically(normalizedList, notify: notify);
  }

  Map<String, dynamic> toJson() {
    return Map<String, dynamic>.from(_data);
  }

  static Settings fromJson(Map<String, dynamic> json) {
    final instance = Settings._create();
    instance.applyFromJson(json);
    return instance;
  }

  void applyFromJson(Map<String, dynamic> json) {
    // L-1 fix: fresh installs default to horizontal via
    // dualPaneLayoutMode=null + tabletDualPaneEnabled=true (parsed by
    // parseDualPaneLayoutMode). An existing archive missing both keys
    // predates dual panes: force enabled=false so the fresh default
    // does not flip very old single-pane users, without splitting the
    // two keys. Explicit modes are kept; a missing enabled flag is
    // synced from the explicit mode.
    if (!json.containsKey('dualPaneLayoutMode') ||
        json['dualPaneLayoutMode'] == null) {
      this['dualPaneLayoutMode'] = null;
      if (!json.containsKey('tabletDualPaneEnabled') ||
          json['tabletDualPaneEnabled'] == null) {
        this['tabletDualPaneEnabled'] = false;
      }
    } else if (!json.containsKey('tabletDualPaneEnabled') ||
        json['tabletDualPaneEnabled'] == null) {
      this['tabletDualPaneEnabled'] = json['dualPaneLayoutMode'] != 'original';
    }
    // Stage I-1: missing/null idle-policy keys fall back to defaults
    // (disk load / fromJson only; cloud sync strips these keys).
    for (final key in const [
      'tabIdleEnabled',
      'tabBarHideIdleTabs',
      'tabIdleApplyToAutoGroups',
      'tabIdleApplyToCustomGroups',
      'tabIdleExemptTabIds',
      'tabIdleNullBaselinePrefs',
    ]) {
      if (!json.containsKey(key) || json[key] == null) {
        this[key] = switch (key) {
          'tabIdleExemptTabIds' => <String>[],
          'tabIdleNullBaselinePrefs' => <String, dynamic>{},
          _ => true,
        };
      }
    }
    for (final key in json.keys) {
      if (_translationTargetGroupKeys.contains(key)) {
        continue;
      }
      final value = json[key];
      if (value != null) {
        if (key == 'comicDisplayMode' || key == 'eventsDisplayMode') {
          if (value == 0 ||
              value == false ||
              value == '0' ||
              value == 'false') {
            this[key] = 'detailed';
          } else if (value == 1 ||
              value == true ||
              value == '1' ||
              value == 'true') {
            this[key] = 'brief';
          } else if (value != 'detailed' && value != 'brief') {
            this[key] = 'detailed';
          } else {
            this[key] = value;
          }
        } else if (key == 'smartDualPaneLayout') {
          this[key] = value == true
              ? 'auto'
              : value == false
              ? 'off'
              : (value == 'auto' || value == 'off' || value == 'force')
              ? value
              : 'auto';
        } else if (key == 'fullscreenMode') {
          this[key] = value is bool ? value : false;
        } else {
          this[key] = value;
        }
      } else if (key == 'tabIdleThresholdDays') {
        this[key] = null;
      } else if (_ocrSafeBoolKeys.contains(key)) {
        this[key] = false;
      } else if (key == 'ocrAutoRecognizeMode') {
        this[key] = OcrAutoRecognizeMode.off.wireName;
      } else if (key == 'translationAutoMode') {
        this[key] = TranslationAutoMode.off.wireName;
      } else if (key == 'translationProviders') {
        this[key] = <dynamic>[];
      } else if (key == 'activeTranslationProviderId') {
        this[key] = '';
      } else if (key == 'translationSourceLanguage') {
        this[key] = 'en';
      } else if (key == 'pendingTranslationCredentialCleanups') {
        this[key] = <dynamic>[];
      }
    }

    applyTranslationTargetGroupStrategyB(json, notify: false);
  }

  static const _ocrSafeBoolKeys = <String>{
    'ocrDebugMode',
    'ocrDebugIncludeText',
    'ocrAutoRecognize',
  };

  bool _safeBool(String key, {bool fallback = false}) {
    final value = _data[key];
    return value is bool ? value : fallback;
  }

  String _safeString(
    String key, {
    required String fallback,
    required Set<String> allowed,
  }) {
    final value = _data[key];
    if (value is String && allowed.contains(value)) {
      return value;
    }
    _data[key] = fallback;
    return fallback;
  }

  double _safeDouble(
    String key, {
    required double fallback,
    required double min,
    required double max,
  }) {
    final value = _data[key];
    if (value is num) {
      final clamped = value.toDouble().clamp(min, max);
      _data[key] = clamped;
      return clamped;
    }
    _data[key] = fallback;
    return fallback;
  }

  String get navPosition => _safeString(
    'navPosition',
    fallback: 'original',
    allowed: {'original', 'left', 'right'},
  );

  String get navBehavior => _safeString(
    'navBehavior',
    fallback: 'auto',
    allowed: {'original', 'compact', 'labeled', 'auto', 'overlay'},
  );

  String get recordsHubTab => _safeString(
    'recordsHubTab',
    fallback: 'timeline',
    allowed: {'timeline', 'events'},
  );

  double get edgeSwipeWidth =>
      _safeDouble('edgeSwipeWidth', fallback: 24.0, min: 8.0, max: 48.0);

  double get tabletDualPaneRatio =>
      _safeDouble('tabletDualPaneRatio', fallback: 0.42, min: 0.01, max: 0.99);

  String get tabletTabMode => _safeString(
    'tabletTabMode',
    fallback: 'listPaneOnly',
    allowed: {'listPaneOnly', 'bothPanes'},
  );

  String get listResultOpenMode => _safeString(
    'listResultOpenMode',
    fallback: 'newTab',
    allowed: {'newTab', 'currentTab'},
  );

  String get comicDetailOpenMode => _safeString(
    'comicDetailOpenMode',
    fallback: 'currentTab',
    allowed: {'currentTab', 'newTab'},
  );

  String get readerTabBarMode => _safeString(
    'readerTabBarMode',
    fallback: 'autoHide',
    allowed: {'autoHide', 'alwaysShow', 'hidden'},
  );

  bool get tabPreviewEnabled {
    final value = _data['tabPreviewEnabled'];
    return value is bool ? value : true;
  }

  bool get fullscreenMode {
    final value = _data['fullscreenMode'];
    if (value is bool) {
      return value;
    }
    _data['fullscreenMode'] = false;
    return false;
  }

  String get tabCardSize => _safeString(
    'tabCardSize',
    fallback: 'adaptive',
    allowed: {'compact', 'adaptive', 'large'},
  );

  String get tabReorderMode => _safeString(
    'tabReorderMode',
    fallback: 'insertion',
    allowed: {'insertion', 'swapping'},
  );

  bool get tabSwipeDismissEnabled {
    final value = _data['tabSwipeDismissEnabled'];
    return value is bool ? value : true;
  }

  bool get tabHistoryEnabled {
    final value = _data['tabHistoryEnabled'];
    return value is bool ? value : true;
  }

  int get tabHistoryMaxCount {
    final val = _data['tabHistoryMaxCount'];
    if (val is num) {
      return val.toInt().clamp(10, 500);
    }
    return 100;
  }

  static int normalizeTabIdleThresholdDays(dynamic value) =>
      (value is int && value >= 1) ? value.clamp(1, 365) : 3;

  int get tabIdleThresholdDays =>
      normalizeTabIdleThresholdDays(_data['tabIdleThresholdDays']);

  // ---- Stage I-1 idle policy settings (all local-only) ----
  bool _idleBool(String key) {
    final v = _data[key];
    return v is bool ? v : true;
  }

  bool get tabIdleEnabled => _idleBool('tabIdleEnabled');
  bool get tabBarHideIdleTabs => _idleBool('tabBarHideIdleTabs');
  bool get tabIdleApplyToAutoGroups => _idleBool('tabIdleApplyToAutoGroups');
  bool get tabIdleApplyToCustomGroups =>
      _idleBool('tabIdleApplyToCustomGroups');

  static List<String> normalizeTabIdleExemptTabIds(dynamic value) {
    if (value is! Iterable) return const [];
    final out = <String>[];
    for (final e in value) {
      if (e is String && e.trim().isNotEmpty && !out.contains(e.trim())) {
        out.add(e.trim());
      }
    }
    return out;
  }

  List<String> get tabIdleExemptTabIds =>
      normalizeTabIdleExemptTabIds(_data['tabIdleExemptTabIds']);

  bool isTabIdleExempt(String tabId) => tabIdleExemptTabIds.contains(tabId);

  void setTabIdleExempt(String tabId, bool exempt) {
    final id = tabId.trim();
    if (id.isEmpty) return;
    final next = [...tabIdleExemptTabIds];
    if (exempt) {
      if (!next.contains(id)) next.add(id);
    } else {
      next.remove(id);
    }
    this['tabIdleExemptTabIds'] = next;
  }

  /// scope -> (tabId -> firstSeenMs); non-positive / non-int dropped.
  static Map<String, Map<String, int>> normalizeTabIdleNullBaselinePrefs(
    dynamic value,
  ) {
    if (value is! Map) return {};
    final out = <String, Map<String, int>>{};
    value.forEach((scope, inner) {
      if (scope is! String || scope.isEmpty || inner is! Map) return;
      final m = <String, int>{};
      inner.forEach((tabId, ms) {
        if (tabId is String && tabId.isNotEmpty && ms is int && ms > 0) {
          m[tabId] = ms;
        }
      });
      if (m.isNotEmpty) out[scope] = m;
    });
    return out;
  }

  Map<String, Map<String, int>> get tabIdleNullBaselinePrefs =>
      normalizeTabIdleNullBaselinePrefs(_data['tabIdleNullBaselinePrefs']);

  Map<String, int> tabIdleNullBaselineForScope(String scope) =>
      tabIdleNullBaselinePrefs[scope] ?? const {};

  /// Replace one scope's baseline map (empty map removes the scope).
  void setTabIdleNullBaselineForScope(String scope, Map<String, int> value) {
    final all = tabIdleNullBaselinePrefs;
    final cleaned = normalizeTabIdleNullBaselinePrefs({scope: value})[scope];
    if (cleaned == null) {
      all.remove(scope);
    } else {
      all[scope] = cleaned;
    }
    this['tabIdleNullBaselinePrefs'] = {
      for (final e in all.entries) e.key: Map<String, dynamic>.from(e.value),
    };
  }

  bool get tabHistoryRecordReader {
    final value = _data['tabHistoryRecordReader'];
    return value is bool ? value : true;
  }

  List get tabBookmarks {
    final value = _data['tabBookmarks'];
    return value is List ? value : const [];
  }

  List get tabHistoryRecords {
    final value = _data['tabHistoryRecords'];
    return value is List ? value : const [];
  }

  bool get tabRestoreSessionOnLaunch =>
      _data['tabRestoreSessionOnLaunch'] as bool? ?? true;
  set tabRestoreSessionOnLaunch(bool value) {
    this['tabRestoreSessionOnLaunch'] = value;
  }

  Map<String, dynamic>? get tabCurrentSession {
    final value = _data['tabCurrentSession'];
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  set tabCurrentSession(Map<String, dynamic>? value) {
    this['tabCurrentSession'] = value;
  }

  Map<String, dynamic>? get tabLastSession {
    final value = _data['tabLastSession'];
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    return null;
  }

  set tabLastSession(Map<String, dynamic>? value) {
    this['tabLastSession'] = value;
  }

  String get navStatusLayout => _safeString(
    'navStatusLayout',
    fallback: 'auto',
    allowed: {'auto', 'vertical', 'horizontal'},
  );

  String get navStatusDisplayMode => _safeString(
    'navStatusDisplayMode',
    fallback: 'dualRing',
    allowed: {'dualRing', 'singleRingBattery', 'singleRingDownload'},
  );

  String get navStatusPerformanceProfile => _safeString(
    'navStatusPerformanceProfile',
    fallback: 'balanced',
    allowed: {'staticPowerSave', 'balanced', 'responsive', 'custom'},
  );

  String get navStatusBatteryListenMode => _safeString(
    'navStatusBatteryListenMode',
    fallback: 'onVisible',
    allowed: {'realtime', 'periodic', 'onVisible', 'onResumed', 'disabled'},
  );

  String get navStatusDownloadListenMode => _safeString(
    'navStatusDownloadListenMode',
    fallback: 'onVisible',
    allowed: {'realtime', 'onVisible', 'disabled'},
  );

  String get navStatusRefreshMode => _safeString(
    'navStatusRefreshMode',
    fallback: 'threshold',
    allowed: {'realtime', 'threshold', 'onStateChange'},
  );

  String get navStatusTimeRefreshMode => _safeString(
    'navStatusTimeRefreshMode',
    fallback: 'minute',
    allowed: {'second', 'minute', 'fiveMinute'},
  );

  bool get navStatusTimeAnimationEnabled {
    final value = _data['navStatusTimeAnimationEnabled'];
    return value is bool ? value : true;
  }

  operator [](String key) {
    switch (key) {
      case 'navStatusLayout':
        return navStatusLayout;
      case 'navStatusDisplayMode':
        return navStatusDisplayMode;
      case 'navStatusPerformanceProfile':
        return navStatusPerformanceProfile;
      case 'navStatusBatteryListenMode':
        return navStatusBatteryListenMode;
      case 'navStatusDownloadListenMode':
        return navStatusDownloadListenMode;
      case 'navStatusRefreshMode':
        return navStatusRefreshMode;
      case 'navStatusTimeRefreshMode':
        return navStatusTimeRefreshMode;
      case 'navStatusTimeAnimationEnabled':
        return navStatusTimeAnimationEnabled;
      case 'navPosition':
        return navPosition;
      case 'navBehavior':
        return navBehavior;
      case 'recordsHubTab':
        return recordsHubTab;
      case 'edgeSwipeWidth':
        return edgeSwipeWidth;
      case 'tabletDualPaneRatio':
        return tabletDualPaneRatio;
      case 'tabletTabMode':
        return tabletTabMode;
      case 'listResultOpenMode':
        return listResultOpenMode;
      case 'comicDetailOpenMode':
        return comicDetailOpenMode;
      case 'readerTabBarMode':
        return readerTabBarMode;
      case 'tabPreviewEnabled':
        return tabPreviewEnabled;
      case 'fullscreenMode':
        return fullscreenMode;
      case 'tabCardSize':
        return tabCardSize;
      case 'tabReorderMode':
        return tabReorderMode;
      case 'tabSwipeDismissEnabled':
        return tabSwipeDismissEnabled;
      case 'tabHistoryEnabled':
        return tabHistoryEnabled;
      case 'tabHistoryMaxCount':
        return tabHistoryMaxCount;
      case 'tabIdleThresholdDays':
        return tabIdleThresholdDays;
      case 'tabIdleEnabled':
        return tabIdleEnabled;
      case 'tabBarHideIdleTabs':
        return tabBarHideIdleTabs;
      case 'tabIdleApplyToAutoGroups':
        return tabIdleApplyToAutoGroups;
      case 'tabIdleApplyToCustomGroups':
        return tabIdleApplyToCustomGroups;
      case 'tabIdleExemptTabIds':
        return tabIdleExemptTabIds;
      case 'tabIdleNullBaselinePrefs':
        return {
          for (final e in tabIdleNullBaselinePrefs.entries)
            e.key: Map<String, dynamic>.from(e.value),
        };
      case 'tabHistoryRecordReader':
        return tabHistoryRecordReader;
      case 'tabBookmarks':
        return tabBookmarks;
      case 'tabHistoryRecords':
        return tabHistoryRecords;
      case 'tabRestoreSessionOnLaunch':
        return tabRestoreSessionOnLaunch;
      case 'tabCurrentSession':
        return tabCurrentSession;
      case 'tabLastSession':
        return tabLastSession;
      case 'ocrDebugMode':
      case 'ocrDebugIncludeText':
      case 'ocrAutoRecognize':
        return _safeBool(key);
      case 'ocrAutoRecognizeMode':
        return _resolveGlobalOcrAutoRecognizeMode().wireName;
      case 'translationAutoMode':
        return _resolveGlobalTranslationAutoMode().wireName;
      case 'translationProviders':
        final providers = _data[key];
        return providers is List ? providers : const <dynamic>[];
      case 'activeTranslationProviderId':
        final activeId = _data[key];
        return activeId is String ? activeId : '';
      case 'translationSourceLanguage':
        final srcLang = _data[key];
        return (srcLang is String && srcLang.trim().isNotEmpty)
            ? srcLang
            : 'en';
      case 'translationTargetLanguage':
        final dstLang = _data[key];
        return (dstLang is String && dstLang.trim().isNotEmpty)
            ? dstLang.trim()
            : defaultTranslationTargetLanguage;
      case 'translationTargetLanguages':
        final rawList = _data[key];
        final normalized = rawList is Iterable
            ? normalizeTranslationTargetLanguages(rawList)
            : const <String>[];
        if (normalized.isNotEmpty) {
          return List<String>.unmodifiable(normalized);
        }
        return List<String>.unmodifiable(<String>[
          this['translationTargetLanguage'] as String,
        ]);
      case 'translationTargetLanguagesSyncedPrimary':
        final synced = _data[key];
        return (synced is String && synced.trim().isNotEmpty)
            ? synced.trim()
            : '';
      case 'pendingTranslationCredentialCleanups':
        final cleanups = _data[key];
        return cleanups is List ? cleanups : const <dynamic>[];
      default:
        return _data[key];
    }
  }

  operator []=(String key, dynamic value) {
    final diagnosticOldValue = diagnosticWatchedKeys.contains(key)
        ? _data[key]
        : null;
    switch (key) {
      case 'navStatusLayout':
        _data[key] = {'auto', 'vertical', 'horizontal'}.contains(value)
            ? value
            : 'auto';
        break;
      case 'navStatusDisplayMode':
        _data[key] =
            {
              'dualRing',
              'singleRingBattery',
              'singleRingDownload',
            }.contains(value)
            ? value
            : 'dualRing';
        break;
      case 'navStatusPerformanceProfile':
        _data[key] =
            {
              'staticPowerSave',
              'balanced',
              'responsive',
              'custom',
            }.contains(value)
            ? value
            : 'balanced';
        break;
      case 'navStatusBatteryListenMode':
        _data[key] =
            {
              'realtime',
              'periodic',
              'onVisible',
              'onResumed',
              'disabled',
            }.contains(value)
            ? value
            : 'onVisible';
        break;
      case 'navStatusDownloadListenMode':
        _data[key] = {'realtime', 'onVisible', 'disabled'}.contains(value)
            ? value
            : 'onVisible';
        break;
      case 'navStatusRefreshMode':
        _data[key] = {'realtime', 'threshold', 'onStateChange'}.contains(value)
            ? value
            : 'threshold';
        break;
      case 'navStatusTimeRefreshMode':
        _data[key] = {'second', 'minute', 'fiveMinute'}.contains(value)
            ? value
            : 'minute';
        break;
      case 'navStatusTimeAnimationEnabled':
        _data[key] = value is bool ? value : true;
        break;
      case 'navStatusBatteryStepThreshold':
        if (value is num) {
          _data[key] = value.toInt().clamp(1, 20);
        } else {
          _data[key] = 5;
        }
        break;
      case 'navPosition':
        _data[key] = {'original', 'left', 'right'}.contains(value)
            ? value
            : 'original';
        break;
      case 'navBehavior':
        _data[key] =
            {
              'original',
              'compact',
              'labeled',
              'auto',
              'overlay',
            }.contains(value)
            ? value
            : 'auto';
        break;
      case 'recordsHubTab':
        _data[key] = {'timeline', 'events'}.contains(value)
            ? value
            : 'timeline';
        break;
      case 'edgeSwipeWidth':
        if (value is num) {
          _data[key] = value.toDouble().clamp(8.0, 48.0);
        } else {
          _data[key] = 24.0;
        }
        break;
      case 'tabletDualPaneRatio':
        if (value is num) {
          _data[key] = value.toDouble().clamp(0.01, 0.99);
        } else {
          _data[key] = 0.42;
        }
        break;
      case 'tabletTabMode':
        _data[key] = {'listPaneOnly', 'bothPanes'}.contains(value)
            ? value
            : 'listPaneOnly';
        break;
      case 'listResultOpenMode':
        _data[key] = {'newTab', 'currentTab'}.contains(value)
            ? value
            : 'newTab';
        break;
      case 'comicDetailOpenMode':
        _data[key] = {'currentTab', 'newTab'}.contains(value)
            ? value
            : 'currentTab';
        break;
      case 'readerTabBarMode':
        _data[key] = {'autoHide', 'alwaysShow', 'hidden'}.contains(value)
            ? value
            : 'autoHide';
        break;
      case 'tabPreviewEnabled':
        _data[key] = value is bool ? value : true;
        break;
      case 'fullscreenMode':
        _data[key] = value is bool ? value : false;
        break;
      case 'tabCardSize':
        _data[key] = {'compact', 'adaptive', 'large'}.contains(value)
            ? value
            : 'adaptive';
        break;
      case 'tabReorderMode':
        _data[key] = {'insertion', 'swapping'}.contains(value)
            ? value
            : 'insertion';
        break;
      case 'tabSwipeDismissEnabled':
        _data[key] = value is bool ? value : true;
        break;
      case 'tabHistoryEnabled':
        _data[key] = value is bool ? value : true;
        break;
      case 'tabHistoryMaxCount':
        if (value is num) {
          _data[key] = value.toInt().clamp(10, 500);
        } else {
          _data[key] = 100;
        }
        break;
      case 'tabSourceCollapsePrefs':
      case 'tabSourceViewPrefs':
      case 'tabPinnedSources':
      case 'tabSourceDisplayPrefs':
      case 'tabGroupsV2':
      case 'tabGroupOverlayPrefs':
      case 'tabTempUngroupedPrefs':
      case 'tabAutoGroupSortPrefs':
        _data[key] = value is Map ? Map<String, dynamic>.from(value) : null;
        break;
      case 'tabIdleThresholdDays':
        _data[key] = normalizeTabIdleThresholdDays(value);
        break;
      case 'tabIdleEnabled':
      case 'tabBarHideIdleTabs':
      case 'tabIdleApplyToAutoGroups':
      case 'tabIdleApplyToCustomGroups':
        _data[key] = value is bool ? value : true;
        break;
      case 'tabIdleExemptTabIds':
        _data[key] = normalizeTabIdleExemptTabIds(value);
        break;
      case 'tabIdleNullBaselinePrefs':
        _data[key] = {
          for (final e in normalizeTabIdleNullBaselinePrefs(value).entries)
            e.key: Map<String, dynamic>.from(e.value),
        };
        break;
      case 'tabHistoryRecordReader':
        _data[key] = value is bool ? value : true;
        break;
      case 'tabBookmarks':
        _data[key] = value is List ? value : <Map<String, dynamic>>[];
        break;
      case 'tabHistoryRecords':
        _data[key] = value is List ? value : <Map<String, dynamic>>[];
        break;
      case 'tabRestoreSessionOnLaunch':
        _data[key] = value is bool ? value : true;
        break;
      case 'tabCurrentSession':
        _data[key] = value is Map ? Map<String, dynamic>.from(value) : null;
        break;
      case 'tabLastSession':
        _data[key] = value is Map ? Map<String, dynamic>.from(value) : null;
        break;
      case 'workspaceHistoryLeft':
      case 'workspaceHistoryRight':
      case 'workspaceBookmarks':
        _data[key] = value is List ? value : <Map<String, dynamic>>[];
        break;
      case 'ocrDebugMode':
      case 'ocrDebugIncludeText':
      case 'ocrAutoRecognize':
        _data[key] = value is bool ? value : false;
        break;
      case 'ocrAutoRecognizeMode':
        _data[key] = OcrAutoRecognizeMode.fromWireName(value).wireName;
        break;
      case 'translationAutoMode':
        _data[key] = TranslationAutoMode.fromWireName(value).wireName;
        break;
      case 'translationProviders':
        _data[key] = value is List ? List<dynamic>.from(value) : <dynamic>[];
        break;
      case 'activeTranslationProviderId':
        _data[key] = value is String ? value.trim() : '';
        break;
      case 'translationSourceLanguage':
        _data[key] = (value is String && value.trim().isNotEmpty)
            ? value.trim()
            : 'en';
        break;
      case 'translationTargetLanguage':
        final nextTarget = (value is String && value.trim().isNotEmpty)
            ? value.trim()
            : defaultTranslationTargetLanguage;
        setTranslationTargetLanguagesAtomically(<String>[
          nextTarget,
        ], notify: false);
        break;
      case 'translationTargetLanguages':
        final nextTargets = value is Iterable
            ? normalizeTranslationTargetLanguages(value)
            : const <String>[];
        setTranslationTargetLanguagesAtomically(
          nextTargets.isNotEmpty
              ? nextTargets
              : defaultTranslationTargetLanguages,
          notify: false,
        );
        break;
      case 'translationTargetLanguagesSyncedPrimary':
        // Internal sync metadata; updated atomically only via the 3-field target group.
        return;
      case 'pendingTranslationCredentialCleanups':
        _data[key] = value is List ? List<dynamic>.from(value) : <dynamic>[];
        break;
      default:
        _data[key] = value;
        break;
    }
    if (diagnosticWatchedKeys.contains(key)) {
      _logDiagnosticChange(key, diagnosticOldValue, _data[key]);
    }
    if (key != "dataVersion") {
      notifyListeners();
      NavConfigNotifier.instance.notifyChange();
    }
  }

  void _removeKey(String key) {
    _data.remove(key);
  }

  @visibleForTesting
  void removeForTesting(String key) => _removeKey(key);

  @visibleForTesting
  void setRawForTesting(String key, dynamic value) {
    _data[key] = value;
  }

  void setEnabledComicSpecificSettings(
    String comicId,
    String sourceKey,
    bool enabled,
  ) {
    setReaderSetting(comicId, sourceKey, "enabled", enabled);
  }

  bool isComicSpecificSettingsEnabled(String? comicId, String? sourceKey) {
    if (comicId == null || sourceKey == null) {
      return false;
    }
    return _data['comicSpecificSettings']["$comicId@$sourceKey"]?["enabled"] ==
        true;
  }

  static bool _hasAnyAutoOcrKeyInScope(Map? scopeMap) =>
      scopeMap != null &&
      (scopeMap.containsKey('ocrAutoRecognizeMode') ||
          scopeMap.containsKey('ocrAutoRecognize'));

  static OcrAutoRecognizeMode _resolveAutoOcrModeFromScopeMap(Map scopeMap) {
    if (scopeMap.containsKey('ocrAutoRecognizeMode')) {
      return OcrAutoRecognizeMode.fromWireName(
        scopeMap['ocrAutoRecognizeMode'],
      );
    }
    if (scopeMap.containsKey('ocrAutoRecognize')) {
      return scopeMap['ocrAutoRecognize'] == true
          ? OcrAutoRecognizeMode.visibleOnly
          : OcrAutoRecognizeMode.off;
    }
    return OcrAutoRecognizeMode.off;
  }

  OcrAutoRecognizeMode _resolveGlobalOcrAutoRecognizeMode() {
    if (_data.containsKey('ocrAutoRecognizeMode')) {
      return OcrAutoRecognizeMode.fromWireName(_data['ocrAutoRecognizeMode']);
    }
    return _safeBool('ocrAutoRecognize')
        ? OcrAutoRecognizeMode.visibleOnly
        : OcrAutoRecognizeMode.off;
  }

  OcrAutoRecognizeMode getDeviceOcrAutoRecognizeMode() {
    if (isDeviceSpecificSettingsEnabled()) {
      final deviceId = _data['deviceId'] as String;
      final deviceMap = _data['deviceSpecificSettings'];
      if (deviceMap is Map) {
        final perDevice = deviceMap[deviceId];
        if (perDevice is Map && _hasAnyAutoOcrKeyInScope(perDevice)) {
          return _resolveAutoOcrModeFromScopeMap(perDevice);
        }
      }
    }
    return _resolveGlobalOcrAutoRecognizeMode();
  }

  OcrAutoRecognizeMode getOcrAutoRecognizeMode({
    String? comicId,
    String? sourceKey,
  }) {
    if (comicId != null &&
        sourceKey != null &&
        isComicSpecificSettingsEnabled(comicId, sourceKey)) {
      final comicSettings = _data['comicSpecificSettings'];
      final perComic = comicSettings is Map
          ? comicSettings["$comicId@$sourceKey"]
          : null;
      if (perComic is Map && _hasAnyAutoOcrKeyInScope(perComic)) {
        return _resolveAutoOcrModeFromScopeMap(perComic);
      }
    }
    return getDeviceOcrAutoRecognizeMode();
  }

  void setOcrAutoRecognizeMode(
    OcrAutoRecognizeMode mode, {
    String? comicId,
    String? sourceKey,
    bool useDeviceSettings = false,
  }) {
    final wire = mode.wireName;
    if (comicId != null &&
        sourceKey != null &&
        isComicSpecificSettingsEnabled(comicId, sourceKey)) {
      setReaderSetting(comicId, sourceKey, 'ocrAutoRecognizeMode', wire);
    } else if (useDeviceSettings || isDeviceSpecificSettingsEnabled()) {
      setDeviceReaderSetting('ocrAutoRecognizeMode', wire);
    } else {
      this['ocrAutoRecognizeMode'] = wire;
    }
  }

  TranslationAutoMode _resolveGlobalTranslationAutoMode() {
    if (_data.containsKey('translationAutoMode')) {
      return TranslationAutoMode.fromWireName(_data['translationAutoMode']);
    }
    return TranslationAutoMode.off;
  }

  TranslationAutoMode getDeviceTranslationAutoMode() {
    if (isDeviceSpecificSettingsEnabled()) {
      final deviceId = _data['deviceId'] as String;
      final deviceMap = _data['deviceSpecificSettings'];
      if (deviceMap is Map) {
        final perDevice = deviceMap[deviceId];
        if (perDevice is Map && perDevice.containsKey('translationAutoMode')) {
          return TranslationAutoMode.fromWireName(
            perDevice['translationAutoMode'],
          );
        }
      }
    }
    return _resolveGlobalTranslationAutoMode();
  }

  TranslationAutoMode getTranslationAutoMode({
    String? comicId,
    String? sourceKey,
  }) {
    if (comicId != null &&
        sourceKey != null &&
        isComicSpecificSettingsEnabled(comicId, sourceKey)) {
      final comicSettings = _data['comicSpecificSettings'];
      final perComic = comicSettings is Map
          ? comicSettings["$comicId@$sourceKey"]
          : null;
      if (perComic is Map && perComic.containsKey('translationAutoMode')) {
        return TranslationAutoMode.fromWireName(
          perComic['translationAutoMode'],
        );
      }
    }
    return getDeviceTranslationAutoMode();
  }

  void setTranslationAutoMode(
    TranslationAutoMode mode, {
    String? comicId,
    String? sourceKey,
    bool useDeviceSettings = false,
  }) {
    final wire = mode.wireName;
    if (comicId != null &&
        sourceKey != null &&
        isComicSpecificSettingsEnabled(comicId, sourceKey)) {
      setReaderSetting(comicId, sourceKey, 'translationAutoMode', wire);
    } else if (useDeviceSettings || isDeviceSpecificSettingsEnabled()) {
      setDeviceReaderSetting('translationAutoMode', wire);
    } else {
      this['translationAutoMode'] = wire;
      notifyListeners();
    }
  }

  /// OCR keys whose value may be null = system default. Tri-state in a
  /// scope map: key absent = inherit, [ocrSystemDefaultSentinel] (or a
  /// legacy explicit null) = system default, anything else = value.
  static const ocrNullableKeys = <String>{
    'ocrMinimumTextHeight',
    'ocrRegionOfInterest',
    'ocrRevision',
    'ocrOrientationOverride',
  };
  static const String ocrSystemDefaultSentinel = 'systemDefault';

  static bool isOcrSystemDefaultValue(dynamic v) =>
      v == null || v == ocrSystemDefaultSentinel;

  Map? _perComicMap(String comicId, String sourceKey) {
    final m = _data['comicSpecificSettings'];
    if (m is Map) {
      final per = m['$comicId@$sourceKey'];
      if (per is Map) return per;
    }
    return null;
  }

  Map? _perDeviceMap() {
    final deviceId = _data['deviceId'];
    final m = _data['deviceSpecificSettings'];
    if (deviceId is String && deviceId.isNotEmpty && m is Map) {
      final per = m[deviceId];
      if (per is Map) return per;
    }
    return null;
  }

  bool hasComicReaderSettingOverride(
    String comicId,
    String sourceKey,
    String key,
  ) => _perComicMap(comicId, sourceKey)?.containsKey(key) ?? false;

  bool hasDeviceReaderSettingOverride(String key) =>
      _perDeviceMap()?.containsKey(key) ?? false;

  /// Raw stored value in the comic scope (sentinel/null preserved).
  dynamic rawComicReaderSetting(String comicId, String sourceKey, String key) =>
      _perComicMap(comicId, sourceKey)?[key];

  dynamic rawDeviceReaderSetting(String key) => _perDeviceMap()?[key];

  /// Restore-inherit: remove the override from one scope.
  void removeComicReaderSetting(String comicId, String sourceKey, String key) {
    _perComicMap(comicId, sourceKey)?.remove(key);
    notifyListeners();
  }

  void removeDeviceReaderSetting(String key) {
    _perDeviceMap()?.remove(key);
    notifyListeners();
  }

  /// Effective value: comic (when enabled) > device (when enabled) > global.
  dynamic getEffectiveReaderSetting(
    String? comicId,
    String? sourceKey,
    String key,
  ) {
    if (comicId != null &&
        sourceKey != null &&
        isComicSpecificSettingsEnabled(comicId, sourceKey)) {
      return getReaderSetting(comicId, sourceKey, key);
    }
    return getDeviceReaderSetting(key);
  }

  dynamic getReaderSetting(String comicId, String sourceKey, String key) {
    if (key == 'ocrAutoRecognizeMode') {
      return getOcrAutoRecognizeMode(
        comicId: comicId,
        sourceKey: sourceKey,
      ).wireName;
    }
    if (key == 'translationAutoMode') {
      return getTranslationAutoMode(
        comicId: comicId,
        sourceKey: sourceKey,
      ).wireName;
    }
    if (isComicSpecificSettingsEnabled(comicId, sourceKey)) {
      final comicSettings = _data['comicSpecificSettings'];
      final perComic = comicSettings is Map
          ? comicSettings["$comicId@$sourceKey"]
          : null;
      if (ocrNullableKeys.contains(key)) {
        if (perComic is Map && perComic.containsKey(key)) {
          final v = perComic[key];
          return isOcrSystemDefaultValue(v) ? null : v;
        }
        return getDeviceReaderSetting(key);
      }
      if (_ocrSafeBoolKeys.contains(key)) {
        if (perComic is Map && perComic.containsKey(key)) {
          final comicValue = perComic[key];
          return comicValue is bool ? comicValue : false;
        }
        return getDeviceReaderSetting(key);
      }
      var comicValue = perComic?[key];
      if (comicValue != null) {
        return comicValue;
      }
    }
    return getDeviceReaderSetting(key);
  }

  void setReaderSetting(
    String comicId,
    String sourceKey,
    String key,
    dynamic value,
  ) {
    (_data['comicSpecificSettings'] as Map<String, dynamic>).putIfAbsent(
      "$comicId@$sourceKey",
      () => <String, dynamic>{},
    )[key] = value;
    notifyListeners();
  }

  void resetComicReaderSettings(String key) {
    (_data['comicSpecificSettings'] as Map).remove(key);
    notifyListeners();
  }

  static const pageFilterKeys = <String>{
    'skipFrontPages',
    'skipEndPages',
    'hideFilteredInMultiPage',
    'doublePageFilter',
    'multiPageFilter',
    'combinationFilterMode',
  };

  /// Clear comic-specific reader settings but keep Page Filter, which is
  /// always per-comic and independent of the specific-settings toggle.
  void clearComicReaderSettingsPreservingPageFilter(String key) {
    final all = _data['comicSpecificSettings'];
    if (all is Map) {
      final per = all[key];
      if (per is Map) {
        per.removeWhere((k, _) => !pageFilterKeys.contains(k));
        if (per.isEmpty) all.remove(key);
      }
    }
    notifyListeners();
  }

  /// Clear only Page Filter for one comic (works while specific
  /// settings are disabled; other comic settings are untouched).
  void clearComicPageFilter(String comicId, String sourceKey) {
    final key = '$comicId@$sourceKey';
    final all = _data['comicSpecificSettings'];
    if (all is Map) {
      final per = all[key];
      if (per is Map) {
        for (final k in pageFilterKeys) {
          per.remove(k);
        }
        if (per.isEmpty) all.remove(key);
      }
    }
    notifyListeners();
  }

  bool hasComicPageFilter(String comicId, String sourceKey) {
    final per = _perComicMap(comicId, sourceKey);
    return per != null && pageFilterKeys.any(per.containsKey);
  }

  bool hasAnyComicReaderSettings(String comicId, String sourceKey) {
    final per = _perComicMap(comicId, sourceKey);
    return per != null &&
        per.keys.any((k) => k != 'enabled' && !pageFilterKeys.contains(k));
  }

  bool hasAnyDeviceReaderSettings() {
    final per = _perDeviceMap();
    return per != null && per.keys.any((k) => k != 'enabled');
  }

  int getSkipFrontPages(String comicId, String sourceKey) {
    final key = "$comicId@$sourceKey";
    try {
      final val = _data['comicSpecificSettings']?[key]?['skipFrontPages'];
      if (val is int) return val < 0 ? 0 : val;
      if (val is num) return val.toInt() < 0 ? 0 : val.toInt();
      return 0;
    } catch (e) {
      Log.error("PageFilter", "Failed to get skipFrontPages for $key", e);
      return 0;
    }
  }

  int getSkipEndPages(String comicId, String sourceKey) {
    final key = "$comicId@$sourceKey";
    try {
      final val = _data['comicSpecificSettings']?[key]?['skipEndPages'];
      if (val is int) return val < 0 ? 0 : val;
      if (val is num) return val.toInt() < 0 ? 0 : val.toInt();
      return 0;
    } catch (e) {
      Log.error("PageFilter", "Failed to get skipEndPages for $key", e);
      return 0;
    }
  }

  bool getHideFilteredInMultiPage(String comicId, String sourceKey) {
    final key = "$comicId@$sourceKey";
    try {
      final map = _data['comicSpecificSettings']?[key];
      if (map is Map) {
        if (map.containsKey('hideFilteredInMultiPage')) {
          return map['hideFilteredInMultiPage'] == true;
        }
        if (map.containsKey('doublePageFilter') ||
            map.containsKey('multiPageFilter')) {
          return map['doublePageFilter'] == true ||
              map['multiPageFilter'] == true;
        }
      }
      return false;
    } catch (e) {
      Log.error(
        "PageFilter",
        "Failed to get hideFilteredInMultiPage for $key",
        e,
      );
      return false;
    }
  }

  bool getDoublePageFilter(String comicId, String sourceKey) =>
      getHideFilteredInMultiPage(comicId, sourceKey);

  bool getMultiPageFilter(String comicId, String sourceKey) =>
      getHideFilteredInMultiPage(comicId, sourceKey);

  String getCombinationFilterMode(String comicId, String sourceKey) {
    final key = "$comicId@$sourceKey";
    try {
      final val =
          _data['comicSpecificSettings']?[key]?['combinationFilterMode'];
      if (val == 'loose') return 'loose';
      return 'strict';
    } catch (e) {
      Log.error(
        "PageFilter",
        "Failed to get combinationFilterMode for $key",
        e,
      );
      return 'strict';
    }
  }

  Future<void> setSkipFrontPages(
    String comicId,
    String sourceKey,
    int value,
  ) async {
    await saveComicFilterConfig(
      comicId: comicId,
      sourceKey: sourceKey,
      skipFront: value,
      skipEnd: getSkipEndPages(comicId, sourceKey),
      hideFilteredInMultiPage: getHideFilteredInMultiPage(comicId, sourceKey),
      combinationFilterMode: getCombinationFilterMode(comicId, sourceKey),
    );
  }

  Future<void> setSkipEndPages(
    String comicId,
    String sourceKey,
    int value,
  ) async {
    await saveComicFilterConfig(
      comicId: comicId,
      sourceKey: sourceKey,
      skipFront: getSkipFrontPages(comicId, sourceKey),
      skipEnd: value,
      hideFilteredInMultiPage: getHideFilteredInMultiPage(comicId, sourceKey),
      combinationFilterMode: getCombinationFilterMode(comicId, sourceKey),
    );
  }

  Future<void> setHideFilteredInMultiPage(
    String comicId,
    String sourceKey,
    bool value,
  ) async {
    await saveComicFilterConfig(
      comicId: comicId,
      sourceKey: sourceKey,
      skipFront: getSkipFrontPages(comicId, sourceKey),
      skipEnd: getSkipEndPages(comicId, sourceKey),
      hideFilteredInMultiPage: value,
      combinationFilterMode: getCombinationFilterMode(comicId, sourceKey),
    );
  }

  Future<bool> saveComicFilterConfig({
    required String comicId,
    required String sourceKey,
    required int skipFront,
    required int skipEnd,
    bool? hideFilteredInMultiPage,
    bool? doublePageFilter,
    bool? multiPageFilter,
    required String combinationFilterMode,
    Future<void> Function()? saveCallback,
  }) async {
    final key = "$comicId@$sourceKey";
    final safeFront = skipFront < 0 ? 0 : skipFront;
    final safeEnd = skipEnd < 0 ? 0 : skipEnd;
    final safeMode = combinationFilterMode == 'loose' ? 'loose' : 'strict';
    final effectiveMulti =
        hideFilteredInMultiPage ??
        (doublePageFilter == true || multiPageFilter == true);

    final comicSettings =
        (_data['comicSpecificSettings'] as Map<String, dynamic>);
    final oldMap = comicSettings[key];
    final Map<String, dynamic>? snapshot = oldMap is Map
        ? Map<String, dynamic>.from(oldMap)
        : null;

    final target = comicSettings.putIfAbsent(key, () => <String, dynamic>{});
    target['skipFrontPages'] = safeFront;
    target['skipEndPages'] = safeEnd;
    target['hideFilteredInMultiPage'] = effectiveMulti;
    target['combinationFilterMode'] = safeMode;
    target.remove('doublePageFilter');
    target.remove('multiPageFilter');

    try {
      if (saveCallback != null) {
        await saveCallback();
      } else {
        if (!App.isInitialized || App.dataPath.isEmpty) {
          throw StateError("Appdata storage is not initialized");
        }
        await appdata.saveData();
      }
      notifyListeners();
      return true;
    } catch (e) {
      Log.error("PageFilter", "Failed to save comic filter config for $key", e);
      if (snapshot != null) {
        comicSettings[key] = snapshot;
      } else {
        comicSettings.remove(key);
      }
      return false;
    }
  }

  void setEnabledDeviceSpecificSettings(bool enabled) {
    setDeviceReaderSetting("enabled", enabled);
  }

  bool isDeviceSpecificSettingsEnabled() {
    var deviceId = _data['deviceId'] as String;
    if (deviceId.isEmpty) {
      return false;
    }
    return _data['deviceSpecificSettings'][deviceId]?["enabled"] == true;
  }

  dynamic getDeviceReaderSetting(String key) {
    if (key == 'ocrAutoRecognizeMode') {
      return getDeviceOcrAutoRecognizeMode().wireName;
    }
    if (key == 'translationAutoMode') {
      return getDeviceTranslationAutoMode().wireName;
    }
    if (ocrNullableKeys.contains(key)) {
      if (isDeviceSpecificSettingsEnabled()) {
        final perDevice = _perDeviceMap();
        if (perDevice != null && perDevice.containsKey(key)) {
          final v = perDevice[key];
          return isOcrSystemDefaultValue(v) ? null : v;
        }
      }
      final g = _data[key];
      return isOcrSystemDefaultValue(g) ? null : g;
    }
    if (_ocrSafeBoolKeys.contains(key)) {
      if (isDeviceSpecificSettingsEnabled()) {
        final deviceId = _data['deviceId'] as String;
        final deviceMap = _data['deviceSpecificSettings'];
        if (deviceMap is Map) {
          final perDevice = deviceMap[deviceId];
          if (perDevice is Map && perDevice.containsKey(key)) {
            final deviceValue = perDevice[key];
            return deviceValue is bool ? deviceValue : false;
          }
        }
      }
      return _safeBool(key);
    }
    if (!isDeviceSpecificSettingsEnabled()) {
      return _data[key];
    }
    var deviceId = _data['deviceId'] as String;
    return _data['deviceSpecificSettings'][deviceId]?[key] ?? _data[key];
  }

  void setDeviceReaderSetting(String key, dynamic value) {
    var deviceId = _getOrCreateDeviceId();
    (_data['deviceSpecificSettings'] as Map<String, dynamic>).putIfAbsent(
      deviceId,
      () => <String, dynamic>{},
    )[key] = value;
    notifyListeners();
  }

  /// Resolves the device-level processing capability tier.
  /// Platform check can be injected via [isDesktopOverride] for unit testing.
  /// Raw stored tier wire value ('auto' when unset/auto).
  String get processingCapabilityTierWire {
    final raw = getDeviceReaderSetting('processingCapabilityTier');
    return raw is String && raw.isNotEmpty ? raw : 'auto';
  }

  bool get isProcessingCapabilityTierAuto =>
      processingCapabilityTierWire == 'auto';

  AlgorithmCostTier getProcessingCapabilityTier({bool? isDesktopOverride}) {
    final raw = getDeviceReaderSetting('processingCapabilityTier');
    if (raw is String && raw.isNotEmpty && raw != 'auto') {
      final parsed = AlgorithmCostTier.fromWireName(
        raw,
        fallback: defaultCapabilityTierForPlatform(
          isDesktop: isDesktopOverride ?? App.isDesktop,
        ),
      );
      return parsed == AlgorithmCostTier.heavy
          ? AlgorithmCostTier.fine
          : parsed;
    }
    return defaultCapabilityTierForPlatform(
      isDesktop: isDesktopOverride ?? App.isDesktop,
    );
  }

  /// Updates the device-level processing capability tier (`null` resets to auto).
  void setProcessingCapabilityTier(AlgorithmCostTier? tier) {
    final normalized = tier == AlgorithmCostTier.heavy
        ? AlgorithmCostTier.fine
        : tier;
    final wire = normalized?.wireName ?? 'auto';
    if (isDeviceSpecificSettingsEnabled()) {
      setDeviceReaderSetting('processingCapabilityTier', wire);
    } else {
      _data['processingCapabilityTier'] = wire;
      notifyListeners();
    }
  }

  void resetDeviceReaderSettings() {
    var deviceId = _data['deviceId'] as String;
    if (deviceId.isEmpty) {
      return;
    }
    (_data['deviceSpecificSettings'] as Map).remove(deviceId);
    notifyListeners();
  }

  String _getOrCreateDeviceId() {
    var deviceId = _data['deviceId'] as String;
    if (deviceId.isNotEmpty) {
      return deviceId;
    }
    var id = const Uuid().v4();
    _data['deviceId'] = id;
    return id;
  }

  @override
  String toString() {
    return _data.toString();
  }
}

bool isPhysicalImageFilteredBySettings(
  int total,
  int skipFront,
  int skipEnd,
  int absIndex,
) {
  if (total <= 0 || absIndex < 1 || absIndex > total) return false;
  final f = skipFront < 0 ? 0 : skipFront;
  final e = skipEnd < 0 ? 0 : skipEnd;
  if (f == 0 && e == 0) return false;
  if (f + e >= total) return true;
  return absIndex <= f || absIndex > total - e;
}

const defaultCustomImageProcessing = '''
/**
 * Process an image
 * @param image {ArrayBuffer} - The image to process
 * @param cid {string} - The comic ID
 * @param eid {string} - The episode ID
 * @param page {number} - The page number
 * @param sourceKey {string} - The source key
 * @returns {Promise<ArrayBuffer> | {image: Promise<ArrayBuffer>, onCancel: () => void}} - The processed image
 */
async function processImage(image, cid, eid, page, sourceKey) {
    let futureImage = new Promise((resolve, reject) => {
        resolve(image);
    });
    return futureImage;
}
''';
