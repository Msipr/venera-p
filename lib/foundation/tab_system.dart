import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:uuid/uuid.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/tab_group.dart';
import 'package:venera/foundation/tab_snapshot.dart';
import 'package:venera/utils/translations.dart';

part 'workspace_history.dart';
part 'workspace_bookmark.dart';

enum WorkspaceRestoreStatus {
  restored,
  rightPaneUnavailable,
  leftPaneUnavailable,
  emptySnapshot,
  restoreFailed,
}

typedef WorkspaceBookmarkRestoreStatus = WorkspaceRestoreStatus;

int? parseLastActivatedAt(Object? value) =>
    value is int && value > 0 ? value : null;

class ComicAnchor {
  const ComicAnchor({
    required this.comicId,
    required this.sourceKey,
    required this.title,
    this.viewportOffsetRatio = 0.0,
  });

  final String comicId;
  final String sourceKey;
  final String title;
  final double viewportOffsetRatio;

  bool matches(String sourceKey, String comicId) =>
      this.sourceKey == sourceKey && this.comicId == comicId;

  Map<String, dynamic> toJson() => {
    'comicId': comicId,
    'sourceKey': sourceKey,
    'title': title,
    'viewportOffsetRatio': viewportOffsetRatio,
  };

  factory ComicAnchor.fromJson(Map<String, dynamic> json) => ComicAnchor(
    comicId: json['comicId']?.toString() ?? '',
    sourceKey: json['sourceKey']?.toString() ?? '',
    title: json['title']?.toString() ?? '',
    viewportOffsetRatio:
        (json['viewportOffsetRatio'] as num?)?.toDouble() ?? 0.0,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ComicAnchor &&
          comicId == other.comicId &&
          sourceKey == other.sourceKey &&
          title == other.title &&
          (viewportOffsetRatio - other.viewportOffsetRatio).abs() < 1e-6);

  @override
  int get hashCode =>
      Object.hash(comicId, sourceKey, title, viewportOffsetRatio);

  @override
  String toString() =>
      'ComicAnchor($sourceKey/$comicId: "$title", offset: $viewportOffsetRatio)';
}

class TabIntent {
  const TabIntent({
    required this.type,
    required this.title,
    this.subtitle,
    this.sourceKey,
    this.cover,
    this.params = const {},
  });

  final String type; // 'search', 'agg_search', 'category', 'comic', 'reader', 'nav_page', etc.
  final String title;
  final String? subtitle;
  final String? sourceKey;
  final String? cover;
  final Map<String, dynamic> params;

  Map<String, dynamic> toJson() => {
    'type': type,
    'title': title,
    'subtitle': subtitle,
    'sourceKey': sourceKey,
    'cover': cover,
    'params': params,
  };

  bool matchesComic(String sourceKey, String cid) {
    final aId = (params['id'] ?? params['cid'])?.toString();
    final aSource = this.sourceKey ?? params['sourceKey']?.toString();
    return aSource == sourceKey && aId != null && aId == cid;
  }

  factory TabIntent.fromJson(Map<String, dynamic> json) => TabIntent(
    type: json['type'] as String? ?? 'unknown',
    title: json['title'] as String? ?? '',
    subtitle: json['subtitle'] as String?,
    sourceKey: json['sourceKey'] as String?,
    cover: json['cover'] as String?,
    params: json['params'] is Map
        ? Map<String, dynamic>.from(json['params'] as Map)
        : {},
  );
}

class TabProgressSnapshot {
  const TabProgressSnapshot({
    this.ep,
    this.page,
    this.group,
    this.scrollOffset,
    this.pageIndex,
    this.primaryAnchor,
    this.prevNeighbors = const [],
    this.nextNeighbors = const [],
    this.anchorPage,
    this.scrollRatio,
    this.anchorComicIds = const [],
  });

  final int? ep;
  final int? page;
  final int? group;
  final double? scrollOffset;
  final int? pageIndex;
  final ComicAnchor? primaryAnchor;
  final List<ComicAnchor> prevNeighbors;
  final List<ComicAnchor> nextNeighbors;
  final int? anchorPage;
  final double? scrollRatio;
  final List<String> anchorComicIds;

  int? get effectiveAnchorPage => anchorPage ?? page ?? pageIndex;
  double? get effectiveScrollRatio => scrollRatio;

  TabProgressSnapshot copyWith({
    int? ep,
    int? page,
    int? group,
    int? pageIndex,
    ComicAnchor? primaryAnchor,
    List<ComicAnchor>? prevNeighbors,
    List<ComicAnchor>? nextNeighbors,
    double? scrollOffset,
    int? anchorPage,
    double? scrollRatio,
    List<String>? anchorComicIds,
  }) {
    return TabProgressSnapshot(
      ep: ep ?? this.ep,
      page: page ?? this.page,
      group: group ?? this.group,
      scrollOffset: scrollOffset ?? this.scrollOffset,
      pageIndex: pageIndex ?? this.pageIndex,
      primaryAnchor: primaryAnchor ?? this.primaryAnchor,
      prevNeighbors: prevNeighbors ?? this.prevNeighbors,
      nextNeighbors: nextNeighbors ?? this.nextNeighbors,
      anchorPage: anchorPage ?? this.anchorPage,
      scrollRatio: scrollRatio ?? this.scrollRatio,
      anchorComicIds: anchorComicIds ?? this.anchorComicIds,
    );
  }

  Map<String, dynamic> toJson() => {
    if (ep != null) 'ep': ep,
    if (page != null) 'page': page,
    if (group != null) 'group': group,
    if (scrollOffset != null) 'scrollOffset': scrollOffset,
    if (pageIndex != null) 'pageIndex': pageIndex,
    if (primaryAnchor != null) 'primaryAnchor': primaryAnchor!.toJson(),
    if (prevNeighbors.isNotEmpty)
      'prevNeighbors': prevNeighbors.map((a) => a.toJson()).toList(),
    if (nextNeighbors.isNotEmpty)
      'nextNeighbors': nextNeighbors.map((a) => a.toJson()).toList(),
    if (anchorPage != null) 'anchorPage': anchorPage,
    if (scrollRatio != null) 'scrollRatio': scrollRatio,
    if (anchorComicIds.isNotEmpty) 'anchorComicIds': anchorComicIds,
  };

  factory TabProgressSnapshot.fromJson(Map<String, dynamic> json) {
    ComicAnchor? parseAnchor(dynamic val) {
      if (val is Map) {
        return ComicAnchor.fromJson(Map<String, dynamic>.from(val));
      }
      return null;
    }

    List<ComicAnchor> parseAnchorList(dynamic val) {
      if (val is List) {
        return val
            .whereType<Map>()
            .map((m) => ComicAnchor.fromJson(Map<String, dynamic>.from(m)))
            .toList();
      }
      return const [];
    }

    List<String> parseStringList(dynamic val) {
      if (val is List) {
        return val.map((e) => e.toString()).toList();
      }
      return const [];
    }

    return TabProgressSnapshot(
      ep: (json['ep'] as num?)?.toInt(),
      page: (json['page'] as num?)?.toInt(),
      group: (json['group'] as num?)?.toInt(),
      scrollOffset: (json['scrollOffset'] as num?)?.toDouble(),
      pageIndex: (json['pageIndex'] as num?)?.toInt(),
      primaryAnchor: parseAnchor(json['primaryAnchor']),
      prevNeighbors: parseAnchorList(json['prevNeighbors']),
      nextNeighbors: parseAnchorList(json['nextNeighbors']),
      anchorPage: (json['anchorPage'] as num?)?.toInt(),
      scrollRatio: (json['scrollRatio'] as num?)?.toDouble(),
      anchorComicIds: parseStringList(json['anchorComicIds']),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! TabProgressSnapshot || runtimeType != other.runtimeType) {
      return false;
    }
    return ep == other.ep &&
        page == other.page &&
        group == other.group &&
        scrollOffset == other.scrollOffset &&
        pageIndex == other.pageIndex &&
        primaryAnchor == other.primaryAnchor &&
        anchorPage == other.anchorPage &&
        scrollRatio == other.scrollRatio &&
        listEquals(prevNeighbors, other.prevNeighbors) &&
        listEquals(nextNeighbors, other.nextNeighbors) &&
        listEquals(anchorComicIds, other.anchorComicIds);
  }

  @override
  int get hashCode => Object.hash(
        ep,
        page,
        group,
        scrollOffset,
        pageIndex,
        primaryAnchor,
        anchorPage,
        scrollRatio,
        Object.hashAll(prevNeighbors),
        Object.hashAll(nextNeighbors),
        Object.hashAll(anchorComicIds),
      );
}

class TabBookmark {
  TabBookmark({
    String? id,
    required this.intent,
    this.snapshot,
    int? createdAt,
    String? userRemark,
    this.listCacheEntryId,
    this.listQueryIdentity,
  })  : id = (id != null && id.trim().isNotEmpty) ? id : const Uuid().v4(),
        userRemark = (userRemark != null && userRemark.trim().isNotEmpty)
            ? userRemark.trim()
            : null,
        createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  final String id;
  final TabIntent intent;
  final TabProgressSnapshot? snapshot;
  final int createdAt;
  final String? userRemark;
  final String? listCacheEntryId;
  final String? listQueryIdentity;

  bool get hasRemark => userRemark != null && userRemark!.isNotEmpty;

  Map<String, dynamic> toJson() => {
    'id': id,
    'intent': intent.toJson(),
    if (snapshot != null) 'snapshot': snapshot!.toJson(),
    'createdAt': createdAt,
    if (userRemark != null) 'userRemark': userRemark,
    if (listQueryIdentity != null) 'listQueryIdentity': listQueryIdentity,
  };

  factory TabBookmark.fromJson(Map<String, dynamic> json) => TabBookmark(
    id: json['id'] as String?,
    intent: TabIntent.fromJson(
      Map<String, dynamic>.from(json['intent'] as Map),
    ),
    snapshot: json['snapshot'] != null
        ? TabProgressSnapshot.fromJson(
            Map<String, dynamic>.from(json['snapshot'] as Map),
          )
        : null,
    createdAt: json['createdAt'] as int?,
    userRemark: json['userRemark'] as String?,
    listCacheEntryId: json['listCacheEntryId'] as String?,
    listQueryIdentity: json['listQueryIdentity'] as String?,
  );
}

class TabClosedRecord {
  TabClosedRecord({
    String? id,
    required this.intent,
    this.snapshot,
    this.targetPane = 'single',
    int? closedAt,
    this.listCacheEntryId,
    this.listQueryIdentity,
    this.groupId,
    this.lastActivatedAt,
  })  : id = (id != null && id.trim().isNotEmpty) ? id : const Uuid().v4(),
        closedAt = closedAt ?? DateTime.now().millisecondsSinceEpoch;

  final String id;
  final TabIntent intent;
  final TabProgressSnapshot? snapshot;
  final String targetPane; // 'single' | 'left' | 'right'
  final int closedAt;
  final String? listCacheEntryId;
  final String? listQueryIdentity;

  /// Local-only custom group assignment at close time (Phase 1C-1).
  String? groupId;
  int? lastActivatedAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'intent': intent.toJson(),
    if (snapshot != null) 'snapshot': snapshot!.toJson(),
    'targetPane': targetPane,
    if (groupId != null) 'groupId': groupId,
    if (lastActivatedAt != null) 'lastActivatedAt': lastActivatedAt,
    'closedAt': closedAt,
    if (listQueryIdentity != null) 'listQueryIdentity': listQueryIdentity,
  };

  factory TabClosedRecord.fromJson(Map<String, dynamic> json) =>
      TabClosedRecord(
        id: json['id'] as String?,
        intent: TabIntent.fromJson(
          Map<String, dynamic>.from(json['intent'] as Map),
        ),
        snapshot: json['snapshot'] != null
            ? TabProgressSnapshot.fromJson(
                Map<String, dynamic>.from(json['snapshot'] as Map),
              )
            : null,
        targetPane: json['targetPane'] as String? ?? 'single',
        closedAt: json['closedAt'] as int?,
        listCacheEntryId: json['listCacheEntryId'] as String?,
        listQueryIdentity: json['listQueryIdentity'] as String?,
        groupId: json['groupId'] as String?,
        lastActivatedAt: parseLastActivatedAt(json['lastActivatedAt']),
      );
}

class TabHistoryRecord {
  TabHistoryRecord({
    String? id,
    required this.intent,
    this.snapshot,
    int? visitedAt,
  })  : id = id ?? const Uuid().v4(),
        visitedAt = visitedAt ?? DateTime.now().millisecondsSinceEpoch;

  final String id;
  final TabIntent intent;
  final TabProgressSnapshot? snapshot;
  int visitedAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'intent': intent.toJson(),
    if (snapshot != null) 'snapshot': snapshot!.toJson(),
    'visitedAt': visitedAt,
  };

  factory TabHistoryRecord.fromJson(Map<String, dynamic> json) =>
      TabHistoryRecord(
        id: json['id'] as String?,
        intent: TabIntent.fromJson(
          Map<String, dynamic>.from(json['intent'] as Map),
        ),
        snapshot: json['snapshot'] != null
            ? TabProgressSnapshot.fromJson(
                Map<String, dynamic>.from(json['snapshot'] as Map),
              )
            : null,
        visitedAt: json['visitedAt'] as int?,
      );
}

