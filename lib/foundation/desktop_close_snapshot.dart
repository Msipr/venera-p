import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/atomic_file_store.dart';
import 'package:venera/foundation/desktop_manager.dart';
import 'package:venera/foundation/tab_system.dart';

class UnsupportedDesktopSnapshotVersionException implements Exception {
  UnsupportedDesktopSnapshotVersionException(this.version);

  final Object? version;

  @override
  String toString() =>
      'UnsupportedDesktopSnapshotVersionException(schemaVersion: $version)';
}

/// Serializable snapshot captured immediately before closing a desktop.
///
/// Reuses [TabPaneSessionData] and [TabSessionManager.dumpPaneSession] semantics
/// so Tab intents, snapshots, and `TabListCacheStore` references stay canonical.
enum DesktopSnapshotKind { history, bookmark }

class DesktopCloseSnapshot {
  static const int currentSchemaVersion = 1;
  static const String scopeDesktop = 'desktop';

  DesktopCloseSnapshot({
    this.schemaVersion = currentSchemaVersion,
    required this.snapshotId,
    required this.closedAt,
    required this.sourceDesktopId,
    required this.name,
    required this.splitRatio,
    required this.leftPane,
    required this.rightPane,
    this.kind = DesktopSnapshotKind.history,
    this.updatedAt,
  });

  final int schemaVersion;
  final String snapshotId;
  final int closedAt;
  final String sourceDesktopId;
  final String name;
  final double splitRatio;
  final TabPaneSessionData leftPane;
  final TabPaneSessionData rightPane;
  final DesktopSnapshotKind kind;
  final int? updatedAt;
  String get scope => scopeDesktop;
  bool get isBookmark => kind == DesktopSnapshotKind.bookmark;
  String get fingerprint => jsonEncode({
    'name': name,
    'splitRatio': splitRatio,
    'leftPane': leftPane.toJson(),
    'rightPane': rightPane.toJson(),
  });
  DesktopCloseSnapshot copyWith({String? name, int? updatedAt}) =>
      DesktopCloseSnapshot(
        schemaVersion: schemaVersion,
        snapshotId: snapshotId,
        closedAt: closedAt,
        sourceDesktopId: sourceDesktopId,
        name: name ?? this.name,
        splitRatio: splitRatio,
        leftPane: leftPane,
        rightPane: rightPane,
        kind: kind,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  int get leftNonHomeCount => leftPane.tabs.length;
  int get rightTabCount => rightPane.tabs.length;
  int get totalBusinessTabCount => leftNonHomeCount + rightTabCount;

  String? get leftActiveSummary {
    if (leftPane.isHomeActive || leftPane.tabs.isEmpty) {
      return leftPane.tabs.isNotEmpty ? leftPane.tabs.first.intent.title : null;
    }
    if (leftPane.activeTabId != null) {
      for (final t in leftPane.tabs) {
        if (t.id == leftPane.activeTabId) return t.intent.title;
      }
    }
    return leftPane.tabs.last.intent.title;
  }

  String? get rightActiveSummary {
    if (rightPane.tabs.isEmpty) return null;
    if (rightPane.activeTabId != null) {
      for (final t in rightPane.tabs) {
        if (t.id == rightPane.activeTabId) return t.intent.title;
      }
    }
    final idx = rightPane.activeIndex.clamp(0, rightPane.tabs.length - 1);
    return rightPane.tabs[idx].intent.title;
  }

  static int _idSeq = 0;

  static String generateSnapshotId() {
    _idSeq++;
    final micros = DateTime.now().microsecondsSinceEpoch;
    final rand = Random().nextInt(0xFFFFFF).toRadixString(16);
    return 'dcs_${micros}_${_idSeq}_$rand';
  }

  /// Captures latest progress/scroll snapshots on [desktop] without altering
  /// visible UI state, and constructs a validated [DesktopCloseSnapshot].
  static DesktopCloseSnapshot captureFromDesktop(
    DesktopInstance desktop, {
    String? snapshotId,
    int? closedAt,
    DesktopSnapshotKind kind = DesktopSnapshotKind.history,
    String? name,
  }) {
    // Capture latest progress snapshots on any mounted tab callbacks before dumping.
    for (final ctrl in [desktop.leftController, desktop.rightController]) {
      ctrl.activeTab?.captureLatestSnapshot();
      for (final tab in ctrl.tabs) {
        if (!identical(tab, ctrl.activeTab)) {
          tab.captureLatestSnapshot();
        }
      }
    }

    final leftPane =
        TabSessionManager.instance.dumpPaneSession(desktop.leftController) ??
        TabPaneSessionData(
          paneName: 'left',
          activeIndex: 0,
          isHomeActive: true,
          tabs: const [],
        );
    final rightPane =
        TabSessionManager.instance.dumpPaneSession(desktop.rightController) ??
        TabPaneSessionData(
          paneName: 'right',
          activeIndex: 0,
          isHomeActive: false,
          tabs: const [],
        );

    return DesktopCloseSnapshot(
      schemaVersion: currentSchemaVersion,
      snapshotId: snapshotId ?? generateSnapshotId(),
      closedAt: closedAt ?? DateTime.now().millisecondsSinceEpoch,
      sourceDesktopId: desktop.desktopId,
      name: (name != null && name.trim().isNotEmpty)
          ? name.trim()
          : desktop.name,
      splitRatio: desktop.splitRatio.clamp(0.01, 0.99),
      leftPane: leftPane,
      rightPane: rightPane,
      kind: kind,
    );
  }

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    'snapshotId': snapshotId,
    'closedAt': closedAt,
    'sourceDesktopId': sourceDesktopId,
    'name': name,
    'splitRatio': splitRatio,
    'leftPane': leftPane.toJson(),
    'rightPane': rightPane.toJson(),
    'scope': scope,
    'kind': kind.name,
    if (updatedAt != null) 'updatedAt': updatedAt,
  };

