import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/atomic_file_store.dart';
import 'package:venera/foundation/desktop_manager.dart';
import 'package:venera/foundation/desktop_state_record.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_system.dart';

enum DesktopLaunchRecoverySource {
  none,
  currentSession,
  lastSessionFallback,
  migratedLegacySession,
  blankDefault,
}

enum DesktopLaunchIssueType {
  none,
  currentCorruptQuarantined,
  currentMissingFallbackUsed,
  currentUnsupportedVersionProtected,
  partialEntriesSkipped,
  legacyMigrationFailed,
  lastSessionCorrupt,
}

class DesktopSkippedEntryDetail {
  const DesktopSkippedEntryDetail({
    required this.desktopId,
    this.paneName,
    this.tabId,
    required this.reason,
  });

  final String desktopId;
  final String? paneName;
  final String? tabId;
  final String reason;
}

class DesktopLaunchRecoveryNotice {
  const DesktopLaunchRecoveryNotice({
    required this.source,
    this.issues = const [],
    this.quarantinedPath,
    this.isCurrentSessionWriteProtected = false,
    this.unsupportedSchemaVersion,
    this.skippedDetails = const [],
    this.errorMessage,
  });

  final DesktopLaunchRecoverySource source;
  final List<DesktopLaunchIssueType> issues;
  final String? quarantinedPath;
  final bool isCurrentSessionWriteProtected;
  final int? unsupportedSchemaVersion;
  final List<DesktopSkippedEntryDetail> skippedDetails;
  final String? errorMessage;

  bool get hasWarning =>
      issues.any((i) => i != DesktopLaunchIssueType.none) ||
      skippedDetails.isNotEmpty ||
      isCurrentSessionWriteProtected;
}

class DesktopWorkspaceRestoreResult {
  const DesktopWorkspaceRestoreResult({
    required this.success,
    this.error,
    this.skippedDetails = const [],
  });

  final bool success;
  final Object? error;
  final List<DesktopSkippedEntryDetail> skippedDetails;
}

enum WorkspaceParseStatus {
  valid,
  corrupt,
  unsupportedHigherVersion,
}

class ParsedWorkspaceSession {
  const ParsedWorkspaceSession({
    required this.status,
    this.session,
    this.skippedDetails = const [],
    this.unsupportedVersion,
    this.errorDetail,
  });

  final WorkspaceParseStatus status;
  final DesktopWorkspaceSession? session;
  final List<DesktopSkippedEntryDetail> skippedDetails;
  final int? unsupportedVersion;
  final String? errorDetail;
}

/// Outer multi-desktop workspace session envelope persisted under
/// `${App.dataPath}/desktop_sessions/`.
class DesktopWorkspaceSession {
  static const int currentSchemaVersion = 1;

  DesktopWorkspaceSession({
    this.schemaVersion = currentSchemaVersion,
    int? updatedAt,
    required this.activeDesktopId,
    required this.desktops,
  }) : updatedAt = updatedAt ?? DateTime.now().millisecondsSinceEpoch;

  final int schemaVersion;
  final int updatedAt;
  final String activeDesktopId;
  final List<DesktopStateRecord> desktops;

  bool hasEffectiveWorkspace({double? defaultSplitRatio}) {
    if (desktops.isEmpty) return false;
    if (desktops.length > 1) return true;
    final refRatio = defaultSplitRatio ?? DesktopInstance.defaultSplitRatio;
    for (final d in desktops) {
      if (d.leftPane.tabs.isNotEmpty || d.rightPane.tabs.isNotEmpty) {
        return true;
      }
      if ((d.splitRatio - refRatio).abs() > 0.001) {
        return true;
      }
      if (d.name.trim() != 'Desktop 1') {
        return true;
      }
      if (d.navIndex != 0) {
        return true;
      }
    }
    return false;
  }

  /// Copy with [groupId] cleared from every entry (delete compensation).
  DesktopWorkspaceSession withoutGroup(String groupId) {
    return DesktopWorkspaceSession(
      schemaVersion: schemaVersion,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      activeDesktopId: activeDesktopId,
      desktops: desktops
          .map(
            (d) => DesktopStateRecord(
              desktopId: d.desktopId,
              name: d.name,
              splitRatio: d.splitRatio,
              navIndex: d.navIndex,
              leftPane: d.leftPane.withoutGroup(groupId),
              rightPane: d.rightPane.withoutGroup(groupId),
            ),
          )
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    'updatedAt': updatedAt,
    'activeDesktopId': activeDesktopId,
    'desktops': desktops.map((d) => d.toJson()).toList(),
  };

  static DesktopWorkspaceSession captureFromManager(
    DesktopManager manager, {
    bool captureMountedSnapshots = true,
  }) {
    final records = manager.desktops
        .map(
          (d) => d.toStateRecord(
            captureMountedSnapshots: captureMountedSnapshots,
          ),
        )
        .toList();
    return DesktopWorkspaceSession(
      schemaVersion: currentSchemaVersion,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      activeDesktopId: manager.activeDesktopId,
      desktops: records,
    );
  }

  static ParsedWorkspaceSession parseTolerant(
    String rawContent, {
    double? defaultSplitRatio,
  }) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(rawContent);
    } catch (e) {
      return ParsedWorkspaceSession(
        status: WorkspaceParseStatus.corrupt,
        errorDetail: 'Invalid JSON: $e',
      );
    }

    if (decoded is! Map) {
      return const ParsedWorkspaceSession(
        status: WorkspaceParseStatus.corrupt,
        errorDetail: 'Top-level JSON must be an object',
      );
    }