class TabBookmarkManager with ChangeNotifier {
  static final TabBookmarkManager instance = TabBookmarkManager._();
  TabBookmarkManager._();

  final List<TabBookmark> _bookmarks = [];
  List<TabBookmark> get bookmarks => List.unmodifiable(_bookmarks);

  bool _initialized = false;

  void init() {
    if (_initialized) return;
    _initialized = true;
    final raw = appdata.settings['tabBookmarks'];
    if (raw is List) {
      for (final item in raw) {
        try {
          if (item is Map) {
            _bookmarks.add(
              TabBookmark.fromJson(Map<String, dynamic>.from(item)),
            );
          }
        } catch (_) {}
      }
    }
  }

  bool isTabBookmarked(TabItem tab) {
    init();
    final intent = tab.effectiveIntent;
    TabProgressSnapshot? snapshot = tab.captureLatestSnapshot();
    if (snapshot == null && (intent.type == 'reader' || intent.type == 'comic')) {
      final cid =
          intent.params['cid']?.toString() ?? intent.params['id']?.toString();
      final sourceKey = intent.sourceKey;
      if (cid != null && sourceKey != null) {
        final hist = HistoryManager().find(cid, ComicType(sourceKey.hashCode));
        if (hist != null) {
          snapshot = TabProgressSnapshot(
            ep: hist.ep,
            page: hist.page,
            group: hist.group,
          );
        }
      }
    }
    final targetBookmark = TabBookmark(
      intent: intent,
      snapshot: snapshot,
    );
    return _bookmarks.any(
      (b) => !b.hasRemark && isSameBookmarkLocation(b, targetBookmark),
    );
  }

  bool _matchesIntent(TabIntent a, TabIntent b) {
    if (a.type != b.type) return false;
    if (a.type == 'comic' || a.type == 'reader') {
      final aId = (a.params['id'] ?? a.params['cid'])?.toString();
      final bId = (b.params['id'] ?? b.params['cid'])?.toString();
      return a.sourceKey == b.sourceKey && aId != null && aId == bId;
    }
    if (a.type == 'search') {
      return a.sourceKey == b.sourceKey &&
          a.params['text']?.toString() == b.params['text']?.toString() &&
          a.params['options']?.toString() == b.params['options']?.toString();
    }
    if (a.type == 'agg_search') {
      return a.params['keyword']?.toString() == b.params['keyword']?.toString();
    }
    if (a.type == 'category') {
      return a.sourceKey == b.sourceKey &&
          a.params['categoryKey']?.toString() ==
              b.params['categoryKey']?.toString() &&
          a.params['category']?.toString() ==
              b.params['category']?.toString() &&
          a.params['param']?.toString() ==
              b.params['param']?.toString() &&
          a.params['options']?.toString() ==
              b.params['options']?.toString();
    }
    return a.title == b.title;
  }

  bool isSameBookmarkLocation(TabBookmark a, TabBookmark b) {
    if (!_matchesIntent(a.intent, b.intent)) return false;

    final type = a.intent.type;
    final sA = a.snapshot;
    final sB = b.snapshot;

    if (type == 'comic' || type == 'reader') {
      if (sA == null && sB == null) return true;
      if (sA == null || sB == null) return false;
      return sA.ep == sB.ep && sA.page == sB.page && sA.group == sB.group;
    }

    if (type == 'search' || type == 'category' || type == 'agg_search') {
      final hasLocA =
          sA != null && (sA.pageIndex != null || sA.primaryAnchor != null);
      final hasLocB =
          sB != null && (sB.pageIndex != null || sB.primaryAnchor != null);
      if (hasLocA || hasLocB) {
        if (sA == null || sB == null) return false;
        return sA.pageIndex == sB.pageIndex &&
            sA.primaryAnchor?.sourceKey == sB.primaryAnchor?.sourceKey &&
            sA.primaryAnchor?.comicId == sB.primaryAnchor?.comicId;
      }
      return true;
    }

    return true;
  }

  void toggleBookmark(TabItem tab) {
    init();
    final intent = tab.effectiveIntent;
    tab.intent ??= intent;

    TabProgressSnapshot? snapshot = tab.captureLatestSnapshot();
    if (snapshot == null && (intent.type == 'reader' || intent.type == 'comic')) {
      final cid =
          intent.params['cid']?.toString() ?? intent.params['id']?.toString();
      final sourceKey = intent.sourceKey;
      if (cid != null && sourceKey != null) {
        final hist = HistoryManager().find(cid, ComicType(sourceKey.hashCode));
        if (hist != null) {
          snapshot = TabProgressSnapshot(
            ep: hist.ep,
            page: hist.page,
            group: hist.group,
          );
        }
      }
    }

    final targetBookmark = TabBookmark(
      intent: intent,
      snapshot: snapshot,
      listQueryIdentity: tab.listQueryIdentity,
    );

    final existingIdx = _bookmarks.indexWhere(
      (b) => !b.hasRemark && isSameBookmarkLocation(b, targetBookmark),
    );
    if (existingIdx >= 0) {
      _bookmarks.removeWhere(
        (b) => !b.hasRemark && isSameBookmarkLocation(b, targetBookmark),
      );
      _persist();
      notifyListeners();
    } else {
      _bookmarks.insert(0, targetBookmark);
      _persist();
      notifyListeners();
    }
  }

  TabBookmark addBookmarkFromTab(TabItem tab, {String? userRemark}) {
    init();
    final intent = tab.effectiveIntent;
    tab.intent ??= intent;

    TabProgressSnapshot? snapshot = tab.captureLatestSnapshot();
    if (snapshot == null && (intent.type == 'reader' || intent.type == 'comic')) {
      final cid =
          intent.params['cid']?.toString() ?? intent.params['id']?.toString();
      final sourceKey = intent.sourceKey;
      if (cid != null && sourceKey != null) {
        final hist = HistoryManager().find(cid, ComicType(sourceKey.hashCode));
        if (hist != null) {
          snapshot = TabProgressSnapshot(
            ep: hist.ep,
            page: hist.page,
            group: hist.group,
          );
        }
      }
    }

    final bookmark = TabBookmark(
      intent: intent,
      snapshot: snapshot,
      userRemark: userRemark,
      listQueryIdentity: tab.listQueryIdentity,
    );
    _bookmarks.insert(0, bookmark);
    _persist();
    notifyListeners();
    return bookmark;
  }

  TabBookmark addBookmarkWithRemark({
    required TabItem tab,
    required String remark,
    TabProgressSnapshot? snapshot,
  }) {
    init();
    final intent = tab.effectiveIntent;
    tab.intent ??= intent;
    final snap = snapshot ?? tab.captureLatestSnapshot();
    final bookmark = TabBookmark(
      intent: intent,
      snapshot: snap,
      userRemark: remark,
      listQueryIdentity: tab.listQueryIdentity,
    );
    _bookmarks.insert(0, bookmark);
    _persist();
    notifyListeners();
    return bookmark;
  }

  void removeBookmark(String id) {
    init();
    _bookmarks.removeWhere((b) => b.id == id);
    _persist();
    notifyListeners();
  }

  void removeBookmarkById(String id) => removeBookmark(id);

  void clearAll() {
    init();
    _bookmarks.clear();
    _persist();
    notifyListeners();
  }

  void _persist() {
    appdata.settings['tabBookmarks'] =
        _bookmarks.map((b) => b.toJson()).toList();
    appdata.saveData(false);
  }
}

class TabHistoryManager with ChangeNotifier {
  static final TabHistoryManager instance = TabHistoryManager._();
  TabHistoryManager._();

  final List<TabHistoryRecord> _records = [];
  List<TabHistoryRecord> get records => List.unmodifiable(_records);

  bool _initialized = false;

  void init() {
    if (_initialized) return;
    _initialized = true;
    final raw = appdata.settings['tabHistoryRecords'];
    if (raw is List) {
      for (final item in raw) {
        try {
          if (item is Map) {
            _records.add(
              TabHistoryRecord.fromJson(Map<String, dynamic>.from(item)),
            );
          }
        } catch (_) {}
      }
    }
  }

  bool get isEnabled =>
      appdata.settings['tabsEnabled'] == true &&
      (appdata.settings['tabHistoryEnabled'] ?? true) == true;

  int get maxCount =>
      ((appdata.settings['tabHistoryMaxCount'] ?? 100) as num).toInt();

  void recordVisit(TabItem? tab) {
    if (!isEnabled || tab == null) return;
    init();
    final intent = tab.effectiveIntent;
    tab.intent ??= intent;

    TabProgressSnapshot? snapshot = tab.captureLatestSnapshot();
    if (snapshot == null && (intent.type == 'reader' || intent.type == 'comic')) {
      final cid =
          intent.params['cid']?.toString() ?? intent.params['id']?.toString();
      final sourceKey = intent.sourceKey;
      if (cid != null && sourceKey != null) {
        final hist = HistoryManager().find(cid, ComicType(sourceKey.hashCode));
        if (hist != null) {
          snapshot = TabProgressSnapshot(
            ep: hist.ep,
            page: hist.page,
            group: hist.group,
          );
        }
      }
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    if (_records.isNotEmpty) {
      final latest = _records.first;
      if (_matchesIntent(latest.intent, intent)) {
        latest.visitedAt = now;
        if (snapshot != null) {
          _records[0] = TabHistoryRecord(
            id: latest.id,
            intent: latest.intent,
            snapshot: snapshot,
            visitedAt: now,
          );
        }
        _persist();
        notifyListeners();
        return;
      }
    }

    final oldIdx = _records.indexWhere((r) => _matchesIntent(r.intent, intent));
    if (oldIdx >= 0) {
      _records.removeAt(oldIdx);
    }

    _records.insert(
      0,
      TabHistoryRecord(
        intent: intent,
        snapshot: snapshot,
        visitedAt: now,
      ),
    );

    while (_records.length > maxCount) {
      _records.removeLast();
    }

    _persist();
    notifyListeners();
  }

  void removeRecord(String id) {
    init();
    _records.removeWhere((r) => r.id == id);
    _persist();
    notifyListeners();
  }

  void clearAll() {
    init();
    _records.clear();
    _persist();
    notifyListeners();
  }

  void _persist() {
    appdata.settings['tabHistoryRecords'] =
        _records.map((r) => r.toJson()).toList();
    appdata.saveData(false);
  }

  bool _matchesIntent(TabIntent a, TabIntent b) {
    if (a.type != b.type) return false;
    if (a.type == 'comic' || a.type == 'reader') {
      final aId = (a.params['id'] ?? a.params['cid'])?.toString();
      final bId = (b.params['id'] ?? b.params['cid'])?.toString();
      return a.sourceKey == b.sourceKey && aId != null && aId == bId;
    }
    if (a.type == 'search') {
      return a.sourceKey == b.sourceKey &&
          a.params['text']?.toString() == b.params['text']?.toString() &&
          a.params['options']?.toString() == b.params['options']?.toString();
    }
    if (a.type == 'agg_search') {
      return a.params['keyword']?.toString() == b.params['keyword']?.toString();
    }
    if (a.type == 'category') {
      return a.sourceKey == b.sourceKey &&
          a.params['categoryKey']?.toString() ==
              b.params['categoryKey']?.toString() &&
          a.params['category']?.toString() ==
              b.params['category']?.toString() &&
          a.params['param']?.toString() ==
              b.params['param']?.toString() &&
          a.params['options']?.toString() ==
              b.params['options']?.toString();
    }
    return a.title == b.title;
  }
}

class TabClosedHistoryManager with ChangeNotifier {
  static final TabClosedHistoryManager instance = TabClosedHistoryManager._();
  TabClosedHistoryManager._();

  final List<TabClosedRecord> _records = [];
  List<TabClosedRecord> get records => List.unmodifiable(_records);

  final Set<String> _restoringIds = {};
  bool isRestoring(String id) => _restoringIds.contains(id);
  void markRestoring(String id) => _restoringIds.add(id);
  void unmarkRestoring(String id) => _restoringIds.remove(id);

  bool _initialized = false;

  void init() {
    if (_initialized) return;
    _initialized = true;
    final raw = appdata.settings['tabClosedHistoryRecords'];
    if (raw is List) {
      for (final item in raw) {
        try {
          if (item is Map) {
            _records.add(
              TabClosedRecord.fromJson(Map<String, dynamic>.from(item)),
            );
          }
        } catch (_) {}
      }
    }
  }

  int get maxCount =>
      ((appdata.settings['tabClosedHistoryMaxCount'] ?? 30) as num).toInt();