  factory DesktopCloseSnapshot.fromJson(Map<String, dynamic> json) {
    final rawVersion = json['schemaVersion'];
    if (rawVersion is! int || rawVersion != currentSchemaVersion) {
      throw UnsupportedDesktopSnapshotVersionException(rawVersion);
    }

    final snapshotId = json['snapshotId'];
    final closedAt = json['closedAt'];
    final sourceDesktopId = json['sourceDesktopId'];
    final name = json['name'];
    final splitRatio = json['splitRatio'];
    final leftRaw = json['leftPane'];
    final rightRaw = json['rightPane'];

    if (snapshotId is! String ||
        snapshotId.trim().isEmpty ||
        !DesktopCloseSnapshotStore.isValidSnapshotId(snapshotId)) {
      throw const FormatException('Missing or invalid snapshotId');
    }
    if (closedAt is! num) {
      throw const FormatException('Missing or invalid closedAt');
    }
    if (sourceDesktopId is! String || sourceDesktopId.isEmpty) {
      throw const FormatException('Missing or invalid sourceDesktopId');
    }
    if (name is! String || name.trim().isEmpty) {
      throw const FormatException('Missing or invalid desktop name');
    }
    if (splitRatio is! num || !splitRatio.isFinite) {
      throw const FormatException('Missing or invalid splitRatio');
    }
    if (leftRaw is! Map || rightRaw is! Map) {
      throw const FormatException('Missing leftPane or rightPane');
    }

    return DesktopCloseSnapshot(
      schemaVersion: rawVersion,
      snapshotId: snapshotId,
      closedAt: closedAt.toInt(),
      sourceDesktopId: sourceDesktopId,
      name: name,
      splitRatio: splitRatio.toDouble().clamp(0.01, 0.99),
      leftPane: TabPaneSessionData.fromJson(Map<String, dynamic>.from(leftRaw)),
      rightPane: TabPaneSessionData.fromJson(
        Map<String, dynamic>.from(rightRaw),
      ),
      kind: json['kind'] == 'bookmark'
          ? DesktopSnapshotKind.bookmark
          : DesktopSnapshotKind.history,
      updatedAt: (json['updatedAt'] as num?)?.toInt(),
    );
  }
}

enum DesktopCloseSnapshotIssue {
  none,
  unsupportedVersion,
  corruptData,
  missingFile,
}

class DesktopCloseSnapshotEntry {
  const DesktopCloseSnapshotEntry({
    required this.snapshotId,
    required this.filePath,
    required this.sortTimestamp,
    this.snapshot,
    this.issue = DesktopCloseSnapshotIssue.none,
    this.issueDetail,
  });

  final String snapshotId;
  final String filePath;
  final int sortTimestamp;
  final DesktopCloseSnapshot? snapshot;
  final DesktopCloseSnapshotIssue issue;
  final String? issueDetail;