    final map = Map<String, dynamic>.from(decoded);
    final rawVersion = map['schemaVersion'];
    if (rawVersion is int && rawVersion > currentSchemaVersion) {
      return ParsedWorkspaceSession(
        status: WorkspaceParseStatus.unsupportedHigherVersion,
        unsupportedVersion: rawVersion,
        errorDetail: 'Unsupported higher schemaVersion: $rawVersion',
      );
    }
    if (rawVersion is num &&
        rawVersion.isFinite &&
        rawVersion.toInt() > currentSchemaVersion &&
        rawVersion.toInt().toDouble() == rawVersion.toDouble()) {
      return ParsedWorkspaceSession(
        status: WorkspaceParseStatus.unsupportedHigherVersion,
        unsupportedVersion: rawVersion.toInt(),
        errorDetail: 'Unsupported higher schemaVersion: $rawVersion',
      );
    }
    if (rawVersion is! int || rawVersion != currentSchemaVersion) {
      return ParsedWorkspaceSession(
        status: WorkspaceParseStatus.corrupt,
        errorDetail: 'Invalid or unsupported schemaVersion: $rawVersion',
      );
    }

    final rawDesktops = map['desktops'];
    if (rawDesktops is! List) {
      return const ParsedWorkspaceSession(
        status: WorkspaceParseStatus.corrupt,
        errorDetail: 'Missing or non-list desktops field',
      );
    }

    final refRatio = defaultSplitRatio ?? DesktopInstance.defaultSplitRatio;
    final parsedDesktops = <DesktopStateRecord>[];
    final skippedDetails = <DesktopSkippedEntryDetail>[];
    final seenDesktopIds = <String>{};

    for (var i = 0; i < rawDesktops.length; i++) {
      final rawDesktop = rawDesktops[i];
      final record = _tryParseDesktopTolerant(
        rawDesktop,
        fallbackIndex: i,
        defaultSplitRatio: refRatio,
        seenDesktopIds: seenDesktopIds,
        skippedDetails: skippedDetails,
      );
      if (record != null) {
        seenDesktopIds.add(record.desktopId);
        parsedDesktops.add(record);
      }
    }

    if (rawDesktops.isNotEmpty && parsedDesktops.isEmpty) {
      return ParsedWorkspaceSession(
        status: WorkspaceParseStatus.corrupt,
        skippedDetails: skippedDetails,
        errorDetail: 'All desktop records in session were corrupt',
      );
    }

    final rawActiveId = map['activeDesktopId'];
    String resolvedActiveId = '';
    if (parsedDesktops.isNotEmpty) {
      if (rawActiveId is String &&
          parsedDesktops.any((d) => d.desktopId == rawActiveId)) {
        resolvedActiveId = rawActiveId;
      } else {
        if (rawActiveId is String && rawActiveId.isNotEmpty) {
          skippedDetails.add(
            DesktopSkippedEntryDetail(
              desktopId: rawActiveId,
              reason:
                  'activeDesktopId pointed to missing/skipped desktop; fell back to ${parsedDesktops.first.desktopId}',
            ),
          );
        }
        resolvedActiveId = parsedDesktops.first.desktopId;
      }
    }

    final rawUpdatedAt = map['updatedAt'];
    final updatedAt = (rawUpdatedAt is num && rawUpdatedAt.isFinite)
        ? rawUpdatedAt.toInt()
        : DateTime.now().millisecondsSinceEpoch;