  void recordClosedTab(TabItem tab, {required String paneName}) {
    init();
    final intent = tab.effectiveIntent;
    tab.intent ??= intent;

    TabProgressSnapshot? snapshot = tab.captureLatestSnapshot();
    if (snapshot == null && (intent.type == 'reader' || intent.type == 'comic')) {
      final cid =
          intent.params['cid']?.toString() ?? intent.params['id']?.toString();
      final sourceKey = intent.sourceKey ?? intent.params['sourceKey']?.toString();
      if (cid != null && sourceKey != null) {
        final hist = HistoryManager().find(cid, ComicType(sourceKey.hashCode));
        if (hist != null) {
          snapshot = TabProgressSnapshot(
            ep: hist.ep,
            page: hist.page,
            group: hist.group,
          );
        }
      }
    }

    final record = TabClosedRecord(
      intent: intent,
      snapshot: snapshot,
      targetPane: paneName,
      listQueryIdentity: tab.listQueryIdentity,
      groupId: tab.groupId,
      lastActivatedAt: tab.lastActivatedAt,
    );
    _records.insert(0, record);
    while (_records.length > maxCount) {
      _records.removeLast();
    }
    _persist();
    notifyListeners();
  }

  void removeRecord(String id) {
    init();
    _records.removeWhere((r) => r.id == id);
    _restoringIds.remove(id);
    _persist();
    notifyListeners();
  }

  void clearAll() {
    init();
    _records.clear();
    _restoringIds.clear();
    _persist();
    notifyListeners();
  }

  void _persist() {
    appdata.settings['tabClosedHistoryRecords'] =
        _records.map((r) => r.toJson()).toList();
    appdata.saveData(false);
  }

  /// Syncs in-memory records into settings without persisting (delete
  /// transaction owns the single atomic write).
  void syncSettingsInternal() {
    appdata.settings['tabClosedHistoryRecords'] =
        _records.map((r) => r.toJson()).toList();
  }

  void notifyRecordsChanged() => notifyListeners();

  @visibleForTesting
  void resetForTesting() {
    _records.clear();
    _restoringIds.clear();
    _initialized = false;
  }
}

bool isHomeTabItem(TabItem tab) {
  final intent = tab.effectiveIntent;
  return tab.id == 'single_home' ||
      tab.id == 'left_home' ||
      tab.id == 'right_home' ||
      intent.type == 'home' ||
      (intent.type == 'new_tab' && intent.params.isEmpty);
}

class UnrecoverableTabPlaceholder extends StatelessWidget {
  const UnrecoverableTabPlaceholder({super.key, required this.tab});