  bool get isValid =>
      snapshot != null && issue == DesktopCloseSnapshotIssue.none;

  bool get isUnsupportedVersion =>
      issue == DesktopCloseSnapshotIssue.unsupportedVersion;
}

/// Atomic file-per-snapshot store for closed desktops under `App.dataPath`.
class DesktopCloseSnapshotStore extends ChangeNotifier {
  static const String _subDirName = 'desktop_close_snapshots';
  static const int maxHistoryRecords = 30;

  static DesktopCloseSnapshotStore _instance = DesktopCloseSnapshotStore();
  static DesktopCloseSnapshotStore get instance => _instance;

  @visibleForTesting
  static void setInstanceForTest(DesktopCloseSnapshotStore store) {
    _instance = store;
  }

  @visibleForTesting
  static void resetInstanceForTest() {
    _instance = DesktopCloseSnapshotStore();
  }

  DesktopCloseSnapshotStore({Directory? directory})
    : _overrideDirectory = directory;

  final Directory? _overrideDirectory;
  final SerialMutationQueue _mutationQueue = SerialMutationQueue();

  @visibleForTesting
  Future<void> Function(File targetFile, File tmpFile, String content)?
  testBeforeWriteTmpHook;

  @visibleForTesting
  Future<void> Function(File targetFile, File tmpFile)? testBeforeRenameHook;

  @visibleForTesting
  bool testForceWriteFailure = false;

  static final RegExp _safeIdPattern = RegExp(r'^[A-Za-z0-9_-]+$');

  static bool isValidSnapshotId(String id) => _safeIdPattern.hasMatch(id);

  Directory get directory {
    if (_overrideDirectory != null) {
      return _overrideDirectory;
    }
    if (App.dataPath.isEmpty) {
      throw StateError('App.dataPath is empty');
    }
    return Directory('${App.dataPath}/$_subDirName');
  }

  File _fileForId(String snapshotId) {
    if (!isValidSnapshotId(snapshotId)) {
      throw ArgumentError.value(snapshotId, 'snapshotId', 'Unsafe snapshotId');
    }
    return File('${directory.path}/$snapshotId.json');
  }

  Future<T> _enqueue<T>(Future<T> Function() action) =>
      _mutationQueue.run(action);

  Future<DesktopCloseSnapshot> saveSnapshot(
    DesktopCloseSnapshot snapshot,
  ) async {
    return _enqueue(() async {
      if (testForceWriteFailure) {
        throw const FileSystemException('Simulated snapshot write failure');
      }
      final dir = directory;
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      // History dedupe: identical fingerprint replaces older history entry.
      if (!snapshot.isBookmark) {
        for (final e in await _listEntriesUnlocked()) {
          final old = e.snapshot;
          if (old != null &&
              !old.isBookmark &&
              old.snapshotId != snapshot.snapshotId &&
              old.fingerprint == snapshot.fingerprint) {
            try {
              await File(e.filePath).delete();
            } catch (_) {}
          }
        }
      }
      final targetFile = _fileForId(snapshot.snapshotId);
      final jsonString = jsonEncode(snapshot.toJson());
      await _atomicWriteFile(dir, targetFile, jsonString);
      await _pruneHistoryUnlocked();
      notifyListeners();
      return snapshot;
    });
  }

  Future<List<DesktopCloseSnapshotEntry>> listEntries({
    DesktopSnapshotKind? kind,
  }) async {
    final all = await _enqueue(_listEntriesUnlocked);
    if (kind == null) return all;
    return all.where((e) => e.snapshot?.kind == kind).toList();
  }