    return ParsedWorkspaceSession(
      status: WorkspaceParseStatus.valid,
      session: DesktopWorkspaceSession(
        schemaVersion: currentSchemaVersion,
        updatedAt: updatedAt,
        activeDesktopId: resolvedActiveId,
        desktops: parsedDesktops,
      ),
      skippedDetails: skippedDetails,
    );
  }

  static DesktopStateRecord? _tryParseDesktopTolerant(
    dynamic raw, {
    required int fallbackIndex,
    required double defaultSplitRatio,
    required Set<String> seenDesktopIds,
    required List<DesktopSkippedEntryDetail> skippedDetails,
  }) {
    if (raw is! Map) {
      skippedDetails.add(
        DesktopSkippedEntryDetail(
          desktopId: 'index_$fallbackIndex',
          reason: 'Desktop entry is not a JSON object',
        ),
      );
      return null;
    }

    final map = Map<String, dynamic>.from(raw);
    final rawId = map['desktopId'];
    if (rawId is! String || rawId.trim().isEmpty) {
      skippedDetails.add(
        DesktopSkippedEntryDetail(
          desktopId: 'index_$fallbackIndex',
          reason: 'Desktop entry missing valid desktopId',
        ),
      );
      return null;
    }
    final desktopId = rawId.trim();
    if (seenDesktopIds.contains(desktopId)) {
      skippedDetails.add(
        DesktopSkippedEntryDetail(
          desktopId: desktopId,
          reason: 'Duplicate desktopId skipped',
        ),
      );
      return null;
    }

    final rawName = map['name'];
    final name = (rawName is String && rawName.trim().isNotEmpty)
        ? rawName.trim()
        : 'Desktop ${fallbackIndex + 1}';

    final rawRatio = map['splitRatio'];
    final splitRatio = (rawRatio is num && rawRatio.isFinite)
        ? rawRatio.toDouble().clamp(0.01, 0.99)
        : defaultSplitRatio.clamp(0.01, 0.99);

    final rawNavIndex = map['navIndex'];
    final int navIndex;
    if (rawNavIndex is num && rawNavIndex.isFinite) {
      final candidate = rawNavIndex.toInt();
      navIndex = candidate >= 0 ? candidate : 0;
    } else {
      navIndex = 0;
    }

    final leftPane = _parsePaneTolerant(
      map['leftPane'],
      defaultPaneName: 'left',
      desktopId: desktopId,
      skippedDetails: skippedDetails,
    );
    final rightPane = _parsePaneTolerant(
      map['rightPane'],
      defaultPaneName: 'right',
      desktopId: desktopId,
      skippedDetails: skippedDetails,
    );

    return DesktopStateRecord(
      desktopId: desktopId,
      name: name,
      splitRatio: splitRatio,
      navIndex: navIndex,
      leftPane: leftPane,
      rightPane: rightPane,
    );
  }

  static TabPaneSessionData _parsePaneTolerant(
    dynamic rawPane, {
    required String defaultPaneName,
    required String desktopId,
    required List<DesktopSkippedEntryDetail> skippedDetails,
  }) {
    if (rawPane == null) {
      return TabPaneSessionData(
        paneName: defaultPaneName,
        activeIndex: 0,
        isHomeActive: defaultPaneName == 'left',
        tabs: const [],
      );
    }
    if (rawPane is! Map) {
      skippedDetails.add(
        DesktopSkippedEntryDetail(
          desktopId: desktopId,
          paneName: defaultPaneName,
          reason: 'Pane $defaultPaneName is not a JSON object',
        ),
      );
      return TabPaneSessionData(
        paneName: defaultPaneName,
        activeIndex: 0,
        isHomeActive: defaultPaneName == 'left',
        tabs: const [],
      );
    }

    final paneMap = Map<String, dynamic>.from(rawPane);
    final rawPaneName = paneMap['paneName'];
    final paneName = (rawPaneName is String && rawPaneName.trim().isNotEmpty)
        ? rawPaneName
        : defaultPaneName;

    final rawActiveIndex = paneMap['activeIndex'];
    final activeIndex = (rawActiveIndex is num && rawActiveIndex.isFinite)
        ? rawActiveIndex.toInt()
        : 0;

    final rawActiveTabId = paneMap['activeTabId'];
    final activeTabId = rawActiveTabId is String ? rawActiveTabId : null;

    final rawIsHomeActive = paneMap['isHomeActive'];
    final isHomeActive = rawIsHomeActive is bool
        ? rawIsHomeActive
        : (defaultPaneName == 'left');

    final parsedTabs = <TabSessionEntry>[];
    final rawTabs = paneMap['tabs'];
    if (rawTabs is List) {
      for (var i = 0; i < rawTabs.length; i++) {
        final item = rawTabs[i];
        if (item is! Map) {
          skippedDetails.add(
            DesktopSkippedEntryDetail(
              desktopId: desktopId,
              paneName: defaultPaneName,
              reason: 'Tab entry at index $i is not a JSON object',
            ),
          );
          continue;
        }
        String? candidateId;
        try {
          final itemMap = Map<String, dynamic>.from(item);
          if (itemMap['id'] is String) {
            candidateId = itemMap['id'] as String;
          }
          final entry = TabSessionEntry.fromJson(itemMap);
          if (entry.id.trim().isEmpty || entry.intent.type.trim().isEmpty) {
            throw const FormatException('Empty tab id or intent type');
          }
          parsedTabs.add(entry);
        } catch (e) {
          skippedDetails.add(
            DesktopSkippedEntryDetail(
              desktopId: desktopId,
              paneName: defaultPaneName,
              tabId: candidateId,
              reason: 'Skipped corrupt tab entry: $e',
            ),
          );
        }
      }
    } else if (rawTabs != null) {
      skippedDetails.add(
        DesktopSkippedEntryDetail(
          desktopId: desktopId,
          paneName: defaultPaneName,
          reason: 'Pane $defaultPaneName tabs field is not a List',
        ),
      );
    }

    return TabPaneSessionData(
      paneName: paneName,
      activeIndex: activeIndex,
      activeTabId: activeTabId,
      isHomeActive: isHomeActive,
      tabs: parsedTabs,
    );
  }
}

/// Atomic file store for multi-desktop workspace sessions under
/// `${App.dataPath}/desktop_sessions/`.
class DesktopSessionStore {
  static const String subDirName = 'desktop_sessions';
  static const String currentSessionFileName = 'current_session.json';
  static const String lastSessionFileName = 'last_session.json';

  DesktopSessionStore({Directory? directory})
    : _overrideDirectory = directory;

  final Directory? _overrideDirectory;
  final SerialMutationQueue _queue = SerialMutationQueue();

  @visibleForTesting
  Future<void> Function(File targetFile, File tmpFile, String content)?
      testBeforeWriteTmpHook;

  @visibleForTesting
  Future<void> Function(File targetFile, File tmpFile)? testBeforeRenameHook;

  @visibleForTesting
  bool testForceWriteFailure = false;

  @visibleForTesting
  bool testForceCurrentWriteFailure = false;

  @visibleForTesting
  bool testForceLastWriteFailure = false;

  Directory get directory {
    if (_overrideDirectory != null) {
      return _overrideDirectory;
    }
    if (App.dataPath.isEmpty) {
      throw StateError('App.dataPath is empty');
    }
    return Directory('${App.dataPath}/$subDirName');
  }

  File get currentSessionFile =>
      File('${directory.path}/$currentSessionFileName');
  File get lastSessionFile => File('${directory.path}/$lastSessionFileName');