  final TabItem tab;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              tab.icon ?? Icons.tab,
              size: 48,
              color: theme.colorScheme.outline,
            ),
            const SizedBox(height: 16),
            Text(
              tab.title.isNotEmpty ? tab.title : 'Page'.tl,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              "Unable to restore this tab's content".tl,
              style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class TabItem {
  TabItem({
    String? id,
    required this.title,
    this.subtitle,
    this.cover,
    this.icon,
    Widget? initialWidget,
    this.pageBuilder,
    GlobalKey<NavigatorState>? navigatorKey,
    GlobalKey? repaintBoundaryKey,
    NaviObserver? observer,
    FocusScopeNode? focusScopeNode,
    this.onClosed,
    this.autoHideTabBar = false,
    this.intent,
    TabProgressSnapshot? progressSnapshot,
    this.historySyncUnlocked = true,
    this.isHydrated = true,
    this.originPane,
    ComicDetails? cachedComicDetails,
    String? cachedComicIdentity,
    this.onReaderInitialized,
    String? listCacheEntryId,
    this.listQueryIdentity,
    this.desktopId,
    this.groupId,
    this.lastActivatedAt,
  })  : id = id ?? const Uuid().v4(),
        initialWidget = initialWidget ?? const SizedBox.shrink(),
        navigatorKey = navigatorKey ?? GlobalKey<NavigatorState>(),
        repaintBoundaryKey = repaintBoundaryKey ?? GlobalKey(),
        observer = observer ?? NaviObserver(),
        focusScopeNode = focusScopeNode ?? FocusScopeNode(),
        toolbarOpen = ValueNotifier<bool>(false),
        cachedComicIdentity = cachedComicIdentity ??
            (cachedComicDetails != null
                ? '${cachedComicDetails.sourceKey}_${cachedComicDetails.id}'
                : null),
        _cachedComicDetails = cachedComicDetails,
        _progressSnapshot = progressSnapshot,
        _listCacheEntryId = listCacheEntryId;

  final String id;
  String title;
  String? subtitle;
  final String? cover;
  IconData? icon;
  final Widget initialWidget;
  final Widget Function(BuildContext context, TabItem tab)? pageBuilder;
  final GlobalKey<NavigatorState> navigatorKey;
  final GlobalKey repaintBoundaryKey;
  final NaviObserver observer;
  late final List<NavigatorObserver> navigatorObservers = <NavigatorObserver>[
    observer,
  ];
  final FocusScopeNode focusScopeNode;
  VoidCallback? onClosed;
  final bool autoHideTabBar;
  final ValueNotifier<bool> toolbarOpen;
  TabIntent? intent;
  TabProgressSnapshot? _progressSnapshot;
  TabProgressSnapshot? get progressSnapshot => _progressSnapshot;
  set progressSnapshot(TabProgressSnapshot? value) {
    if (_progressSnapshot == value) return;
    _progressSnapshot = value;
    TabSessionManager.instance.notifyTabProgressChanged(this);
  }

  void setInternalProgressSnapshot(TabProgressSnapshot? value) {
    _progressSnapshot = value;
  }

  bool get isHome => isHomeTabItem(this);

  bool historySyncUnlocked;
  bool isHydrated;
  String? originPane; // 'left' | 'right'
  String? desktopId;
  bool isClosed = false;

  String? cachedComicIdentity;
  ComicDetails? _cachedComicDetails;
  String? _listCacheEntryId;
  String? get listCacheEntryId => _listCacheEntryId;
  set listCacheEntryId(String? value) {
    if (_listCacheEntryId == value) return;
    _listCacheEntryId = value;
    TabSessionManager.instance.notifyTabCacheUpdated(this);
  }
  void setInternalListCacheEntryId(String? value) => _listCacheEntryId = value;

  String? listQueryIdentity;

  /// Local-only custom group assignment; null = ungrouped (Phase 1C-1).
  String? groupId;
  int? lastActivatedAt;
  ComicDetails? get cachedComicDetails => _cachedComicDetails;
  set cachedComicDetails(ComicDetails? details) {
    _cachedComicDetails = details;
    if (details != null) {
      cachedComicIdentity = '${details.sourceKey}_${details.id}';
    } else {
      cachedComicIdentity = null;
    }
  }

  Future<Res<ComicDetails>>? pendingComicInfoFuture;
  String? pendingComicIdentity;
  int pendingComicGeneration = 0;

  VoidCallback? onReaderInitialized;

  Widget buildWidget(BuildContext context) {
    if (pageBuilder != null) {
      return pageBuilder!(context, this);
    }
    if (initialWidget is SizedBox &&
        (initialWidget as SizedBox).width == 0.0 &&
        (initialWidget as SizedBox).height == 0.0) {
      return UnrecoverableTabPlaceholder(tab: this);
    }
    return initialWidget;
  }

  Object? _snapshotOwner;
  TabProgressSnapshot? Function()? _snapshotCallback;

  void registerSnapshotCapture(
    Object owner,
    TabProgressSnapshot? Function() callback,
  ) {
    _snapshotOwner = owner;
    _snapshotCallback = callback;
  }

  void unregisterSnapshotCapture(Object owner) {
    if (identical(_snapshotOwner, owner)) {
      _snapshotOwner = null;
      _snapshotCallback = null;
    }
  }

  bool get hasSnapshotCapture => _snapshotCallback != null;

  TabProgressSnapshot? captureLatestSnapshot({bool notify = true}) {
    if (_snapshotCallback != null) {
      try {
        final snap = _snapshotCallback!();
        if (snap != null) {
          if (notify) {
            progressSnapshot = snap;
          } else {
            setInternalProgressSnapshot(snap);
          }
          return snap;
        }
      } catch (e, st) {
        Log.error(
          'TabItem',
          'Failed to capture snapshot for tab $id: $e\n$st',
        );
      }
    }
    return progressSnapshot;
  }

  bool matchesComic(String sourceKey, String cid) {
    if (intent != null && intent!.matchesComic(sourceKey, cid)) return true;
    final prefixA = 'comic_${sourceKey}_$cid';
    final prefixB = 'reader_${sourceKey}_$cid';
    final alt = '$cid@$sourceKey';
    return id == prefixA || id == prefixB || id == alt;
  }

  TabIntent get effectiveIntent {
    if (intent != null) return intent!;
    if (id == 'single_home' || id == 'left_home' || id == 'home') {
      return TabIntent(type: 'home', title: title.isNotEmpty ? title : 'Home');
    }
    if (id == 'search_page') {
      return TabIntent(
        type: 'nav_page',
        title: title.isNotEmpty ? title : 'Search',
        params: const {'page': 'search_page'},
      );
    }
    if (id == 'settings_page') {
      return TabIntent(
        type: 'nav_page',
        title: title.isNotEmpty ? title : 'Settings',
        params: const {'page': 'settings_page'},
      );
    }
    if (id.startsWith('nav_page_')) {
      final idx = int.tryParse(id.replaceFirst('nav_page_', '')) ?? 0;
      return TabIntent(
        type: 'nav_page',
        title: title,
        params: {'navIndex': idx, 'page': id},
      );
    }
    if (id.startsWith('agg_search_')) {
      final kw = id.replaceFirst('agg_search_', '');
      return TabIntent(
        type: 'agg_search',
        title: title,
        params: {'keyword': kw},
      );
    }
    if (id.startsWith('comic_')) {
      for (final src in ComicSource.all()) {
        final prefix = 'comic_${src.key}_';
        if (id.startsWith(prefix)) {
          final cId = id.substring(prefix.length);
          return TabIntent(
            type: 'comic',
            title: title,
            sourceKey: src.key,
            cover: cover,
            params: {'id': cId, 'sourceKey': src.key},
          );
        }
      }
      final parts = id.split('_');
      if (parts.length >= 3) {
        final sKey = parts[1];
        final cId = parts.sublist(2).join('_');
        return TabIntent(
          type: 'comic',
          title: title,
          sourceKey: sKey,
          cover: cover,
          params: {'id': cId, 'sourceKey': sKey},
        );
      }
    }
    if (id.startsWith('reader_')) {
      for (final src in ComicSource.all()) {
        final prefix = 'reader_${src.key}_';
        if (id.startsWith(prefix)) {
          final cId = id.substring(prefix.length);
          return TabIntent(
            type: 'reader',
            title: title,
            subtitle: subtitle,
            sourceKey: src.key,
            cover: cover,
            params: {'cid': cId, 'id': cId, 'sourceKey': src.key},
          );
        }
      }
      final parts = id.split('_');
      if (parts.length >= 3) {
        final sKey = parts[1];
        final cId = parts.sublist(2).join('_');
        return TabIntent(
          type: 'reader',
          title: title,
          subtitle: subtitle,
          sourceKey: sKey,
          cover: cover,
          params: {'cid': cId, 'id': cId, 'sourceKey': sKey},
        );
      }
    }
    return TabIntent(
      type: 'custom',
      title: title,
      subtitle: subtitle,
      cover: cover,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is TabItem && id == other.id);

  @override
  int get hashCode => id.hashCode;
}

class TabPaneController extends ChangeNotifier {
  TabPaneController({
    List<TabItem>? initialTabs,
    String name = 'pane',
    this.desktopId,
  }) : _name = name {
    if (initialTabs != null && initialTabs.isNotEmpty) {
      for (final tab in initialTabs) {
        if (desktopId != null) {
          tab.desktopId = desktopId;
        }
      }
      tabs.addAll(initialTabs);
      _history.add(tabs[0].id);
    }
  }

  static bool Function(String desktopId)? desktopAliveCheck;
  static int Function() nowMsProvider =
      () => DateTime.now().millisecondsSinceEpoch;
  static void markActivated(TabItem? tab, {int? nowMs}) {
    if (tab == null || tab.isHome) return;
    tab.lastActivatedAt = nowMs ?? nowMsProvider();
  }

  final String _name;
  String get name => _name;
  String? desktopId;

  final List<TabItem> tabs = [];
  int activeIndex = 0;
  bool isOverviewOpen = false;
  bool _suppressHydration = false;
  bool get isHydrationSuppressed => _suppressHydration;
  bool _disposed = false;
  bool get isDisposed => _disposed;
  bool _pendingHydrationNotify = false;
  int _topologyRevision = 0;
  int get topologyRevision => _topologyRevision;

  final List<String> _history = [];

  @override
  void dispose() {
    _disposed = true;
    _pendingHydrationNotify = false;
    super.dispose();
  }

  void performBatchOperation(void Function() action) {
    final wasSuppressed = _suppressHydration;
    _suppressHydration = true;
    try {
      action();
    } finally {
      _suppressHydration = wasSuppressed;
    }
    _topologyRevision++;
    if (!_disposed) {
      notifyListeners();
    }
    if (!wasSuppressed && !_disposed) {
      TabSessionManager.instance.notifyTopologyChanged(this);
    }
  }

  void ensureActiveTabHydrated() {
    if (_disposed || _suppressHydration) return;
    final current = activeTab;
    if (current == null || current.isClosed || current.isHydrated) return;

    current.isHydrated = true;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_pendingHydrationNotify) return;
      _pendingHydrationNotify = true;
      final boundDesktopId = desktopId;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _pendingHydrationNotify = false;
        if (_disposed || _suppressHydration || current.isClosed) return;
        if (boundDesktopId != null &&
            !(desktopAliveCheck?.call(boundDesktopId) ?? true)) {
          return;
        }
        notifyListeners();
      });
      return;
    }
    notifyListeners();
  }

  void _recordHistory(String id) {
    _history.remove(id);
    _history.add(id);
  }

  TabItem? get activeTab =>
      (tabs.isNotEmpty && activeIndex >= 0 && activeIndex < tabs.length)
          ? tabs[activeIndex]
          : null;

  void openOverview() {
    if (!isOverviewOpen) {
      if (activeTab != null) {
        TabSnapshotManager.instance.captureTab(
          activeTab!,
          desktopId: desktopId,
        );
      }
      isOverviewOpen = true;
      notifyListeners();
    }
  }

  void closeOverview() {
    if (isOverviewOpen) {
      isOverviewOpen = false;
      notifyListeners();
    }
  }

  void toggleOverview() {
    if (!isOverviewOpen && activeTab != null) {
      TabSnapshotManager.instance.captureTab(
        activeTab!,
        desktopId: desktopId,
      );
    }
    isOverviewOpen = !isOverviewOpen;
    notifyListeners();
  }

  void addTab(TabItem tab, {bool activate = true, bool notify = true}) {
    if (desktopId != null) {
      tab.desktopId = desktopId;
    }
    final existingIndex = tabs.indexWhere((t) => t.id == tab.id);
    if (existingIndex >= 0) {
      if (activate) {
        final changed = activeIndex != existingIndex;
        activeIndex = existingIndex;
        _recordHistory(tab.id);
        if (changed) markActivated(tabs[existingIndex]);
        TabHistoryManager.instance.recordVisit(tab);
        ensureActiveTabHydrated();
        if (notify) {
          if (changed) _topologyRevision++;
          notifyListeners();
          if (!_suppressHydration) {
            TabSessionManager.instance.notifyTopologyChanged(this);
          }
        }
      }
      return;
    }

    tabs.add(tab);
    if (activate) {
      activeIndex = tabs.length - 1;
      if (notify) {
        _recordHistory(tab.id);
        markActivated(tab);
        TabHistoryManager.instance.recordVisit(tab);
      }
      if (!tab.isHydrated) {
        if (notify) {
          ensureActiveTabHydrated();
        } else {
          tab.isHydrated = true;
        }
      }
    }
    if (notify) {
      _topologyRevision++;
      notifyListeners();
      if (!_suppressHydration) {
        TabSessionManager.instance.notifyTopologyChanged(this);
      }
    }
  }

  void replaceTab(
    String id,
    TabItem replacement, {
    bool activate = true,
    bool notify = true,
  }) {
    if (desktopId != null) {
      replacement.desktopId = desktopId;
    }
    final index = tabs.indexWhere((tab) => tab.id == id);
    if (index >= 0 && replacement.groupId == null) {
      // Replacement inherits the replaced tab's group unless explicitly set.
      replacement.groupId = tabs[index].groupId;
    }
    if (index >= 0 && replacement.lastActivatedAt == null) {
      replacement.lastActivatedAt = tabs[index].lastActivatedAt;
    }
    if (index < 0) {
      addTab(replacement, activate: activate, notify: notify);
      return;
    }

    _history.remove(id);
    tabs[index] = replacement;
    if (activate) {
      activeIndex = index;
      if (notify) {
        _recordHistory(replacement.id);
        markActivated(replacement);
        TabHistoryManager.instance.recordVisit(replacement);
      }
      if (!replacement.isHydrated) {
        if (notify) {
          ensureActiveTabHydrated();
        } else {
          replacement.isHydrated = true;
        }
      }
    }
    if (notify) {
      _topologyRevision++;
      notifyListeners();
      if (!_suppressHydration) {
        TabSessionManager.instance.notifyTopologyChanged(this);
      }
    }
  }

  /// Notify listeners + persist session after an external mutation
  /// of tab fields (Stage I-1 decision B marking tabs idle).
  void markTabsChangedExternally() {
    _topologyRevision++;
    notifyListeners();
    if (!_suppressHydration) {
      TabSessionManager.instance.notifyTopologyChanged(this);
    }
  }

  void selectTab(int index, {bool refreshActivation = false}) {
    if (index >= 0 && index < tabs.length && index != activeIndex) {
      activeIndex = index;
      _recordHistory(tabs[index].id);
      markActivated(tabs[index]);
      TabHistoryManager.instance.recordVisit(tabs[index]);
      ensureActiveTabHydrated();
      _topologyRevision++;
      notifyListeners();
      if (!_suppressHydration) {
        TabSessionManager.instance.notifyTopologyChanged(this);
      }
    } else if (index >= 0 && index < tabs.length && index == activeIndex) {
      // Default same-index select never refreshes lastActivatedAt
      // (tab_last_activated_test); explicit activation from the
      // overview passes refreshActivation to revive a timed-out tab.
      if (refreshActivation) {
        markActivated(tabs[index]);
        // Stage I-2: refreshed timestamp must persist/notify so idle
        // surfaces drop the tab immediately.
        notifyListeners();
        if (!_suppressHydration) {
          TabSessionManager.instance.notifyTopologyChanged(this);
        }
      }
      ensureActiveTabHydrated();
    }
  }

  void insertTab(int index, TabItem tab, {bool activate = true}) {
    if (desktopId != null) {
      tab.desktopId = desktopId;
    }
    final existingIndex = tabs.indexWhere((t) => t.id == tab.id);
    if (existingIndex >= 0) {
      if (activate) {
        final changed = activeIndex != existingIndex;
        activeIndex = existingIndex;
        _recordHistory(tab.id);
        if (changed) markActivated(tabs[existingIndex]);
        TabHistoryManager.instance.recordVisit(tab);
        ensureActiveTabHydrated();
        if (changed) _topologyRevision++;
        notifyListeners();
        if (!_suppressHydration) {
          TabSessionManager.instance.notifyTopologyChanged(this);
        }
      }
      return;
    }

    final targetIndex = index.clamp(0, tabs.length);
    tabs.insert(targetIndex, tab);
    if (activate) {
      activeIndex = targetIndex;
      _recordHistory(tab.id);
      markActivated(tab);
      TabHistoryManager.instance.recordVisit(tab);
      ensureActiveTabHydrated();
    } else if (targetIndex <= activeIndex) {
      activeIndex++;
    }
    _topologyRevision++;
    notifyListeners();
    if (!_suppressHydration) {
      TabSessionManager.instance.notifyTopologyChanged(this);
    }
  }

  void closeTab(int index, {bool recordClosedHistory = true}) {
    if (index < 0 || index >= tabs.length) return;

    final isCurrent = index == activeIndex;
    final tab = tabs.removeAt(index);
    tab.isClosed = true;
    _history.remove(tab.id);
    TabSnapshotManager.instance.unregisterTab(
      tab.id,
      desktopId: desktopId ?? tab.desktopId,
    );

    if (recordClosedHistory) {
      final intent = tab.effectiveIntent;
      final isPlaceholder = tab.id == 'single_home' ||
          tab.id == 'left_home' ||
          intent.type == 'home' ||
          (intent.type == 'new_tab' && intent.params.isEmpty);
      if (!isPlaceholder) {
        TabClosedHistoryManager.instance.recordClosedTab(
          tab,
          paneName: _name,
        );
      }
    }

    tab.onClosed?.call();

    if (tabs.isEmpty) {
      activeIndex = 0;
    } else if (isCurrent) {
      int? targetIndex;
      for (var i = _history.length - 1; i >= 0; i--) {
        final histId = _history[i];
        final found = tabs.indexWhere((t) => t.id == histId);
        if (found >= 0) {
          targetIndex = found;
          break;
        }
      }
      if (targetIndex != null) {
        activeIndex = targetIndex;
      } else {
        if (activeIndex >= tabs.length) {
          activeIndex = tabs.length - 1;
        }
      }
    } else {
      if (index < activeIndex) {
        activeIndex--;
      }
    }
    if (isCurrent && tabs.isNotEmpty) markActivated(activeTab);
    ensureActiveTabHydrated();
    _topologyRevision++;
    notifyListeners();
    if (!_suppressHydration) {
      TabSessionManager.instance.notifyTopologyChanged(this);
    }
  }

  void reorderTab(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= tabs.length) return;
    if (newIndex < 0 || newIndex >= tabs.length) return;
    if (oldIndex == newIndex) return;

    final currentTab = activeTab;
    final tab = tabs.removeAt(oldIndex);
    tabs.insert(newIndex, tab);

    if (currentTab != null) {
      activeIndex = tabs.indexOf(currentTab);
    }
    _topologyRevision++;
    notifyListeners();
    if (!_suppressHydration) {
      TabSessionManager.instance.notifyTopologyChanged(this);
    }
  }

  void swapTab(int i, int j) {
    if (i < 0 || i >= tabs.length) return;
    if (j < 0 || j >= tabs.length) return;
    if (i == j) return;

    final currentTab = activeTab;
    final temp = tabs[i];
    tabs[i] = tabs[j];
    tabs[j] = temp;

    if (currentTab != null) {
      activeIndex = tabs.indexOf(currentTab);
    }
    _topologyRevision++;
    notifyListeners();
    if (!_suppressHydration) {
      TabSessionManager.instance.notifyTopologyChanged(this);
    }
  }

  void moveTabTo(
    TabPaneController targetController,
    TabItem tab, {
    bool activate = true,
    bool allowCrossDesktop = false,
  }) {
    if (!allowCrossDesktop &&
        desktopId != null &&
        targetController.desktopId != null &&
        desktopId != targetController.desktopId) {
      return;
    }
    if (tab.isHome) return;
    tab.captureLatestSnapshot();
    final srcIndex = tabs.indexWhere((t) => t.id == tab.id);
    if (srcIndex < 0) return;

    if (targetController.name == 'left') {
      tab.originPane = 'left';
    } else if (targetController.name == 'right') {
      tab.originPane = 'right';
    }

    final isCurrent = srcIndex == activeIndex;
    tabs.removeAt(srcIndex);
    _history.remove(tab.id);

    if (tabs.isEmpty) {
      activeIndex = 0;
    } else if (isCurrent) {
      int? targetIndex;
      for (var i = _history.length - 1; i >= 0; i--) {
        final histId = _history[i];
        final found = tabs.indexWhere((t) => t.id == histId);
        if (found >= 0) {
          targetIndex = found;
          break;
        }
      }
      if (targetIndex != null) {
        activeIndex = targetIndex;
      } else {
        if (activeIndex >= tabs.length) {
          activeIndex = tabs.length - 1;
        }
      }
    } else {
      if (srcIndex < activeIndex) {
        activeIndex--;
      }
    }
    _topologyRevision++;
    notifyListeners();
    if (!_suppressHydration) {
      TabSessionManager.instance.notifyTopologyChanged(this);
    }

    if (isCurrent && tabs.isNotEmpty) markActivated(activeTab);
    targetController.addTab(tab, activate: activate);
  }
}

class TabItemScope extends InheritedWidget {
  const TabItemScope({
    super.key,
    required this.tab,
    required super.child,
  });

  final TabItem tab;

  static TabItem? of(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<TabItemScope>()?.tab;
  }

  @override
  bool updateShouldNotify(covariant TabItemScope oldWidget) {
    return tab != oldWidget.tab;
  }
}

class TabSessionEntry {
  TabSessionEntry({
    required this.id,
    required this.intent,
    this.snapshot,
    this.originPane,
    this.listCacheEntryId,
    this.listQueryIdentity,
    this.groupId,
    this.lastActivatedAt,
  });

  final String id;
  final TabIntent intent;
  final TabProgressSnapshot? snapshot;
  final String? originPane;
  final String? listCacheEntryId;
  final String? listQueryIdentity;

  /// Local-only custom group assignment (Phase 1C-1).
  final String? groupId;
  final int? lastActivatedAt;

  TabSessionEntry copyWithGroupId(String? groupId) => TabSessionEntry(
    id: id,
    intent: intent,
    snapshot: snapshot,
    originPane: originPane,
    listCacheEntryId: listCacheEntryId,
    listQueryIdentity: listQueryIdentity,
    groupId: groupId,
    lastActivatedAt: lastActivatedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'intent': intent.toJson(),
    if (snapshot != null) 'snapshot': snapshot!.toJson(),
    if (originPane != null) 'originPane': originPane,
    if (listQueryIdentity != null) 'listQueryIdentity': listQueryIdentity,
    if (groupId != null) 'groupId': groupId,
    if (lastActivatedAt != null) 'lastActivatedAt': lastActivatedAt,
  };

  factory TabSessionEntry.fromJson(Map<String, dynamic> json) => TabSessionEntry(
    id: json['id'] as String? ?? '',
    intent: TabIntent.fromJson(
      Map<String, dynamic>.from(json['intent'] as Map),
    ),
    snapshot: json['snapshot'] != null
        ? TabProgressSnapshot.fromJson(
            Map<String, dynamic>.from(json['snapshot'] as Map),
          )
        : null,
    originPane: json['originPane'] as String?,
    listCacheEntryId: json['listCacheEntryId'] as String?,
    listQueryIdentity: json['listQueryIdentity'] as String?,
    groupId: json['groupId'] as String?,
    lastActivatedAt: parseLastActivatedAt(json['lastActivatedAt']),
  );
}