  Future<List<DesktopCloseSnapshotEntry>> _listEntriesUnlocked() async {
    final dir = directory;
    if (!dir.existsSync()) {
      return const <DesktopCloseSnapshotEntry>[];
    }

    final files = dir.listSync(followLinks: false).whereType<File>().where((
      entity,
    ) {
      final filename = entity.uri.pathSegments.isNotEmpty
          ? entity.uri.pathSegments.last
          : entity.path.split(Platform.pathSeparator).last;
      return filename.endsWith('.json') && !filename.contains('.tmp_');
    });

    final entries = <DesktopCloseSnapshotEntry>[];
    for (final entity in files) {
      final filename = entity.uri.pathSegments.isNotEmpty
          ? entity.uri.pathSegments.last
          : entity.path.split(Platform.pathSeparator).last;
      final fallbackId = filename.substring(0, filename.length - 5);
      int modifiedMs = 0;
      try {
        modifiedMs = entity.lastModifiedSync().millisecondsSinceEpoch;
      } catch (_) {}

      try {
        final content = entity.readAsStringSync();
        final decoded = jsonDecode(content);
        if (decoded is! Map) {
          throw const FormatException('Top-level JSON must be an object');
        }
        final snapshot = DesktopCloseSnapshot.fromJson(
          Map<String, dynamic>.from(decoded),
        );
        if (snapshot.snapshotId != fallbackId) {
          throw const FormatException('Snapshot ID does not match filename');
        }
        entries.add(
          DesktopCloseSnapshotEntry(
            snapshotId: snapshot.snapshotId,
            filePath: entity.path,
            sortTimestamp: snapshot.closedAt,
            snapshot: snapshot,
          ),
        );
      } on UnsupportedDesktopSnapshotVersionException catch (e) {
        entries.add(
          DesktopCloseSnapshotEntry(
            snapshotId: fallbackId,
            filePath: entity.path,
            sortTimestamp: modifiedMs,
            issue: DesktopCloseSnapshotIssue.unsupportedVersion,
            issueDetail: e.toString(),
          ),
        );
      } catch (e) {
        entries.add(
          DesktopCloseSnapshotEntry(
            snapshotId: fallbackId,
            filePath: entity.path,
            sortTimestamp: modifiedMs,
            issue: DesktopCloseSnapshotIssue.corruptData,
            issueDetail: e.toString(),
          ),
        );
      }
    }

    entries.sort((a, b) => b.sortTimestamp.compareTo(a.sortTimestamp));
    return entries;
  }

  Future<void> _pruneHistoryUnlocked() async {
    final entries = await _listEntriesUnlocked();
    final history = entries
        .where((e) => e.snapshot != null && !e.snapshot!.isBookmark)
        .toList();
    for (final e in history.skip(maxHistoryRecords)) {
      try {
        await File(e.filePath).delete();
      } catch (_) {}
    }
  }

  Future<DesktopCloseSnapshot> renameBookmark(
    DesktopCloseSnapshotEntry entry,
    String newName,
  ) {
    return _enqueue(() async {
      final file = File(entry.filePath);
      final decoded = jsonDecode(await file.readAsString());
      final snap = DesktopCloseSnapshot.fromJson(
        Map<String, dynamic>.from(decoded as Map),
      );
      if (!snap.isBookmark) throw StateError('Only bookmarks can be renamed');
      final renamed = snap.copyWith(
        name: newName.trim().isEmpty ? snap.name : newName.trim(),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      );
      await _atomicWriteFile(directory, file, jsonEncode(renamed.toJson()));
      notifyListeners();
      return renamed;
    });
  }

  Future<DesktopCloseSnapshot> loadValidatedSnapshot(
    DesktopCloseSnapshotEntry entry,
  ) {
    return _enqueue(() async {
      final file = File(entry.filePath);
      if (!await file.exists()) {
        throw FileSystemException(
          'Desktop close snapshot file not found',
          entry.filePath,
        );
      }
      final content = await file.readAsString();
      final decoded = jsonDecode(content);
      if (decoded is! Map) {
        throw const FormatException('Top-level JSON must be an object');
      }
      final snapshot = DesktopCloseSnapshot.fromJson(
        Map<String, dynamic>.from(decoded),
      );
      if (isValidSnapshotId(entry.snapshotId) &&
          snapshot.snapshotId != entry.snapshotId) {
        throw const FormatException('Snapshot ID does not match entry ID');
      }
      return snapshot;
    });
  }

  Future<bool> deleteEntry(DesktopCloseSnapshotEntry entry) {
    return _enqueue(() async {
      final file = File(entry.filePath);
      if (!await file.exists()) {
        notifyListeners();
        return false;
      }
      await file.delete();
      notifyListeners();
      return true;
    });
  }

  Future<void> _atomicWriteFile(
    Directory dir,
    File targetFile,
    String content,
  ) {
    return AtomicFileStore.atomicWriteFile(
      dir,
      targetFile,
      content,
      testBeforeWriteTmpHook: testBeforeWriteTmpHook,
      testBeforeRenameHook: testBeforeRenameHook,
    );
  }
}