  Future<bool> hasAnySessionOrQuarantineFiles() {
    return _queue.run(() async {
      final dir = directory;
      if (!await dir.exists()) {
        return false;
      }
      if (await currentSessionFile.exists() || await lastSessionFile.exists()) {
        return true;
      }
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          final name = entity.uri.pathSegments.isNotEmpty
              ? entity.uri.pathSegments.last
              : entity.path.split(Platform.pathSeparator).last;
          if (name.contains('.corrupt_') && name.endsWith('.json')) {
            return true;
          }
        }
      }
      return false;
    });
  }

  Future<ParsedWorkspaceSession?> readCurrentSession() {
    return _queue.run(() => _readSessionFile(currentSessionFile));
  }

  Future<ParsedWorkspaceSession?> readLastSession() {
    return _queue.run(() => _readSessionFile(lastSessionFile));
  }

  Future<ParsedWorkspaceSession?> _readSessionFile(File file) async {
    if (!await file.exists()) {
      return null;
    }
    try {
      final content = await file.readAsString();
      return DesktopWorkspaceSession.parseTolerant(content);
    } catch (e) {
      return ParsedWorkspaceSession(
        status: WorkspaceParseStatus.corrupt,
        errorDetail: 'Failed to read ${file.path}: $e',
      );
    }
  }

  Future<void> writeCurrentSession(DesktopWorkspaceSession session) {
    return _queue.run(() async {
      if (testForceWriteFailure || testForceCurrentWriteFailure) {
        throw const FileSystemException('Simulated current_session write error');
      }
      final dir = directory;
      final content = jsonEncode(session.toJson());
      await AtomicFileStore.atomicWriteFile(
        dir,
        currentSessionFile,
        content,
        testBeforeWriteTmpHook: testBeforeWriteTmpHook,
        testBeforeRenameHook: testBeforeRenameHook,
      );
    });
  }

  Future<void> writeLastSession(DesktopWorkspaceSession session) {
    return _queue.run(() async {
      if (testForceWriteFailure || testForceLastWriteFailure) {
        throw const FileSystemException('Simulated last_session write error');
      }
      final dir = directory;
      final content = jsonEncode(session.toJson());
      await AtomicFileStore.atomicWriteFile(
        dir,
        lastSessionFile,
        content,
        testBeforeWriteTmpHook: testBeforeWriteTmpHook,
        testBeforeRenameHook: testBeforeRenameHook,
      );
    });
  }

  Future<String?> quarantineCorruptCurrentSession() {
    return _queue.run(() async {
      final src = currentSessionFile;
      if (!await src.exists()) {
        return null;
      }
      var stamp = DateTime.now().microsecondsSinceEpoch;
      var dest = File('${directory.path}/current_session.corrupt_$stamp.json');
      while (await dest.exists()) {
        stamp++;
        dest = File('${directory.path}/current_session.corrupt_$stamp.json');
      }
      await AtomicFileStore.atomicRenameFile(src, dest);
      return dest.path;
    });
  }
}

/// Coordinates multi-desktop atomic persistence, 3-level debouncing,
/// legacy `appdata` read-only migration, and pre-runApp launch recovery.
class DesktopSessionManager with ChangeNotifier {
  DesktopSessionManager._() {
    _bindHooks();
  }

  static final DesktopSessionManager instance = DesktopSessionManager._();

  static const Duration topologyDebounceDuration = Duration(milliseconds: 200);
  static const Duration cacheDebounceDuration = Duration(milliseconds: 300);
  static const Duration progressDebounceDuration = Duration(milliseconds: 1500);

  DesktopSessionStore _store = DesktopSessionStore();
  DesktopSessionStore get store => _store;

  bool _isMultiDesktopSessionActive = false;
  bool get isMultiDesktopSessionActive => _isMultiDesktopSessionActive;

  bool hasHandledLaunch = false;
  bool hasAttemptedLaunch = false;
  bool get hasTakenOverLaunch =>
      hasHandledLaunch || hasAttemptedLaunch || _isMultiDesktopSessionActive;
  bool _isHandlingLaunch = false;
  bool get isHandlingLaunch => _isHandlingLaunch;

  bool isWritingProtected = true;
  bool isCurrentSessionWriteProtected = false;
  bool _isRestoring = false;
  bool _hasBusinessActivity = false;
  int completedSaveCount = 0;

  bool _hasRestorableLastWorkspaceSession = false;
  bool get hasRestorableLastWorkspaceSession =>
      _hasRestorableLastWorkspaceSession;

  DesktopLaunchRecoveryNotice? _pendingLaunchRecoveryNotice;
  DesktopLaunchRecoveryNotice? get pendingLaunchRecoveryNotice =>
      _pendingLaunchRecoveryNotice;

  Timer? _topologyTimer;
  Timer? _cacheTimer;
  Timer? _progressTimer;

  int _saveSequence = 0;
  Future<void>? _saveQueue;

  void _bindHooks() {
    DesktopManager.instance.onWorkspaceTopologyChanged = (desktopId) {
      notifyTopologyChanged(desktopId: desktopId);
    };
    TabSessionManager.isMultiDesktopSessionActiveProvider =
        () => _isMultiDesktopSessionActive;
    TabSessionManager.onMultiDesktopTopologyChanged = (ctrl) {
      notifyControllerTopologyChanged(ctrl);
    };
    TabSessionManager.onMultiDesktopProgressChanged = (tab) {
      notifyTabProgressChanged(tab);
    };
    TabSessionManager.onMultiDesktopCacheUpdated = (tab) {
      notifyTabCacheUpdated(tab);
    };
    TabSessionManager.onMultiDesktopFlushSave = () => flushSave();
    TabSessionManager.allControllersProvider = () => [
      for (final d in DesktopManager.instance.desktops) ...[
        d.leftController,
        d.rightController,
      ],
    ];
    TabSessionManager.onGroupDeletedDesktopCompensation =
        (groupId) => compensateGroupDeletion(groupId);
  }

  @visibleForTesting
  void setStoreForTest(DesktopSessionStore? store) {
    _store = store ?? DesktopSessionStore();
  }

  @visibleForTesting
  void activateForTest({
    DesktopSessionStore? store,
    bool isWritingProtected = false,
    bool hasHandledLaunch = true,
    bool hasBusinessActivity = false,
    bool isCurrentSessionWriteProtected = false,
  }) {
    _bindHooks();
    if (store != null) {
      _store = store;
    }
    _topologyTimer?.cancel();
    _topologyTimer = null;
    _cacheTimer?.cancel();
    _cacheTimer = null;
    _progressTimer?.cancel();
    _progressTimer = null;
    _isMultiDesktopSessionActive = true;
    this.hasHandledLaunch = hasHandledLaunch;
    hasAttemptedLaunch = hasHandledLaunch;
    _isHandlingLaunch = false;
    this.isWritingProtected = isWritingProtected;
    this.isCurrentSessionWriteProtected = isCurrentSessionWriteProtected;
    _isRestoring = false;
    _hasBusinessActivity = hasBusinessActivity;
  }