class TabPaneSessionData {
  TabPaneSessionData({
    required this.paneName,
    required this.activeIndex,
    this.activeTabId,
    required this.isHomeActive,
    required this.tabs,
  });

  final String paneName;
  final int activeIndex;
  final String? activeTabId;
  final bool isHomeActive;
  final List<TabSessionEntry> tabs;

  /// Returns a copy with [groupId] cleared from every entry that
  /// referenced it (Phase 1C-1 delete transaction), or this if unchanged.
  TabPaneSessionData withoutGroup(String groupId) {
    if (!tabs.any((t) => t.groupId == groupId)) return this;
    return TabPaneSessionData(
      paneName: paneName,
      activeIndex: activeIndex,
      activeTabId: activeTabId,
      isHomeActive: isHomeActive,
      tabs: tabs
          .map((t) => t.groupId == groupId ? t.copyWithGroupId(null) : t)
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
    'paneName': paneName,
    'activeIndex': activeIndex,
    if (activeTabId != null) 'activeTabId': activeTabId,
    'isHomeActive': isHomeActive,
    'tabs': tabs.map((t) => t.toJson()).toList(),
  };

  factory TabPaneSessionData.fromJson(Map<String, dynamic> json) =>
      TabPaneSessionData(
        paneName: json['paneName'] as String? ?? 'single',
        activeIndex: (json['activeIndex'] as num?)?.toInt() ?? 0,
        activeTabId: json['activeTabId'] as String?,
        isHomeActive: json['isHomeActive'] as bool? ?? false,
        tabs: (json['tabs'] as List? ?? const [])
            .whereType<Map>()
            .map((m) => TabSessionEntry.fromJson(Map<String, dynamic>.from(m)))
            .toList(),
      );
}

class TabWorkingSession {
  static const int currentVersion = 1;

  TabWorkingSession({
    this.version = currentVersion,
    int? updatedAt,
    required this.isDualPane,
    this.tabletTabMode = 'bothPanes',
    this.singlePane,
    this.leftPane,
    this.rightPane,
    this.lastLeftActiveTabId,
    this.lastRightActiveTabId,
  }) : updatedAt = updatedAt ?? DateTime.now().millisecondsSinceEpoch;

  final int version;
  final int updatedAt;
  final bool isDualPane;
  final String tabletTabMode;
  final TabPaneSessionData? singlePane;
  final TabPaneSessionData? leftPane;
  final TabPaneSessionData? rightPane;
  final String? lastLeftActiveTabId;
  final String? lastRightActiveTabId;

  bool get hasEffectiveBusinessTabs =>
      (singlePane?.tabs.isNotEmpty ?? false) ||
      (leftPane?.tabs.isNotEmpty ?? false) ||
      (rightPane?.tabs.isNotEmpty ?? false);

  Map<String, dynamic> toJson() => {
    'version': version,
    'updatedAt': updatedAt,
    'isDualPane': isDualPane,
    'tabletTabMode': tabletTabMode,
    if (singlePane != null) 'singlePane': singlePane!.toJson(),
    if (leftPane != null) 'leftPane': leftPane!.toJson(),
    if (rightPane != null) 'rightPane': rightPane!.toJson(),
    if (lastLeftActiveTabId != null) 'lastLeftActiveTabId': lastLeftActiveTabId,
    if (lastRightActiveTabId != null)
      'lastRightActiveTabId': lastRightActiveTabId,
  };

  static TabWorkingSession? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    try {
      final ver = json['version'];
      if (ver != currentVersion) {
        Log.warning('TabWorkingSession', 'Unsupported session version: $ver');
        return null;
      }
      return TabWorkingSession(
        version: (ver as num).toInt(),
        updatedAt: (json['updatedAt'] as num?)?.toInt(),
        isDualPane: json['isDualPane'] as bool? ?? false,
        tabletTabMode: json['tabletTabMode'] as String? ?? 'bothPanes',
        singlePane: json['singlePane'] is Map
            ? TabPaneSessionData.fromJson(
                Map<String, dynamic>.from(json['singlePane'] as Map),
              )
            : null,
        leftPane: json['leftPane'] is Map
            ? TabPaneSessionData.fromJson(
                Map<String, dynamic>.from(json['leftPane'] as Map),
              )
            : null,
        rightPane: json['rightPane'] is Map
            ? TabPaneSessionData.fromJson(
                Map<String, dynamic>.from(json['rightPane'] as Map),
              )
            : null,
        lastLeftActiveTabId: json['lastLeftActiveTabId'] as String?,
        lastRightActiveTabId: json['lastRightActiveTabId'] as String?,
      );
    } catch (e, st) {
      Log.error('TabWorkingSession', 'Failed to parse session json: $e\n$st');
      return null;
    }
  }
}

typedef TabControllerProvider = TabPaneController? Function();
typedef TabFactoryCallback = TabItem? Function(
  TabIntent intent, {
  String? tabId,
  TabProgressSnapshot? snapshot,
  bool isRestored,
  bool hydrateImmediately,
  String? originPane,
  String? listCacheEntryId,
  String? listQueryIdentity,
});

class TabSessionManager with ChangeNotifier {
  static final TabSessionManager instance = TabSessionManager._();
  TabSessionManager._();

  static TabControllerProvider? singleControllerProvider;
  static TabControllerProvider? leftControllerProvider;
  static TabControllerProvider? rightControllerProvider;
  static bool Function()? isDualPaneProvider;
  static String Function()? tabletTabModeProvider;
  static TabFactoryCallback? tabFactory;

  static bool Function()? isMultiDesktopSessionActiveProvider;
  static bool Function()? hasLegacyControllerOverridesProvider;
  static void Function(TabPaneController? controller)?
      onMultiDesktopTopologyChanged;
  static void Function(TabItem tab)? onMultiDesktopProgressChanged;
  static void Function(TabItem tab)? onMultiDesktopCacheUpdated;
  static Future<void> Function()? onMultiDesktopFlushSave;

  bool get _shouldDelegateToMultiDesktop =>
      (isMultiDesktopSessionActiveProvider?.call() ?? false) &&
      !(hasLegacyControllerOverridesProvider?.call() ?? false);

  bool isWritingProtected = true;
  bool isRestoring = false;
  bool _hasBusinessActivity = false;
  int completedSaveCount = 0;

  bool get hasRestorableLastSession {
    final rawLast = appdata.tabLastSession;
    if (rawLast == null) return false;
    final session = TabWorkingSession.fromJson(rawLast);
    return session?.hasEffectiveBusinessTabs == true;
  }

  bool hasHandledLaunch = false;
  bool _isHandlingLaunch = false;
  bool get isHandlingLaunch => _isHandlingLaunch;

  String? lastLeftActiveTabId;
  String? lastRightActiveTabId;

  Timer? _topologyTimer;
  Timer? _progressTimer;

  int _saveSequence = 0;
  Future<void>? _saveQueue;

  void resetForTest({
    bool isWritingProtected = true,
    bool isRestoring = false,
    bool hasBusinessActivity = false,
  }) {
    _topologyTimer?.cancel();
    _topologyTimer = null;
    _progressTimer?.cancel();
    _progressTimer = null;
    this.isWritingProtected = isWritingProtected;
    this.isRestoring = isRestoring;
    _hasBusinessActivity = hasBusinessActivity;
    completedSaveCount = 0;
    lastLeftActiveTabId = null;
    lastRightActiveTabId = null;
    _saveSequence = 0;
    _saveQueue = null;
    hasHandledLaunch = false;
    _isHandlingLaunch = false;
  }

  bool isWorkspaceController(TabPaneController? controller) {
    if (controller == null) return false;
    final single = singleControllerProvider?.call();
    if (single != null && identical(single, controller)) return true;
    final left = leftControllerProvider?.call();
    if (left != null && identical(left, controller)) return true;
    final right = rightControllerProvider?.call();
    if (right != null && identical(right, controller)) return true;
    return false;
  }

  bool isWorkspaceTab(TabItem tab) {
    final single = singleControllerProvider?.call();
    if (single != null && single.tabs.any((t) => identical(t, tab))) return true;
    final left = leftControllerProvider?.call();
    if (left != null && left.tabs.any((t) => identical(t, tab))) return true;
    final right = rightControllerProvider?.call();
    if (right != null && right.tabs.any((t) => identical(t, tab))) return true;
    return false;
  }

  void notifyTopologyChanged([TabPaneController? controller]) {
    if (_shouldDelegateToMultiDesktop) {
      onMultiDesktopTopologyChanged?.call(controller);
      return;
    }
    if (isWritingProtected || isRestoring) return;
    if (controller != null && !isWorkspaceController(controller)) return;
    _hasBusinessActivity = true;
    _progressTimer?.cancel();
    _progressTimer = null;
    _topologyTimer?.cancel();
    _topologyTimer = Timer(const Duration(milliseconds: 200), () {
      flushSave();
    });
  }

  void notifyTabProgressChanged(TabItem tab) {
    if (_shouldDelegateToMultiDesktop) {
      onMultiDesktopProgressChanged?.call(tab);
      return;
    }
    if (isWritingProtected || isRestoring) return;
    if (!isWorkspaceTab(tab)) return;
    _hasBusinessActivity = true;
    _progressTimer?.cancel();
    _progressTimer = Timer(const Duration(milliseconds: 1500), () {
      flushSave();
    });
  }

  void notifyTabCacheUpdated(TabItem tab) {
    if (_shouldDelegateToMultiDesktop) {
      onMultiDesktopCacheUpdated?.call(tab);
      return;
    }
    if (isWritingProtected || isRestoring) return;
    if (!isWorkspaceTab(tab)) return;
    _hasBusinessActivity = true;
    _topologyTimer?.cancel();
    _topologyTimer = Timer(const Duration(milliseconds: 300), () {
      flushSave();
    });
  }

  Future<void> flushSave() async {
    if (_shouldDelegateToMultiDesktop) {
      await (onMultiDesktopFlushSave?.call() ?? Future<void>.value());
      return;
    }
    _topologyTimer?.cancel();
    _topologyTimer = null;
    _progressTimer?.cancel();
    _progressTimer = null;

    if (isWritingProtected || isRestoring) return;

    final isDualPane = isDualPaneProvider?.call() ?? false;
    final tabletTabMode = tabletTabModeProvider?.call() ?? 'bothPanes';
    final singleController = singleControllerProvider?.call();
    final leftController = leftControllerProvider?.call();
    final rightController = rightControllerProvider?.call();
    final hasDualControllers =
        leftController != null || rightController != null;
    final effectiveLeft = leftController ?? singleController;

    // 捕获最新快照
    if (isDualPane) {
      if (tabletTabMode == 'bothPanes') {
        effectiveLeft?.activeTab?.captureLatestSnapshot();
        rightController?.activeTab?.captureLatestSnapshot();
      } else {
        effectiveLeft?.activeTab?.captureLatestSnapshot();
      }
    } else {
      effectiveLeft?.activeTab?.captureLatestSnapshot();
    }

    final session = TabWorkingSession(
      isDualPane: isDualPane,
      tabletTabMode: tabletTabMode,
      singlePane: (!isDualPane && !hasDualControllers)
          ? dumpPaneSession(singleController)
          : null,
      leftPane: hasDualControllers ? dumpPaneSession(effectiveLeft) : null,
      rightPane: hasDualControllers ? dumpPaneSession(rightController) : null,
      lastLeftActiveTabId: lastLeftActiveTabId ?? effectiveLeft?.activeTab?.id,
      lastRightActiveTabId:
          lastRightActiveTabId ?? rightController?.activeTab?.id,
    );

    if (!session.hasEffectiveBusinessTabs && !_hasBusinessActivity) {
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
      appdata.tabCurrentSession = session.toJson();
      await appdata.saveData(false);
      completedSaveCount++;
    } catch (e, st) {
      Log.error('TabSessionManager', 'Failed to save session: $e\n$st');
    } finally {
      completer.complete();
    }
  }

  TabPaneSessionData? dumpPaneSession(TabPaneController? controller) {
    if (controller == null) return null;
    final nonHomeTabs = controller.tabs.where((t) => !t.isHome).toList();
    final active = controller.activeTab;
    final isHomeActive = active == null || active.isHome;
    final activeTabId = (active != null && !active.isHome) ? active.id : null;

    return TabPaneSessionData(
      paneName: controller.name,
      activeIndex: controller.activeIndex,
      activeTabId: activeTabId,
      isHomeActive: isHomeActive,
      tabs: nonHomeTabs
          .map((t) => TabSessionEntry(
                id: t.id,
                intent: t.effectiveIntent,
                snapshot: t.progressSnapshot,
                originPane: t.originPane,
                listQueryIdentity: t.listQueryIdentity,
                groupId: t.groupId,
                lastActivatedAt: t.lastActivatedAt,
              ))
          .toList(),
    );
  }