  @visibleForTesting
  void resetForTest({
    bool isMultiDesktopSessionActive = false,
    bool isWritingProtected = true,
    bool isCurrentSessionWriteProtected = false,
    bool hasHandledLaunch = false,
    bool? hasAttemptedLaunch,
    bool hasBusinessActivity = false,
    DesktopSessionStore? store,
  }) {
    _bindHooks();
    _topologyTimer?.cancel();
    _topologyTimer = null;
    _cacheTimer?.cancel();
    _cacheTimer = null;
    _progressTimer?.cancel();
    _progressTimer = null;
    if (store != null) {
      _store = store;
    } else {
      _store = DesktopSessionStore();
    }
    _isMultiDesktopSessionActive = isMultiDesktopSessionActive;
    this.hasHandledLaunch = hasHandledLaunch;
    this.hasAttemptedLaunch = hasAttemptedLaunch ?? hasHandledLaunch;
    _isHandlingLaunch = false;
    this.isWritingProtected = isWritingProtected;
    this.isCurrentSessionWriteProtected = isCurrentSessionWriteProtected;
    _isRestoring = false;
    _hasBusinessActivity = hasBusinessActivity;
    completedSaveCount = 0;
    _hasRestorableLastWorkspaceSession = false;
    _pendingLaunchRecoveryNotice = null;
    _saveSequence = 0;
    _saveQueue = null;
  }

  DesktopLaunchRecoveryNotice? consumeLaunchRecoveryNotice() {
    final notice = _pendingLaunchRecoveryNotice;
    if (notice != null) {
      _pendingLaunchRecoveryNotice = null;
      notifyListeners();
    }
    return notice;
  }

  void clearLaunchRecoveryNotice() {
    if (_pendingLaunchRecoveryNotice != null) {
      _pendingLaunchRecoveryNotice = null;
      notifyListeners();
    }
  }

  bool _isRegisteredController(TabPaneController? controller) {
    if (controller == null || controller.isDisposed) return false;
    for (final desktop in DesktopManager.instance.desktops) {
      if (desktop.isClosed) continue;
      if (identical(desktop.leftController, controller) ||
          identical(desktop.rightController, controller)) {
        return true;
      }
    }
    return false;
  }

  bool _isRegisteredTab(TabItem tab) {
    if (tab.isClosed) return false;
    for (final desktop in DesktopManager.instance.desktops) {
      if (desktop.isClosed) continue;
      if (desktop.leftController.tabs.any((t) => identical(t, tab)) ||
          desktop.rightController.tabs.any((t) => identical(t, tab))) {
        return true;
      }
    }
    return false;
  }

  void notifyControllerTopologyChanged([TabPaneController? controller]) {
    if (controller != null && !_isRegisteredController(controller)) return;
    notifyTopologyChanged(desktopId: controller?.desktopId);
  }

  void notifyTopologyChanged({String? desktopId}) {
    if (!_isMultiDesktopSessionActive ||
        isWritingProtected ||
        isCurrentSessionWriteProtected ||
        _isRestoring) {
      return;
    }
    _hasBusinessActivity = true;
    _progressTimer?.cancel();
    _progressTimer = null;
    _cacheTimer?.cancel();
    _cacheTimer = null;
    _topologyTimer?.cancel();
    _topologyTimer = Timer(topologyDebounceDuration, () {
      flushSave();
    });
  }

  void notifyTabCacheUpdated(TabItem tab) {
    if (!_isMultiDesktopSessionActive ||
        isWritingProtected ||
        isCurrentSessionWriteProtected ||
        _isRestoring) {
      return;
    }
    if (!_isRegisteredTab(tab)) return;
    _hasBusinessActivity = true;
    if (_topologyTimer?.isActive ?? false) {
      return;
    }
    _progressTimer?.cancel();
    _progressTimer = null;
    _cacheTimer?.cancel();
    _cacheTimer = Timer(cacheDebounceDuration, () {
      flushSave();
    });
  }

  void notifyTabProgressChanged(TabItem tab) {
    if (!_isMultiDesktopSessionActive ||
        isWritingProtected ||
        isCurrentSessionWriteProtected ||
        _isRestoring) {
      return;
    }
    if (!_isRegisteredTab(tab)) return;
    _hasBusinessActivity = true;
    if ((_topologyTimer?.isActive ?? false) ||
        (_cacheTimer?.isActive ?? false)) {
      return;
    }
    _progressTimer?.cancel();
    _progressTimer = Timer(progressDebounceDuration, () {
      flushSave();
    });
  }

  Future<void> flushSave() async {
    _topologyTimer?.cancel();
    _topologyTimer = null;
    _cacheTimer?.cancel();
    _cacheTimer = null;
    _progressTimer?.cancel();
    _progressTimer = null;

    if (!_isMultiDesktopSessionActive ||
        isWritingProtected ||
        isCurrentSessionWriteProtected ||
        _isRestoring) {
      return;
    }

    final session = DesktopWorkspaceSession.captureFromManager(
      DesktopManager.instance,
      captureMountedSnapshots: true,
    );

    if (!session.hasEffectiveWorkspace(
          defaultSplitRatio: DesktopInstance.defaultSplitRatio,
        ) &&
        !_hasBusinessActivity) {
      return;
    }

    final seq = ++_saveSequence;
    final completer = Completer<void>();
    final prevSave = _saveQueue;
    _saveQueue = completer.future;

    try {
      if (prevSave != null) {
        await prevSave;
      }
      if (seq < _saveSequence) {
        return;
      }
      await _store.writeCurrentSession(session);
      completedSaveCount++;
    } catch (e, st) {
      Log.error(
        'DesktopSessionManager',
        'Failed to flush multi-desktop session: $e\n$st',
      );
    } finally {
      completer.complete();
    }
  }