  // ---- Phase 1C-1 group assignment & delete transaction ----

  /// All live pane controllers (incl. every desktop), registered by the
  /// desktop session layer to avoid a circular import.
  static List<TabPaneController> Function()? allControllersProvider;

  /// Forward compensation for multi-desktop session files after the
  /// appdata transaction commits. Returns warnings; never rolls back.
  static Future<List<String>> Function(String groupId)?
      onGroupDeletedDesktopCompensation;

  List<TabPaneController> _allLiveControllers() {
    final seen = <TabPaneController>{};
    void add(TabPaneController? c) {
      if (c != null) seen.add(c);
    }

    add(singleControllerProvider?.call());
    add(leftControllerProvider?.call());
    add(rightControllerProvider?.call());
    for (final c in allControllersProvider?.call() ?? const []) {
      add(c);
    }
    return seen.toList();
  }

  /// Assigns (or clears, when [groupId] is null) a tab's group. Queued
  /// behind any in-flight group operation; normal tab operations are
  /// never blocked.
  Future<void> assignTabGroup(
    TabPaneController controller,
    String tabId,
    String? groupId,
  ) {
    return TabGroupManager.instance.runGroupOperation(() async {
      TabGroupManager.instance.init();
      final tab = controller.tabs.where((t) => t.id == tabId).firstOrNull;
      if (tab == null) return;
      tab.groupId = TabGroupManager.instance.validate(groupId);
      controller.notifyListeners();
      notifyTopologyChanged(controller);
    });
  }

  /// Builds the current working-session snapshot synchronously from live
  /// controllers (shared judgement with [flushSave], no IO).
  TabWorkingSession buildCurrentSessionSnapshot() {
    final isDualPane = isDualPaneProvider?.call() ?? false;
    final tabletTabMode = tabletTabModeProvider?.call() ?? 'bothPanes';
    final singleController = singleControllerProvider?.call();
    final leftController = leftControllerProvider?.call();
    final rightController = rightControllerProvider?.call();
    final hasDualControllers =
        leftController != null || rightController != null;
    final effectiveLeft = leftController ?? singleController;
    return TabWorkingSession(
      isDualPane: isDualPane,
      tabletTabMode: tabletTabMode,
      singlePane: (!isDualPane && !hasDualControllers)
          ? dumpPaneSession(singleController)
          : null,
      leftPane: hasDualControllers ? dumpPaneSession(effectiveLeft) : null,
      rightPane: hasDualControllers ? dumpPaneSession(rightController) : null,
      lastLeftActiveTabId: lastLeftActiveTabId ?? effectiveLeft?.activeTab?.id,
      lastRightActiveTabId:
          lastRightActiveTabId ?? rightController?.activeTab?.id,
    );
  }

  static void _clearGroupInJson(dynamic node, String groupId) {
    if (node is Map) {
      if (node['groupId'] == groupId) node.remove('groupId');
      for (final v in node.values) {
        _clearGroupInJson(v, groupId);
      }
    } else if (node is List) {
      for (final v in node) {
        _clearGroupInJson(v, groupId);
      }
    }
  }

  /// Inverse patch for session JSON: re-apply [groupId] to entries
  /// whose tab id carried it in [snapshot], preserving any other
  /// changes made during transaction IO.
  static void _restoreGroupInJson(
    dynamic node,
    dynamic snapshot,
    String groupId,
  ) {
    final ids = <String>{};
    void collect(dynamic n) {
      if (n is Map) {
        if (n['groupId'] == groupId) {
          for (final k in const ['id', 'tabId']) {
            if (n[k] is String) ids.add(n[k] as String);
          }
        }
        for (final v in n.values) {
          collect(v);
        }
      } else if (n is List) {
        for (final v in n) {
          collect(v);
        }
      }
    }

    collect(snapshot);
    void apply(dynamic n) {
      if (n is Map) {
        for (final k in const ['id', 'tabId']) {
          if (n[k] is String && ids.contains(n[k])) {
            n['groupId'] = groupId;
            break;
          }
        }
        for (final v in n.values) {
          apply(v);
        }
      } else if (n is List) {
        for (final v in n) {
          apply(v);
        }
      }
    }

    apply(node);
  }

  static dynamic _deepCopyJson(dynamic value) =>
      value == null ? null : jsonDecode(jsonEncode(value));

  /// Deletes a group transactionally (Phase 1C-1 final design):
  /// snapshot -> persist gate -> synchronous in-memory mutation ->
  /// frozen-content single atomic write -> desktop forward compensation
  /// -> notify -> best-effort sync. On write failure, inverse-patch
  /// rollback restores only affected ids (tabs created/closed during IO
  /// are preserved) and re-persists the recovered state.
  /// Returns compensation warnings (empty on full success).
  Future<List<String>> deleteTabGroup(String groupId) {
    return TabGroupManager.instance.runGroupOperation(() async {
      final manager = TabGroupManager.instance;
      manager.init();
      final definition = manager.byId(groupId);
      if (definition == null) return const <String>[];
      TabClosedHistoryManager.instance.init();
      WorkspaceHistoryManager.instance.init();
      WorkspaceBookmarkManager.instance.init();

      final controllers = _allLiveControllers();
      // T2 snapshot (inverse-patch material).
      final affectedTabIds = <String>{};
      for (final c in controllers) {
        for (final t in c.tabs) {
          if (t.groupId == groupId) affectedTabIds.add(t.id);
        }
      }
      final affectedRecordIds = TabClosedHistoryManager.instance.records
          .where((r) => r.groupId == groupId)
          .map((r) => r.id)
          .toSet();
      const snapshotKeys = [
        'tabGroups',
        'tabCurrentSession',
        'tabLastSession',
        'tabClosedHistoryRecords',
        'workspaceHistoryLeft',
        'workspaceHistoryRight',
        'workspaceBookmarks',
      ];
      final settingsSnapshot = <String, dynamic>{
        for (final k in snapshotKeys)
          k: _deepCopyJson(appdata.settings[k]),
      };

      appdata.beginPersistGate();
      ({List<WorkspaceHistoryRecord> left, List<WorkspaceHistoryRecord> right})?
          priorHistory;
      List<WorkspaceBookmark>? priorBookmarks;
      try {
        // T3 synchronous mutation segment (no await: cannot interleave).
        for (final c in controllers) {
          for (final t in c.tabs) {
            if (t.groupId == groupId) t.groupId = null;
          }
        }
        for (final r in TabClosedHistoryManager.instance.records) {
          if (r.groupId == groupId) r.groupId = null;
        }
        TabClosedHistoryManager.instance.syncSettingsInternal();
        priorHistory =
            WorkspaceHistoryManager.instance.clearGroupInternal(groupId);
        priorBookmarks =
            WorkspaceBookmarkManager.instance.clearGroupInternal(groupId);
        final last = _deepCopyJson(appdata.settings['tabLastSession']);
        _clearGroupInJson(last, groupId);
        appdata.settings['tabLastSession'] = last;
        manager.removeDefinitionInternal(groupId);
        if (_shouldDelegateToMultiDesktop) {
          final current = _deepCopyJson(appdata.settings['tabCurrentSession']);
          _clearGroupInJson(current, groupId);
          appdata.settings['tabCurrentSession'] = current;
        } else {
          appdata.tabCurrentSession =
              buildCurrentSessionSnapshot().toJson();
        }
        final content = jsonEncode(appdata.toJson());
        // T4 privileged atomic write of frozen content.
        await appdata.saveLocalSettingsAtomicallySnapshot(content);
      } catch (e) {
        // Inverse-patch rollback: restore only affected ids still present.
        for (final c in _allLiveControllers()) {
          for (final t in c.tabs) {
            if (affectedTabIds.contains(t.id) && t.groupId == null) {
              t.groupId = groupId;
            }
          }
        }
        for (final r in TabClosedHistoryManager.instance.records) {
          if (affectedRecordIds.contains(r.id) && r.groupId == null) {
            r.groupId = groupId;
          }
        }
        TabClosedHistoryManager.instance.syncSettingsInternal();
        if (priorHistory != null) {
          WorkspaceHistoryManager.instance.restoreRecordsInternal(
            priorHistory.left,
            priorHistory.right,
          );
        }
        if (priorBookmarks != null) {
          WorkspaceBookmarkManager.instance
              .restoreBookmarksInternal(priorBookmarks);
        }
        manager.restoreDefinitionInternal(definition);
        // Manager-owned keys (closed records, workspace history and
        // bookmarks) were already restored above by inverse patch and
        // re-synced; overwriting them from the snapshot would drop
        // entries created during IO. Restore only tabGroups here and
        // inverse-patch tabLastSession groupIds by tab id.
        appdata.settings['tabGroups'] =
            _deepCopyJson(settingsSnapshot['tabGroups']);
        _restoreGroupInJson(
          appdata.settings['tabLastSession'],
          settingsSnapshot['tabLastSession'],
          groupId,
        );
        if (_shouldDelegateToMultiDesktop) {
          _restoreGroupInJson(
            appdata.settings['tabCurrentSession'],
            settingsSnapshot['tabCurrentSession'],
            groupId,
          );
        } else {
          appdata.tabCurrentSession =
              buildCurrentSessionSnapshot().toJson();
        }
        try {
          await appdata.saveLocalSettingsAtomicallySnapshot(
            jsonEncode(appdata.toJson()),
          );
        } catch (_) {
          // Memory holds recovered state; later persists converge and
          // restart returns to the pre-delete consistent disk state.
        }
        try {
          await appdata.endPersistGate();
        } catch (_) {
          // Deferred waiters already received the error; do not mask
          // the original transaction failure.
        }
        _notifyGroupChange(controllers);
        rethrow;
      }

      // T5 desktop forward compensation (never rolls back appdata).
      var warnings = const <String>[];
      try {
        warnings =
            await onGroupDeletedDesktopCompensation?.call(groupId) ??
                const <String>[];
      } catch (e) {
        warnings = ['desktop compensation failed: $e'];
      }
      try {
        await appdata.endPersistGate();
      } catch (e) {
        // Transaction already committed; deferred persist failure is
        // reported to its waiters and surfaced here as a warning.
        warnings = [...warnings, 'deferred persist failed: $e'];
      }
      _notifyGroupChange(controllers);
      // Post-commit best-effort sync; export is group-sanitized.
      unawaited(appdata.triggerBestEffortSync());
      return warnings;
    });
  }

  void _notifyGroupChange(List<TabPaneController> controllers) {
    for (final c in controllers) {
      c.notifyListeners();
    }
    TabGroupManager.instance.notifyGroupsChanged();
    TabClosedHistoryManager.instance.notifyRecordsChanged();
    WorkspaceHistoryManager.instance.notifyRecordsChanged();
    WorkspaceBookmarkManager.instance.notifyBookmarksChanged();
    notifyListeners();
  }

  Future<void> handleLaunchSession({
    bool? isDualPane,
    String? tabletTabMode,
  }) async {
    if (_shouldDelegateToMultiDesktop) return;
    if (hasHandledLaunch || _isHandlingLaunch) return;
    _isHandlingLaunch = true;
    isWritingProtected = true;
    bool success = false;
    try {
      final dual = isDualPane ?? (isDualPaneProvider?.call() ?? false);
      final tabMode =
          tabletTabMode ?? (tabletTabModeProvider?.call() ?? 'bothPanes');

      if (dual) {
        final left = leftControllerProvider?.call();
        final right = rightControllerProvider?.call();
        if (left == null || right == null) {
          Log.warning(
            'TabSessionManager',
            'Dual pane controllers not ready for launch session',
          );
          return;
        }
      } else {
        final single = singleControllerProvider?.call();
        if (single == null) {
          Log.warning(
            'TabSessionManager',
            'Single pane controller not ready for launch session',
          );
          return;
        }
      }

      final rawCurrent = appdata.tabCurrentSession;
      final currentSession = TabWorkingSession.fromJson(rawCurrent);

      if (currentSession != null && currentSession.hasEffectiveBusinessTabs) {
        appdata.tabLastSession = currentSession.toJson();
        await appdata.saveData(false);
        notifyListeners();
      }

      final restoreOnLaunch = appdata.tabRestoreSessionOnLaunch;
      if (restoreOnLaunch &&
          currentSession != null &&
          currentSession.hasEffectiveBusinessTabs) {
        await restoreSession(
          currentSession,
          isDualPane: dual,
          tabletTabMode: tabMode,
        );
      } else {
        _ensureDefaultHome(isDualPane: dual);
      }
      hasHandledLaunch = true;
      success = true;
    } catch (e, st) {
      Log.error(
        'TabSessionManager',
        'Error during handleLaunchSession: $e\n$st',
      );
    } finally {
      _isHandlingLaunch = false;
      if (success) {
        isWritingProtected = false;
      }
      notifyListeners();
    }
  }

  void _ensureDefaultHome({required bool isDualPane}) {
    final left = leftControllerProvider?.call();
    final right = rightControllerProvider?.call();
    final single = singleControllerProvider?.call();
    if (left != null || isDualPane) {
      if (left != null) {
        left.tabs.removeWhere((t) => !t.isHome);
        if (left.tabs.isEmpty) {
          left.tabs.add(
            TabItem(
              id: 'left_home',
              title: 'Home',
              isHydrated: true,
              desktopId: left.desktopId,
            ),
          );
        }
        left.activeIndex = 0;
      }
      if (right != null) {
        right.tabs.removeWhere((t) => !t.isHome);
        if (right.tabs.isNotEmpty) {
          right.activeIndex = 0;
        }
      }
    } else if (single != null) {
      single.tabs.removeWhere((t) => !t.isHome);
      if (single.tabs.isEmpty) {
        single.tabs.add(
          TabItem(
            id: single.desktopId != null ? 'left_home' : 'single_home',
            title: 'Home',
            isHydrated: true,
            desktopId: single.desktopId,
          ),
        );
      }
      single.activeIndex = 0;
    }
  }

  TabItem? _buildRestoredTab(
    TabSessionEntry entry, {
    String? tabIdOverride,
    required String? originPane,
  }) {
    final tab = tabFactory?.call(
      entry.intent,
      tabId: tabIdOverride ?? entry.id,
      snapshot: entry.snapshot,
      isRestored: true,
      hydrateImmediately: false,
      originPane: originPane,
      listCacheEntryId: entry.listCacheEntryId,
      listQueryIdentity: entry.listQueryIdentity,
    );
    if (tab != null) {
      tab.isHydrated = false;
      tab.historySyncUnlocked = false;
      tab.setInternalProgressSnapshot(entry.snapshot);
      tab.setInternalListCacheEntryId(entry.listCacheEntryId);
      tab.listQueryIdentity = entry.listQueryIdentity;
      TabGroupManager.instance.init();
      tab.groupId = TabGroupManager.instance.validate(entry.groupId);
      tab.lastActivatedAt = entry.lastActivatedAt;
    }
    return tab;
  }

  void _autoSavePaneBeforeReplace(
    String paneSide,
    TabPaneController? controller,
  ) {
    if (controller == null) return;
    if (!controller.tabs.any((t) => !t.isHome)) return;
    WorkspaceHistoryManager.instance.saveCurrentPane(
      paneSide,
      controller: controller,
      trigger: 'auto',
    );
  }

  void _disposeReplacedNonHomeTabs(TabPaneController controller) {
    for (final tab in controller.tabs) {
      if (!tab.isHome) {
        tab.isClosed = true;
        TabSnapshotManager.instance.unregisterTab(
          tab.id,
          desktopId: controller.desktopId ?? tab.desktopId,
        );
      }
    }
  }

  bool get isRightPaneAvailable {
    final right = rightControllerProvider?.call();
    if (right == null) return false;
    if (isDualPaneProvider != null && !isDualPaneProvider!()) {
      return false;
    }
    final tabMode = tabletTabModeProvider?.call() ?? 'bothPanes';
    return tabMode == 'bothPanes';
  }

  TabPaneController? _resolveSingleSideController(String side) {
    if (side == WorkspaceHistoryRecord.paneRight) {
      return isRightPaneAvailable ? rightControllerProvider?.call() : null;
    }
    final isDual = isDualPaneProvider?.call() ?? false;
    return leftControllerProvider?.call() ??
        (!isDual ? singleControllerProvider?.call() : null);
  }

  bool isHomeSessionEntry(TabSessionEntry entry) => _isHomeSessionEntry(entry);

  TabItem? buildRestoredTabForDesktop(
    TabSessionEntry entry, {
    required String desktopId,
    required String originPane,
  }) {
    final tab = _buildRestoredTab(entry, originPane: originPane);
    if (tab != null) {
      tab.desktopId = desktopId;
      tab.originPane = originPane;
    }
    return tab;
  }

  void disposeTemporaryTabs(List<TabItem> tabs) =>
      _disposeTemporaryRestoredTabs(tabs);

  int determineActiveIndexForController(
    TabPaneController controller, {
    required bool isHomeActive,
    String? activeTabId,
    int? savedActiveIndex,
  }) {
    return _determineActiveIndex(
      controller,
      isHomeActive: isHomeActive,
      activeTabId: activeTabId,
      savedActiveIndex: savedActiveIndex,
    );
  }

  bool _isHomeSessionEntry(TabSessionEntry entry) {
    return entry.id == 'single_home' ||
        entry.id == 'left_home' ||
        entry.intent.type == 'home' ||
        (entry.intent.type == 'new_tab' && entry.intent.params.isEmpty);
  }

  void _disposeTemporaryRestoredTabs(List<TabItem> tabs) {
    for (final tab in tabs) {
      tab.isClosed = true;
      try {
        tab.focusScopeNode.dispose();
      } catch (_) {}
      try {
        tab.toolbarOpen.dispose();
      } catch (_) {}
    }
  }

  Future<WorkspaceRestoreStatus> _restorePaneSession({
    required String side,
    required TabPaneSessionData paneSession,
  }) async {
    final normalizedSide = WorkspaceHistoryRecord.normalizePaneSide(side);

    // 1. Pre-validation step 1: resolve target controller
    if (normalizedSide == WorkspaceHistoryRecord.paneRight &&
        !isRightPaneAvailable) {
      return WorkspaceRestoreStatus.rightPaneUnavailable;
    }
    final targetController = _resolveSingleSideController(normalizedSide);
    if (targetController == null) {
      return normalizedSide == WorkspaceHistoryRecord.paneRight
          ? WorkspaceRestoreStatus.rightPaneUnavailable
          : WorkspaceRestoreStatus.leftPaneUnavailable;
    }

    // 2. Pre-validation step 2: filter any abnormal Home entries and check empty
    final nonHomeEntries = paneSession.tabs
        .where((entry) => !_isHomeSessionEntry(entry))
        .toList();
    if (nonHomeEntries.isEmpty) {
      return WorkspaceRestoreStatus.emptySnapshot;
    }

    // 3. Pre-validation step 3: pre-build & validate all TabItems in temporary list
    if (tabFactory == null) {
      return WorkspaceRestoreStatus.restoreFailed;
    }
    final restoredTabs = <TabItem>[];
    try {
      for (final entry in nonHomeEntries) {
        if (entry.id.trim().isEmpty || entry.intent.type.trim().isEmpty) {
          _disposeTemporaryRestoredTabs(restoredTabs);
          return WorkspaceRestoreStatus.restoreFailed;
        }
        final tab = _buildRestoredTab(
          entry,
          originPane: normalizedSide,
        );
        if (tab == null || tab.id.trim().isEmpty || tab.isHome) {
          if (tab != null) {
            _disposeTemporaryRestoredTabs([tab]);
          }
          _disposeTemporaryRestoredTabs(restoredTabs);
          return WorkspaceRestoreStatus.restoreFailed;
        }
        tab.originPane = normalizedSide;
        tab.desktopId = targetController.desktopId;
        restoredTabs.add(tab);
      }
    } catch (e, st) {
      Log.error(
        'TabSessionManager',
        'Failed to pre-build workspace tabs: $e\n$st',
      );
      _disposeTemporaryRestoredTabs(restoredTabs);
      return WorkspaceRestoreStatus.restoreFailed;
    }

    if (restoredTabs.isEmpty) {
      return WorkspaceRestoreStatus.restoreFailed;
    }

    // 4. All pre-checks passed -> auto-save overwritten target pane into targetSide history pool
    _autoSavePaneBeforeReplace(normalizedSide, targetController);

    // 5. Commit replacement atomically
    isRestoring = true;
    try {
      final effectiveIsHomeActive =
          normalizedSide == WorkspaceHistoryRecord.paneLeft
              ? paneSession.isHomeActive
              : false;
      final effectiveActiveTabId = effectiveIsHomeActive
          ? null
          : (paneSession.activeTabId ?? restoredTabs.first.id);

      if (normalizedSide == WorkspaceHistoryRecord.paneRight) {
        lastRightActiveTabId = effectiveActiveTabId;
      } else {
        lastLeftActiveTabId = effectiveActiveTabId;
      }

      int? adjustedSavedIndex = paneSession.activeIndex;
      if (paneSession.activeTabId == null && !effectiveIsHomeActive) {
        final sourceWasRight = paneSession.paneName == WorkspaceHistoryRecord.paneRight;
        if (normalizedSide == WorkspaceHistoryRecord.paneLeft && sourceWasRight) {
          adjustedSavedIndex = paneSession.activeIndex + 1;
        } else if (normalizedSide == WorkspaceHistoryRecord.paneRight &&
            !sourceWasRight) {
          adjustedSavedIndex = paneSession.activeIndex > 0
              ? paneSession.activeIndex - 1
              : 0;
        }
      }

      targetController.performBatchOperation(() {
        _disposeReplacedNonHomeTabs(targetController);
        if (normalizedSide == WorkspaceHistoryRecord.paneLeft) {
          targetController.tabs.removeWhere((t) => !t.isHome);
          if (targetController.tabs.isEmpty) {
            final homeId = targetController.desktopId != null
                ? 'left_home'
                : (targetController.name == 'single' ? 'single_home' : 'left_home');
            targetController.tabs.add(
              TabItem(
                id: homeId,
                title: 'Home',
                isHydrated: true,
                desktopId: targetController.desktopId,
              ),
            );
          }
        } else {
          targetController.tabs.clear();
        }
        targetController.tabs.addAll(restoredTabs);
        targetController.activeIndex = _determineActiveIndex(
          targetController,
          isHomeActive: effectiveIsHomeActive,
          activeTabId: effectiveActiveTabId,
          savedActiveIndex: adjustedSavedIndex,
        );
      });

      targetController.ensureActiveTabHydrated();
    } catch (e, st) {
      Log.error(
        'TabSessionManager',
        'Failed to commit workspace restore: $e\n$st',
      );
      _disposeTemporaryRestoredTabs(restoredTabs);
      return WorkspaceRestoreStatus.restoreFailed;
    } finally {
      isRestoring = false;
    }

    notifyListeners();
    notifyTopologyChanged(targetController);
    return WorkspaceRestoreStatus.restored;
  }

  Future<WorkspaceRestoreStatus> restoreWorkspaceHistory(
    WorkspaceHistoryRecord record, {
    String? targetSide,
  }) async {
    final side = WorkspaceHistoryRecord.normalizePaneSide(
      targetSide ?? record.paneSide,
    );
    return _restorePaneSession(
      side: side,
      paneSession: record.paneSession,
    );
  }

  Future<WorkspaceRestoreStatus> restoreWorkspaceBookmark(
    WorkspaceBookmark bookmark, {
    String? targetSide,
  }) async {
    final side = WorkspaceBookmark.normalizePaneSide(
      targetSide ?? bookmark.paneSide,
    );
    return _restorePaneSession(
      side: side,
      paneSession: bookmark.paneSession,
    );
  }