  /// Phase 1C-1 forward compensation after the appdata delete transaction
  /// committed: rewrite current (captured after in-memory mutation) and
  /// last (read-modify-write clearing [groupId]). Failures are retried
  /// once and returned as warnings; appdata is never rolled back here.
  /// Residual dangling references are cleaned at restore time.
  Future<List<String>> compensateGroupDeletion(String groupId) async {
    final warnings = <String>[];
    if (!_isMultiDesktopSessionActive) return warnings;
    _topologyTimer?.cancel();
    _topologyTimer = null;
    _cacheTimer?.cancel();
    _cacheTimer = null;
    _progressTimer?.cancel();
    _progressTimer = null;

    Future<bool> tryWrite(Future<void> Function() write, String label) async {
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          await write();
          return true;
        } catch (e) {
          if (attempt == 1) {
            warnings.add('$label write failed after retry: $e');
          }
        }
      }
      return false;
    }

    final session = DesktopWorkspaceSession.captureFromManager(
      DesktopManager.instance,
      captureMountedSnapshots: true,
    ).withoutGroup(groupId);
    await tryWrite(
      () => _store.writeCurrentSession(session),
      'desktop current_session',
    );
    try {
      final parsed = await _store.readLastSession();
      final last = parsed?.session;
      if (last != null) {
        await tryWrite(
          () => _store.writeLastSession(last.withoutGroup(groupId)),
          'desktop last_session',
        );
      }
    } catch (e) {
      warnings.add('desktop last_session read failed: $e');
    }
    return warnings;
  }

  Future<bool> refreshHasRestorableLastWorkspaceSession() async {
    final parsed = await _store.readLastSession();
    final valid =
        parsed != null &&
        parsed.status == WorkspaceParseStatus.valid &&
        parsed.session != null &&
        parsed.session!.hasEffectiveWorkspace(
          defaultSplitRatio: DesktopInstance.defaultSplitRatio,
        );
    if (_hasRestorableLastWorkspaceSession != valid) {
      _hasRestorableLastWorkspaceSession = valid;
      notifyListeners();
    }
    return valid;
  }

  Future<DesktopWorkspaceRestoreResult> restoreLastWorkspaceSession() async {
    _bindHooks();
    TabRouter.ensureSessionProvidersInitialized();

    final parsed = await _store.readLastSession();
    if (parsed == null ||
        parsed.status != WorkspaceParseStatus.valid ||
        parsed.session == null ||
        !parsed.session!.hasEffectiveWorkspace(
          defaultSplitRatio: DesktopInstance.defaultSplitRatio,
        )) {
      return DesktopWorkspaceRestoreResult(
        success: false,
        error: StateError(
          parsed?.errorDetail ?? 'No valid last_session.json found to restore',
        ),
      );
    }

    final targetSession = parsed.session!;
    _isRestoring = true;
    DesktopWorkspaceReplaceResult replaceResult;
    try {
      replaceResult = DesktopManager.instance.replaceDesktopsFromRecords(
        targetSession.desktops,
        activeDesktopId: targetSession.activeDesktopId,
        preserveDesktopId: true,
      );
    } finally {
      _isRestoring = false;
    }

    if (!replaceResult.success) {
      return DesktopWorkspaceRestoreResult(
        success: false,
        error: replaceResult.error,
      );
    }

    final skipped = <DesktopSkippedEntryDetail>[
      ...parsed.skippedDetails,
      for (final d in replaceResult.skippedDetails)
        DesktopSkippedEntryDetail(
          desktopId: d.desktopId,
          tabId: d.tabId,
          reason: d.reason,
        ),
    ];

    if (_isMultiDesktopSessionActive &&
        !isWritingProtected &&
        !isCurrentSessionWriteProtected) {
      _hasBusinessActivity = true;
      await flushSave();
    }

    notifyListeners();
    return DesktopWorkspaceRestoreResult(
      success: true,
      skippedDetails: skipped,
    );
  }

  /// Prepares and restores the multi-desktop workspace before `runApp`.
  ///
  /// Idempotent: subsequent calls after launch handling completes are no-ops.
  Future<DesktopLaunchRecoveryNotice> prepareLaunchSession({
    DesktopSessionStore? store,
  }) async {
    if ((hasHandledLaunch || hasAttemptedLaunch) &&
        _pendingLaunchRecoveryNotice != null) {
      return _pendingLaunchRecoveryNotice!;
    }
    if (_isHandlingLaunch) {
      return _pendingLaunchRecoveryNotice ??
          const DesktopLaunchRecoveryNotice(
            source: DesktopLaunchRecoverySource.none,
          );
    }

    _isHandlingLaunch = true;
    _bindHooks();
    if (store != null) {
      _store = store;
    }
    TabRouter.ensureSessionProvidersInitialized();
    _isMultiDesktopSessionActive = true;
    hasAttemptedLaunch = true;
    isWritingProtected = true;
    isCurrentSessionWriteProtected = false;
    _hasBusinessActivity = false;

    final issues = <DesktopLaunchIssueType>[];
    final skippedDetails = <DesktopSkippedEntryDetail>[];
    String? quarantinedPath;
    int? unsupportedVersion;
    String? errorMessage;
    var source = DesktopLaunchRecoverySource.blankDefault;
    var migratedThisLaunch = false;
    var launchSucceeded = false;

    try {
      // 1. One-time read-only lossless migration from legacy appdata slots
      final hasNewFiles = await _store.hasAnySessionOrQuarantineFiles();
      if (!hasNewFiles) {
        final migrationOutcome = await _tryMigrateLegacyAppdataSession();
        migratedThisLaunch = migrationOutcome.migratedCurrent;
        if (migrationOutcome.failed) {
          issues.add(DesktopLaunchIssueType.legacyMigrationFailed);
          errorMessage = migrationOutcome.errorMessage;
        }
      }

      // 2. Read & inspect current_session.json first so high-version write
      // protection / corruption quarantine takes effect before reading last_session.
      final currentParsed = await _store.readCurrentSession();

      DesktopWorkspaceSession? currentValidSession;
      if (currentParsed != null) {
        if (currentParsed.status == WorkspaceParseStatus.valid &&
            currentParsed.session != null) {
          currentValidSession = currentParsed.session!;
          skippedDetails.addAll(currentParsed.skippedDetails);
        } else if (currentParsed.status ==
            WorkspaceParseStatus.unsupportedHigherVersion) {
          isCurrentSessionWriteProtected = true;
          unsupportedVersion = currentParsed.unsupportedVersion;
          issues.add(DesktopLaunchIssueType.currentUnsupportedVersionProtected);
          errorMessage ??= currentParsed.errorDetail;
        } else {
          // Corrupt current_session.json -> quarantine atomically, never drop silently
          quarantinedPath = await _store.quarantineCorruptCurrentSession();
          issues.add(DesktopLaunchIssueType.currentCorruptQuarantined);
          errorMessage ??= currentParsed.errorDetail;
        }
      }

      ParsedWorkspaceSession? lastParsed = await _store.readLastSession();

      // 3. Dual-slot promotion: ONLY after current_session.json itself is
      // validated as effective, promote it to last_session.json.
      if (currentValidSession != null &&
          currentValidSession.hasEffectiveWorkspace(
            defaultSplitRatio: DesktopInstance.defaultSplitRatio,
          )) {
        try {
          await _store.writeLastSession(currentValidSession);
          lastParsed = ParsedWorkspaceSession(
            status: WorkspaceParseStatus.valid,
            session: currentValidSession,
            skippedDetails: currentParsed?.skippedDetails ?? const [],
          );
        } catch (e) {
          Log.error(
            'DesktopSessionManager',
            'Failed to promote current_session to last_session: $e',
          );
        }
      }

      final DesktopWorkspaceSession? lastValidSession =
          (lastParsed != null &&
                  lastParsed.status == WorkspaceParseStatus.valid &&
                  lastParsed.session != null &&
                  lastParsed.session!.hasEffectiveWorkspace(
                    defaultSplitRatio: DesktopInstance.defaultSplitRatio,
                  ))
              ? lastParsed.session!
              : null;

      if (lastParsed != null &&
          lastParsed.status == WorkspaceParseStatus.corrupt) {
        issues.add(DesktopLaunchIssueType.lastSessionCorrupt);
      }

      _hasRestorableLastWorkspaceSession = lastValidSession != null;

      // Record missing current_session fallback issue when current is absent
      // and a valid last_session.json exists.
      if (currentParsed == null && lastValidSession != null) {
        issues.add(DesktopLaunchIssueType.currentMissingFallbackUsed);
      }

      // 4. Decide restoration target according to tabRestoreSessionOnLaunch
      final restoreOnLaunch = appdata.tabRestoreSessionOnLaunch;
      DesktopWorkspaceSession? sessionToRestore;
      if (restoreOnLaunch) {
        if (currentValidSession != null &&
            currentValidSession.hasEffectiveWorkspace(
              defaultSplitRatio: DesktopInstance.defaultSplitRatio,
            )) {
          sessionToRestore = currentValidSession;
          source = migratedThisLaunch
              ? DesktopLaunchRecoverySource.migratedLegacySession
              : DesktopLaunchRecoverySource.currentSession;
        } else if (currentValidSession == null && lastValidSession != null) {
          // Covers current corrupt, current missing, or current unsupported higher version
          sessionToRestore = lastValidSession;
          skippedDetails.addAll(lastParsed?.skippedDetails ?? const []);
          source = DesktopLaunchRecoverySource.lastSessionFallback;
        }
      }

      if (sessionToRestore != null) {
        _isRestoring = true;
        try {
          final replaceRes = DesktopManager.instance
              .replaceDesktopsFromRecords(
                sessionToRestore.desktops,
                activeDesktopId: sessionToRestore.activeDesktopId,
                preserveDesktopId: true,
              );
          if (replaceRes.success) {
            for (final d in replaceRes.skippedDetails) {
              skippedDetails.add(
                DesktopSkippedEntryDetail(
                  desktopId: d.desktopId,
                  tabId: d.tabId,
                  reason: d.reason,
                ),
              );
            }
          } else {
            DesktopManager.instance.resetToDefaultBlankDesktop();
            source = DesktopLaunchRecoverySource.blankDefault;
            errorMessage ??= replaceRes.error?.toString();
          }
        } finally {
          _isRestoring = false;
        }
      } else {
        DesktopManager.instance.resetToDefaultBlankDesktop();
        source = DesktopLaunchRecoverySource.blankDefault;
      }

      if (skippedDetails.isNotEmpty &&
          !issues.contains(DesktopLaunchIssueType.partialEntriesSkipped)) {
        issues.add(DesktopLaunchIssueType.partialEntriesSkipped);
      }

      hasHandledLaunch = true;
      launchSucceeded = true;
    } catch (e, st) {
      Log.error(
        'DesktopSessionManager',
        'Error during prepareLaunchSession: $e\n$st',
      );
      _isRestoring = true;
      try {
        DesktopManager.instance.resetToDefaultBlankDesktop();
      } catch (_) {} finally {
        _isRestoring = false;
      }
      errorMessage = errorMessage == null ? e.toString() : '$errorMessage; $e';
      source = DesktopLaunchRecoverySource.blankDefault;
    } finally {
      _isHandlingLaunch = false;
      if (launchSucceeded && !isCurrentSessionWriteProtected) {
        isWritingProtected = false;
      }
    }

    final notice = DesktopLaunchRecoveryNotice(
      source: source,
      issues: List<DesktopLaunchIssueType>.unmodifiable(issues),
      quarantinedPath: quarantinedPath,
      isCurrentSessionWriteProtected: isCurrentSessionWriteProtected,
      unsupportedSchemaVersion: unsupportedVersion,
      skippedDetails: List<DesktopSkippedEntryDetail>.unmodifiable(
        skippedDetails,
      ),
      errorMessage: errorMessage,
    );
    _pendingLaunchRecoveryNotice = notice;
    notifyListeners();
    return notice;
  }

  Future<({bool migratedCurrent, bool failed, String? errorMessage})>
      _tryMigrateLegacyAppdataSession() async {
    final rawCurrent = appdata.tabCurrentSession;
    final rawLast = appdata.tabLastSession;
    if (rawCurrent == null && rawLast == null) {
      return (migratedCurrent: false, failed: false, errorMessage: null);
    }

    var failed = false;
    String? errorMsg;

    TabWorkingSession? legacyCurrent;
    if (rawCurrent != null) {
      legacyCurrent = TabWorkingSession.fromJson(rawCurrent);
      if (legacyCurrent == null) {
        failed = true;
        errorMsg = 'Legacy appdata.tabCurrentSession could not be parsed';
      }
    }

    TabWorkingSession? legacyLast;
    if (rawLast != null) {
      legacyLast = TabWorkingSession.fromJson(rawLast);
      if (legacyLast == null) {
        failed = true;
        errorMsg ??= 'Legacy appdata.tabLastSession could not be parsed';
      }
    }

    final validCurrent =
        (legacyCurrent != null && legacyCurrent.hasEffectiveBusinessTabs)
            ? legacyCurrent
            : null;
    final validLast =
        (legacyLast != null && legacyLast.hasEffectiveBusinessTabs)
            ? legacyLast
            : null;

    if (validCurrent == null && validLast == null) {
      return (migratedCurrent: false, failed: failed, errorMessage: errorMsg);
    }

    var migratedCurrent = false;
    try {
      if (validLast != null) {
        await _store.writeLastSession(_convertLegacySession(validLast));
      }
      if (validCurrent != null) {
        await _store.writeCurrentSession(_convertLegacySession(validCurrent));
        migratedCurrent = true;
      }
    } catch (e) {
      failed = true;
      errorMsg = 'Legacy session migration write failed: $e';
      migratedCurrent = false;
    }

    return (
      migratedCurrent: migratedCurrent,
      failed: failed,
      errorMessage: errorMsg,
    );
  }

  DesktopWorkspaceSession _convertLegacySession(TabWorkingSession legacy) {
    const desktopId = 'desktop_1';

    TabPaneSessionData normalizePane(
      TabPaneSessionData? src, {
      required String paneName,
      required bool defaultHomeActive,
      String? fallbackActiveTabId,
    }) {
      if (src == null) {
        return TabPaneSessionData(
          paneName: paneName,
          activeIndex: 0,
          isHomeActive: defaultHomeActive,
          tabs: const [],
        );
      }
      final nonHomeTabs = src.tabs
          .where((e) => !TabSessionManager.instance.isHomeSessionEntry(e))
          .map(
            (e) => TabSessionEntry(
              id: e.id,
              intent: e.intent,
              snapshot: e.snapshot,
              originPane: e.originPane ?? paneName,
              listCacheEntryId: e.listCacheEntryId,
              listQueryIdentity: e.listQueryIdentity,
            ),
          )
          .toList();

      final isHomeActive = paneName == 'left' ? src.isHomeActive : false;
      final activeTabId = isHomeActive
          ? null
          : (src.activeTabId ?? fallbackActiveTabId);
      return TabPaneSessionData(
        paneName: paneName,
        activeIndex: src.activeIndex,
        activeTabId: activeTabId,
        isHomeActive: isHomeActive,
        tabs: nonHomeTabs,
      );
    }

    final hasDualPanes = legacy.leftPane != null || legacy.rightPane != null;
    final TabPaneSessionData leftPane;
    final TabPaneSessionData rightPane;

    if (hasDualPanes) {
      leftPane = normalizePane(
        legacy.leftPane,
        paneName: 'left',
        defaultHomeActive: true,
        fallbackActiveTabId: legacy.lastLeftActiveTabId,
      );
      rightPane = normalizePane(
        legacy.rightPane,
        paneName: 'right',
        defaultHomeActive: false,
        fallbackActiveTabId: legacy.lastRightActiveTabId,
      );
    } else {
      // Legacy singlePane-only falls into leftPane without modifying appdata
      leftPane = normalizePane(
        legacy.singlePane,
        paneName: 'left',
        defaultHomeActive: true,
        fallbackActiveTabId: legacy.lastLeftActiveTabId,
      );
      rightPane = TabPaneSessionData(
        paneName: 'right',
        activeIndex: 0,
        isHomeActive: false,
        tabs: const [],
      );
    }

    final record = DesktopStateRecord(
      desktopId: desktopId,
      name: 'Desktop 1',
      splitRatio: DesktopInstance.defaultSplitRatio,
      navIndex: 0,
      leftPane: leftPane,
      rightPane: rightPane,
    );

    return DesktopWorkspaceSession(
      schemaVersion: DesktopWorkspaceSession.currentSchemaVersion,
      updatedAt: legacy.updatedAt,
      activeDesktopId: desktopId,
      desktops: [record],
    );
  }
}