  Future<void> restoreSession(
    TabWorkingSession session, {
    required bool isDualPane,
    required String tabletTabMode,
  }) async {
      final single = singleControllerProvider?.call();
    final left = leftControllerProvider?.call();
    final right = rightControllerProvider?.call();
    final hasDedicatedDualControllers = left != null && right != null;
    final hasDualEntries =
        session.leftPane != null || session.rightPane != null;

    if (!_isHandlingLaunch) {
      if (single != null && !identical(single, left)) {
        _autoSavePaneBeforeReplace(WorkspaceHistoryRecord.paneLeft, single);
      }
      _autoSavePaneBeforeReplace(WorkspaceHistoryRecord.paneLeft, left);
      _autoSavePaneBeforeReplace(WorkspaceHistoryRecord.paneRight, right);
    }

    isRestoring = true;
    try {
      lastLeftActiveTabId =
          session.lastLeftActiveTabId ??
          session.leftPane?.activeTabId ??
          session.singlePane?.activeTabId;
      lastRightActiveTabId =
          session.lastRightActiveTabId ?? session.rightPane?.activeTabId;

      if (single != null && !identical(single, left)) {
        single.performBatchOperation(() {
          _disposeReplacedNonHomeTabs(single);
          single.tabs.removeWhere((t) => !t.isHome);
          if (single.tabs.isEmpty) {
            single.tabs.add(
              TabItem(
                id: single.desktopId != null ? 'left_home' : 'single_home',
                title: 'Home',
                isHydrated: true,
                desktopId: single.desktopId,
              ),
            );
          }
          single.activeIndex = 0;
        });
      }

      left?.performBatchOperation(() {
        _disposeReplacedNonHomeTabs(left);
        left.tabs.removeWhere((t) => !t.isHome);
        if (left.tabs.isEmpty) {
          left.tabs.add(
            TabItem(
              id: 'left_home',
              title: 'Home',
              isHydrated: true,
              desktopId: left.desktopId,
            ),
          );
        }
        left.activeIndex = 0;
      });

      right?.performBatchOperation(() {
        _disposeReplacedNonHomeTabs(right);
        right.tabs.removeWhere((t) => !t.isHome);
        if (right.tabs.isNotEmpty) {
          right.activeIndex = 0;
        }
      });

      final entriesToRestore =
          <({TabSessionEntry entry, String? defaultPane})>[];
      // Strict priority: restore leftPane/rightPane when present; migrate legacy singlePane only when neither exists.
      if (hasDualEntries) {
        if (session.leftPane != null) {
          for (final e in session.leftPane!.tabs) {
            if (!_isHomeSessionEntry(e)) {
              entriesToRestore.add((entry: e, defaultPane: 'left'));
            }
          }
        }
        if (session.rightPane != null) {
          for (final e in session.rightPane!.tabs) {
            if (!_isHomeSessionEntry(e)) {
              entriesToRestore.add((entry: e, defaultPane: 'right'));
            }
          }
        }
      } else if (session.singlePane != null) {
        for (final e in session.singlePane!.tabs) {
          if (!_isHomeSessionEntry(e)) {
            entriesToRestore.add((entry: e, defaultPane: null));
          }
        }
      }

      final singleBatch = <TabItem>[];
      final leftBatch = <TabItem>[];
      final rightBatch = <TabItem>[];

      for (final item in entriesToRestore) {
        final entry = item.entry;
        final String targetPane;
        if (hasDedicatedDualControllers && hasDualEntries) {
          targetPane = item.defaultPane == 'right' ? 'right' : 'left';
        } else {
          targetPane = _resolveTargetPane(
            entry: entry,
            defaultPane: item.defaultPane,
            isDualPane: hasDedicatedDualControllers ? isDualPane : false,
            tabletTabMode: tabletTabMode,
          );
        }

        final tab = _buildRestoredTab(
          entry,
          originPane: entry.originPane ?? item.defaultPane,
        );

        if (tab != null) {
          if (hasDedicatedDualControllers &&
              (hasDualEntries || (isDualPane && tabletTabMode == 'bothPanes'))) {
            tab.originPane ??= targetPane;
          }

          if (!hasDedicatedDualControllers && !isDualPane) {
            tab.desktopId = single?.desktopId;
            singleBatch.add(tab);
          } else if (targetPane == 'right') {
            tab.desktopId = right?.desktopId;
            rightBatch.add(tab);
          } else {
            tab.desktopId = left?.desktopId;
            leftBatch.add(tab);
          }
        }
      }

      if (!hasDedicatedDualControllers && !isDualPane && single != null) {
        single.performBatchOperation(() {
          single.tabs.addAll(singleBatch);
          single.activeIndex = _determineMergedActiveIndex(single, session);
        });
        single.ensureActiveTabHydrated();
      } else {
        if (left != null) {
          left.performBatchOperation(() {
            left.tabs.addAll(leftBatch);
            if (!hasDualEntries &&
                isDualPane &&
                tabletTabMode == 'listPaneOnly') {
              left.activeIndex = _determineMergedActiveIndex(left, session);
            } else {
              final activePane = session.leftPane ?? session.singlePane;
              left.activeIndex = _determineActiveIndex(
                left,
                isHomeActive: activePane?.isHomeActive ?? false,
                activeTabId: activePane?.activeTabId,
                savedActiveIndex: activePane?.activeIndex,
              );
            }
          });
          left.ensureActiveTabHydrated();
        }

        if (right != null) {
          right.performBatchOperation(() {
            right.tabs.addAll(rightBatch);
            final activePane = session.rightPane;
            right.activeIndex = _determineActiveIndex(
              right,
              isHomeActive: activePane?.isHomeActive ?? false,
              activeTabId: activePane?.activeTabId,
              savedActiveIndex: activePane?.activeIndex,
            );
          });
          if (isDualPane && tabletTabMode == 'bothPanes') {
            right.ensureActiveTabHydrated();
          }
        }
      }
    } finally {
      isRestoring = false;
    }
  }

  String _resolveTargetPane({
    required TabSessionEntry entry,
    required String? defaultPane,
    required bool isDualPane,
    required String tabletTabMode,
  }) {
    if (!isDualPane) return 'single';
    if (tabletTabMode == 'listPaneOnly') return 'left';
    final origin = entry.originPane ?? defaultPane;
    if (origin == 'left') return 'left';
    if (origin == 'right') return 'right';
    final type = entry.intent.type;
    if (type == 'comic' || type == 'reader') return 'right';
    return 'left';
  }

  int _determineActiveIndex(
    TabPaneController controller, {
    required bool isHomeActive,
    String? activeTabId,
    int? savedActiveIndex,
  }) {
    if (controller.tabs.isEmpty) return 0;
    if (isHomeActive) {
      final homeIdx = controller.tabs.indexWhere((t) => t.isHome);
      return homeIdx >= 0 ? homeIdx : 0;
    }
    if (activeTabId != null) {
      final idx = controller.tabs.indexWhere((t) => t.id == activeTabId);
      if (idx >= 0) return idx;
    }
    if (savedActiveIndex != null && controller.tabs.isNotEmpty) {
      return savedActiveIndex.clamp(0, controller.tabs.length - 1);
    }
    return 0;
  }

  int _determineMergedActiveIndex(
    TabPaneController controller,
    TabWorkingSession session,
  ) {
    if (controller.tabs.isEmpty) return 0;

    if (session.singlePane != null) {
      final sp = session.singlePane!;
      return _determineActiveIndex(
        controller,
        isHomeActive: sp.isHomeActive,
        activeTabId: sp.activeTabId,
        savedActiveIndex: sp.activeIndex,
      );
    }

    final rp = session.rightPane;
    if (rp != null && !rp.isHomeActive && rp.activeTabId != null) {
      final rIdx = controller.tabs.indexWhere((t) => t.id == rp.activeTabId);
      if (rIdx >= 0) {
        return rIdx;
      }
    }

    final lp = session.leftPane;
    if (lp != null) {
      return _determineActiveIndex(
        controller,
        isHomeActive: lp.isHomeActive,
        activeTabId: lp.activeTabId,
        savedActiveIndex: lp.activeIndex,
      );
    }

    return 0;
  }

  static String allocateUniqueTabId(
    TabPaneController controller,
    String baseId,
  ) {
    if (!controller.tabs.any((t) => t.id == baseId)) {
      return baseId;
    }
    var candidate = '${baseId}_restored';
    if (!controller.tabs.any((t) => t.id == candidate)) {
      return candidate;
    }
    var counter = 1;
    while (controller.tabs.any((t) => t.id == '${baseId}_restored_$counter')) {
      counter++;
    }
    return '${baseId}_restored_$counter';
  }

  Future<void> restoreLastSession() async {
    final rawLast = appdata.tabLastSession;
    final lastSession = TabWorkingSession.fromJson(rawLast);
    if (lastSession == null) {
      Log.warning('TabSessionManager', 'No valid lastSession found to restore');
      return;
    }

    final isDual = isDualPaneProvider?.call() ?? false;
    final tabMode = tabletTabModeProvider?.call() ?? 'bothPanes';
    final single = singleControllerProvider?.call();
    final left = leftControllerProvider?.call();
    final right = rightControllerProvider?.call();

    bool isOnlyHome = false;
    if (isDual) {
      final leftHasBusiness = left?.tabs.any((t) => !t.isHome) ?? false;
      final rightHasBusiness = right?.tabs.any((t) => !t.isHome) ?? false;
      isOnlyHome = !leftHasBusiness && !rightHasBusiness;
    } else {
      isOnlyHome = !(single?.tabs.any((t) => !t.isHome) ?? false);
    }

    if (isOnlyHome) {
      await restoreSession(lastSession, isDualPane: isDual, tabletTabMode: tabMode);
      notifyTopologyChanged();
      return;
    }

    if (left != null || right != null) {
      _autoSavePaneBeforeReplace(WorkspaceHistoryRecord.paneLeft, left);
      _autoSavePaneBeforeReplace(WorkspaceHistoryRecord.paneRight, right);
    } else {
      _autoSavePaneBeforeReplace(WorkspaceHistoryRecord.paneLeft, single);
    }

    isRestoring = true;
    try {
      final hasDualControllers = left != null && right != null;
      final hasDualEntries =
          lastSession.leftPane != null || lastSession.rightPane != null;
      final entriesToMerge =
          <({TabSessionEntry entry, String? defaultPane})>[];
      if (hasDualEntries) {
        if (lastSession.leftPane != null) {
          for (final e in lastSession.leftPane!.tabs) {
            if (!_isHomeSessionEntry(e)) {
              entriesToMerge.add((entry: e, defaultPane: 'left'));
            }
          }
        }
        if (lastSession.rightPane != null) {
          for (final e in lastSession.rightPane!.tabs) {
            if (!_isHomeSessionEntry(e)) {
              entriesToMerge.add((entry: e, defaultPane: 'right'));
            }
          }
        }
      } else if (lastSession.singlePane != null) {
        for (final e in lastSession.singlePane!.tabs) {
          if (!_isHomeSessionEntry(e)) {
            entriesToMerge.add((entry: e, defaultPane: 'left'));
          }
        }
      }

      for (final item in entriesToMerge) {
        final entry = item.entry;
        final String targetPane;
        if (hasDualControllers && hasDualEntries) {
          targetPane = item.defaultPane == 'right' ? 'right' : 'left';
        } else {
          targetPane = _resolveTargetPane(
            entry: entry,
            defaultPane: item.defaultPane,
            isDualPane: hasDualControllers ? isDual : false,
            tabletTabMode: tabMode,
          );
        }

        final TabPaneController? targetCtrl = (!hasDualControllers && !isDual)
            ? single
            : (targetPane == 'right' ? right : left);

        if (targetCtrl == null) continue;

        final existingTab =
            targetCtrl.tabs.where((t) => t.id == entry.id).firstOrNull;
        if (existingTab != null) {
          if (existingTab.progressSnapshot == entry.snapshot) {
            continue;
          } else {
            final newId = allocateUniqueTabId(targetCtrl, entry.id);
            final newTab = tabFactory?.call(
              entry.intent,
              tabId: newId,
              snapshot: entry.snapshot,
              isRestored: true,
              hydrateImmediately: false,
              originPane: entry.originPane ?? item.defaultPane,
              listCacheEntryId: entry.listCacheEntryId,
              listQueryIdentity: entry.listQueryIdentity,
            );
            if (newTab != null) {
              newTab.isHydrated = false;
              newTab.historySyncUnlocked = false;
              newTab.setInternalProgressSnapshot(entry.snapshot);
              newTab.setInternalListCacheEntryId(entry.listCacheEntryId);
              newTab.listQueryIdentity = entry.listQueryIdentity;
              TabGroupManager.instance.init();
              newTab.groupId = TabGroupManager.instance.validate(entry.groupId);
              newTab.lastActivatedAt = entry.lastActivatedAt;
              if (isDual && tabMode == 'bothPanes') {
                newTab.originPane ??= targetPane;
              }
              targetCtrl.tabs.add(newTab);
              targetCtrl.notifyListeners();
            }
          }
        } else {
          final newTab = tabFactory?.call(
            entry.intent,
            tabId: entry.id,
            snapshot: entry.snapshot,
            isRestored: true,
            hydrateImmediately: false,
            originPane: entry.originPane ?? item.defaultPane,
            listCacheEntryId: entry.listCacheEntryId,
            listQueryIdentity: entry.listQueryIdentity,
          );
          if (newTab != null) {
            newTab.isHydrated = false;
            newTab.historySyncUnlocked = false;
            newTab.setInternalProgressSnapshot(entry.snapshot);
            newTab.setInternalListCacheEntryId(entry.listCacheEntryId);
            newTab.listQueryIdentity = entry.listQueryIdentity;
            newTab.lastActivatedAt = entry.lastActivatedAt;
            if (isDual && tabMode == 'bothPanes') {
              newTab.originPane ??= targetPane;
            }
            targetCtrl.tabs.add(newTab);
            targetCtrl.notifyListeners();
          }
        }
      }

      if (!hasDualControllers && !isDual && single != null) {
        final isSittingOnHome =
            single.activeTab == null || single.activeTab!.isHome;
        if (isSittingOnHome) {
          single.activeIndex = _determineMergedActiveIndex(single, lastSession);
          single.ensureActiveTabHydrated();
        }
      } else {
        if (left != null) {
          final isLeftOnHome =
              left.activeTab == null || left.activeTab!.isHome;
          if (isLeftOnHome) {
            if (!hasDualEntries && isDual && tabMode == 'listPaneOnly') {
              left.activeIndex = _determineMergedActiveIndex(left, lastSession);
            } else {
              final lp = lastSession.leftPane ?? lastSession.singlePane;
              left.activeIndex = _determineActiveIndex(
                left,
                isHomeActive: lp?.isHomeActive ?? false,
                activeTabId: lp?.activeTabId,
                savedActiveIndex: lp?.activeIndex,
              );
            }
            left.ensureActiveTabHydrated();
          }
        }
        if (right != null) {
          final isRightOnHome =
              right.activeTab == null || right.activeTab!.isHome;
          if (isRightOnHome && right.tabs.isNotEmpty) {
            final rp = lastSession.rightPane;
            right.activeIndex = _determineActiveIndex(
              right,
              isHomeActive: rp?.isHomeActive ?? false,
              activeTabId: rp?.activeTabId,
              savedActiveIndex: rp?.activeIndex,
            );
            if (isDual && tabMode == 'bothPanes') {
              right.ensureActiveTabHydrated();
            }
          }
        }
      }
    } finally {
      isRestoring = false;
    }

    notifyListeners();
    notifyTopologyChanged();
  }
}
