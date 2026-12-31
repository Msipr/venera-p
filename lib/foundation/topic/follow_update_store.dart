/// Independent follow-update snapshot/event store
/// (Stage 8-FollowStore-1).
///
/// Own database (`follow_update_snapshot.db`, WAL). Query paths never
/// create the file; only writes lazily create it. Never touches the
/// reading-timeline or favorites databases, and never modifies the
/// original follow-updates tables.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/topic/topic_engine.dart';

const String followUpdateSnapshotDbName = 'follow_update_snapshot.db';

class FollowChapterEntry {
  final String group;
  final String id;
  final String title;

  const FollowChapterEntry({
    this.group = '',
    required this.id,
    required this.title,
  });

  String get key => group.isEmpty ? id : '$group::$id';

  Map<String, dynamic> toJson() => {'group': group, 'id': id, 'title': title};

  static FollowChapterEntry? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}';
    if (id.isEmpty) return null;
    return FollowChapterEntry(
      group: '${raw['group'] ?? ''}',
      id: id,
      title: '${raw['title'] ?? ''}',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is FollowChapterEntry &&
      group == other.group &&
      id == other.id &&
      title == other.title;

  @override
  int get hashCode => Object.hash(group, id, title);
}

/// Safe chapter extraction: flat and grouped, empty groups included.
/// Never calls [ComicChapters.length] (its grouped reduce throws on
/// an empty group map). Duplicate composite keys keep first sighting.
List<FollowChapterEntry> extractFollowChapters(ComicChapters? chapters) {
  if (chapters == null) return const [];
  final seen = <String>{};
  final out = <FollowChapterEntry>[];
  void add(String group, Map<String, String> map) {
    for (final e in map.entries) {
      final entry = FollowChapterEntry(group: group, id: e.key, title: e.value);
      if (seen.add(entry.key)) out.add(entry);
    }
  }

  if (chapters.isGrouped) {
    for (final group in chapters.groups) {
      add(group, chapters.getGroup(group));
    }
  } else {
    add('', chapters.allChapters);
  }
  return out;
}

class FollowWorkSnapshot {
  final String sourceKey;
  final String comicId;
  final String title;
  final String cover;
  final String? updateTime;
  final String? uploadTime;
  final int? maxPage;
  final List<FollowChapterEntry> chapters;
  final int chapterCount;
  final int lastCheckAtMs;
  final int? lastEventAtMs;

  const FollowWorkSnapshot({
    required this.sourceKey,
    required this.comicId,
    this.title = '',
    this.cover = '',
    this.updateTime,
    this.uploadTime,
    this.maxPage,
    this.chapters = const [],
    int? chapterCount,
    this.lastCheckAtMs = 0,
    this.lastEventAtMs,
  }) : chapterCount = chapterCount ?? chapters.length;

  String get workKey => '$sourceKey@$comicId';
}

class FollowUpdateEvent {
  final int? id;
  final String sourceKey;
  final String comicId;
  final String title;
  final String cover;
  final List<FollowChapterEntry> newChapters;
  final int oldChapterCount;
  final int newChapterCount;
  final int? oldMaxPage;
  final int? newMaxPage;
  final String? oldUpdateTime;
  final String? newUpdateTime;
  final int detectedAtMs;
  final bool seen;
  final bool hasNewChapters;
  final bool hasPageChange;
  final bool hasTimeChange;

  const FollowUpdateEvent({
    this.id,
    required this.sourceKey,
    required this.comicId,
    this.title = '',
    this.cover = '',
    this.newChapters = const [],
    this.oldChapterCount = 0,
    this.newChapterCount = 0,
    this.oldMaxPage,
    this.newMaxPage,
    this.oldUpdateTime,
    this.newUpdateTime,
    required this.detectedAtMs,
    this.seen = false,
    this.hasNewChapters = false,
    this.hasPageChange = false,
    this.hasTimeChange = false,
  });

  String get workKey => '$sourceKey@$comicId';

  FollowUpdateEvent copyWith({int? id, bool? seen}) => FollowUpdateEvent(
    id: id ?? this.id,
    sourceKey: sourceKey,
    comicId: comicId,
    title: title,
    cover: cover,
    newChapters: newChapters,
    oldChapterCount: oldChapterCount,
    newChapterCount: newChapterCount,
    oldMaxPage: oldMaxPage,
    newMaxPage: newMaxPage,
    oldUpdateTime: oldUpdateTime,
    newUpdateTime: newUpdateTime,
    detectedAtMs: detectedAtMs,
    seen: seen ?? this.seen,
    hasNewChapters: hasNewChapters,
    hasPageChange: hasPageChange,
    hasTimeChange: hasTimeChange,
  );
}

class FollowDiffResult {
  final FollowWorkSnapshot snapshot;
  final FollowUpdateEvent? event;
  const FollowDiffResult({required this.snapshot, this.event});
}

String? _normTime(String? v) {
  final t = v?.trim();
  return (t == null || t.isEmpty) ? null : t;
}

/// Three-signal diff. First observation only builds the baseline.
/// Identical re-observation never re-emits an event.
/// [ignoredChapterGroups] filters only diffing; the returned snapshot
/// always retains all groups so un-ignoring never loses data.
FollowDiffResult diffFollowWorkSnapshot({
  required FollowWorkSnapshot? previous,
  required String sourceKey,
  required String comicId,
  String title = '',
  String cover = '',
  String? updateTime,
  String? uploadTime,
  int? maxPage,
  List<FollowChapterEntry> chapters = const [],
  int? chapterCount,
  bool chaptersKnown = true,
  bool detectChapters = true,
  bool detectPages = true,
  bool detectUpdateTime = true,
  Set<String> ignoredChapterGroups = const {},
  required int nowMs,
}) {
  final incomingChapters = chaptersKnown
      ? chapters
      : (previous?.chapters ?? const <FollowChapterEntry>[]);
  final incomingCount = chaptersKnown
      ? (chapterCount ?? chapters.length)
      : (previous?.chapterCount ?? 0);
  FollowWorkSnapshot build({int? lastEventAtMs}) => FollowWorkSnapshot(
    sourceKey: sourceKey,
    comicId: comicId,
    title: title.isNotEmpty ? title : (previous?.title ?? ''),
    cover: cover.isNotEmpty ? cover : (previous?.cover ?? ''),
    updateTime: _normTime(updateTime) ?? previous?.updateTime,
    uploadTime: _normTime(uploadTime) ?? previous?.uploadTime,
    maxPage: (maxPage != null && maxPage > 0) ? maxPage : previous?.maxPage,
    chapters: incomingChapters,
    chapterCount: incomingCount,
    lastCheckAtMs: nowMs,
    lastEventAtMs: lastEventAtMs ?? previous?.lastEventAtMs,
  );

  if (previous == null) {
    return FollowDiffResult(snapshot: build());
  }

  bool isIgnoredGroup(FollowChapterEntry c) =>
      c.group.isNotEmpty && ignoredChapterGroups.contains(c.group);

  var newChapters = const <FollowChapterEntry>[];
  var chapterSignal = false;
  var onlyIgnoredChaptersAdded = false;
  if (ignoredChapterGroups.isEmpty) {
    if (chaptersKnown && previous.chapters.isNotEmpty && chapters.isNotEmpty) {
      final prevKeys = {for (final c in previous.chapters) c.key};
      newChapters = [
        for (final c in chapters)
          if (!prevKeys.contains(c.key)) c,
      ];
      chapterSignal = detectChapters && newChapters.isNotEmpty;
    }
    if (chaptersKnown &&
        previous.chapterCount > 0 &&
        incomingCount > previous.chapterCount) {
      chapterSignal = detectChapters;
    }
  } else if (chaptersKnown &&
      previous.chapters.isNotEmpty &&
      chapters.isNotEmpty) {
    final prevTracked = [
      for (final c in previous.chapters)
        if (!isIgnoredGroup(c)) c,
    ];
    final currTracked = [
      for (final c in chapters)
        if (!isIgnoredGroup(c)) c,
    ];
    if (currTracked.isNotEmpty) {
      final prevKeys = {for (final c in prevTracked) c.key};
      newChapters = [
        for (final c in currTracked)
          if (!prevKeys.contains(c.key)) c,
      ];
      chapterSignal = detectChapters && newChapters.isNotEmpty;
    }
    final prevAllKeys = {for (final c in previous.chapters) c.key};
    final hasAnyAdded = chapters.any((c) => !prevAllKeys.contains(c.key));
    onlyIgnoredChaptersAdded = hasAnyAdded && newChapters.isEmpty;
  }

  final pageSignal =
      detectPages &&
      previous.maxPage != null &&
      previous.maxPage! > 0 &&
      maxPage != null &&
      maxPage > 0 &&
      maxPage != previous.maxPage;

  bool timeChanged(String? oldV, String? newV) {
    final o = _normTime(oldV);
    final n = _normTime(newV);
    return o != null && n != null && o != n;
  }

  final timeSignal =
      detectUpdateTime &&
      !(onlyIgnoredChaptersAdded && !pageSignal) &&
      (timeChanged(previous.updateTime, updateTime) ||
          timeChanged(previous.uploadTime, uploadTime));

  if (!detectChapters) newChapters = const <FollowChapterEntry>[];
  if (!chapterSignal && !pageSignal && !timeSignal) {
    return FollowDiffResult(snapshot: build());
  }
  final event = FollowUpdateEvent(
    sourceKey: sourceKey,
    comicId: comicId,
    title: title.isNotEmpty ? title : previous.title,
    cover: cover.isNotEmpty ? cover : previous.cover,
    newChapters: newChapters,
    oldChapterCount: previous.chapterCount,
    newChapterCount: incomingCount,
    oldMaxPage: previous.maxPage,
    newMaxPage: (maxPage != null && maxPage > 0) ? maxPage : previous.maxPage,
    oldUpdateTime: previous.updateTime,
    newUpdateTime: _normTime(updateTime) ?? previous.updateTime,
    detectedAtMs: nowMs,
    hasNewChapters: chapterSignal,
    hasPageChange: pageSignal,
    hasTimeChange: timeSignal,
  );
  return FollowDiffResult(
    snapshot: build(lastEventAtMs: nowMs),
    event: event,
  );
}

class FollowChapterGroupStatus {
  final String groupName;
  final int totalChapters;
  final int readChapters;
  final int unreadChapters;
  final String? nextUnreadChapterTitle;
  final String? latestChapterTitle;
  final bool hasReadProgress;
  final bool ignored;
  final int maxReadIndex;
  final int trailingUnreadCount;

  const FollowChapterGroupStatus({
    required this.groupName,
    required this.totalChapters,
    required this.readChapters,
    required this.unreadChapters,
    this.nextUnreadChapterTitle,
    this.latestChapterTitle,
    this.hasReadProgress = false,
    this.ignored = false,
    this.maxReadIndex = -1,
    this.trailingUnreadCount = 0,
  });
}

class FollowCatchUpItem {
  final String workKey;
  final String memberKey;
  final String title;
  final String cover;
  final int totalChapters;
  final int readChapters;
  final int unreadChapters;
  final String? nextUnreadChapterTitle;
  final String? latestChapterTitle;
  final List<FollowChapterGroupStatus> groupStatuses;
  final String? activeGroupName;

  const FollowCatchUpItem({
    required this.workKey,
    required this.memberKey,
    required this.title,
    required this.cover,
    required this.totalChapters,
    required this.readChapters,
    required this.unreadChapters,
    this.nextUnreadChapterTitle,
    this.latestChapterTitle,
    this.groupStatuses = const [],
    this.activeGroupName,
  });
}

/// Match a chapter against History.readEpisode using both exact keys
/// (`group::id` / `id`) and the reader's 1-based positional encoding
/// (`"$groupIndex1Based-$chapterIndexInGroup1Based"` for grouped chapters,
/// `"$chapterIndexInGroup1Based"` for flat chapters; see reader.dart:2441,2445).
bool _isChapterRead(
  FollowChapterEntry c, {
  required int groupIndex1Based,
  required int chapterIndexInGroup1Based,
  required bool isGrouped,
  required Set<String> readEpisodeKeys,
}) {
  if (readEpisodeKeys.contains(c.key) || readEpisodeKeys.contains(c.id)) {
    return true;
  }
  if (isGrouped) {
    return readEpisodeKeys.contains(
      '$groupIndex1Based-$chapterIndexInGroup1Based',
    );
  }
  return readEpisodeKeys.contains('$chapterIndexInGroup1Based');
}

/// Per-group reading progress for one work snapshot, assigning original
/// 1-based positional group indices before marking [ignoredChapterGroups].
/// Returns an empty list when the snapshot has no chapters.
List<FollowChapterGroupStatus> computeFollowChapterGroupStatuses({
  required FollowWorkSnapshot? snapshot,
  Set<String> readEpisodeKeys = const {},
  Set<String> ignoredChapterGroups = const {},
}) {
  final chapters = snapshot?.chapters ?? const <FollowChapterEntry>[];
  if (chapters.isEmpty) return const [];
  final byGroup = <String, List<FollowChapterEntry>>{};
  for (final c in chapters) {
    byGroup.putIfAbsent(c.group, () => <FollowChapterEntry>[]).add(c);
  }
  final isGrouped =
      byGroup.length > 1 ||
      (byGroup.length == 1 && byGroup.keys.first.isNotEmpty);
  final statuses = <FollowChapterGroupStatus>[];
  var groupIdx = 0;
  for (final entry in byGroup.entries) {
    groupIdx++;
    final groupChapters = entry.value;
    var readCount = 0;
    var maxReadIndex = -1;
    String? firstUnread;
    final readFlags = List<bool>.filled(groupChapters.length, false);
    for (var i = 0; i < groupChapters.length; i++) {
      final c = groupChapters[i];
      final isRead = _isChapterRead(
        c,
        groupIndex1Based: groupIdx,
        chapterIndexInGroup1Based: i + 1,
        isGrouped: isGrouped,
        readEpisodeKeys: readEpisodeKeys,
      );
      readFlags[i] = isRead;
      if (isRead) {
        readCount++;
        maxReadIndex = i;
      } else {
        firstUnread ??= c.title;
      }
    }
    var trailingUnread = 0;
    String? nextUnread;
    if (maxReadIndex >= 0) {
      for (var j = maxReadIndex + 1; j < groupChapters.length; j++) {
        if (!readFlags[j]) {
          trailingUnread++;
          nextUnread ??= groupChapters[j].title;
        }
      }
    } else {
      trailingUnread = groupChapters.length;
      nextUnread = firstUnread;
    }
    final ignored =
        entry.key.isNotEmpty && ignoredChapterGroups.contains(entry.key);
    statuses.add(
      FollowChapterGroupStatus(
        groupName: entry.key,
        totalChapters: groupChapters.length,
        readChapters: readCount,
        unreadChapters: groupChapters.length - readCount,
        nextUnreadChapterTitle: nextUnread,
        latestChapterTitle: groupChapters.last.title,
        hasReadProgress: readCount > 0,
        ignored: ignored,
        maxReadIndex: maxReadIndex,
        trailingUnreadCount: trailingUnread,
      ),
    );
  }
  return statuses;
}

/// Unread backlog for one work. Chapter snapshot wins (exact unread
/// ids + reader 1-based positional keys); multi-group comics isolate a
/// single primary group so untouched groups (e.g. tankobon/extras) do not
/// inflate or mix counts, and trailing unread avoids jumping back to
/// skipped middle chapters. [ignoredChapterGroups] excludes groups only
/// after assigning original 1-based positional group indices.
/// Otherwise falls back to chapterCount - historyEp.
FollowCatchUpItem? computeFollowCatchUpItem({
  required TopicWorkItem work,
  required FollowWorkSnapshot? snapshot,
  Set<String> readEpisodeKeys = const {},
  int minUnreadChapters = 1,
  Set<String> ignoredChapterGroups = const {},
}) {
  final minUnread = minUnreadChapters.clamp(1, 200);
  final memberKey = work.memberKeys.isNotEmpty
      ? work.memberKeys.first
      : work.workKey;
  FollowCatchUpItem? make({
    required int total,
    required int read,
    int? unreadOverride,
    String? nextTitle,
    String? latestTitle,
    List<FollowChapterGroupStatus> groupStatuses = const [],
    String? activeGroupName,
  }) {
    final unread = unreadOverride ?? (total - read);
    if (unread < minUnread) return null;
    return FollowCatchUpItem(
      workKey: work.workKey,
      memberKey: memberKey,
      title: work.title ?? snapshot?.title ?? '',
      cover: work.cover ?? snapshot?.cover ?? '',
      totalChapters: total,
      readChapters: read,
      unreadChapters: unread,
      nextUnreadChapterTitle: nextTitle,
      latestChapterTitle: latestTitle,
      groupStatuses: groupStatuses,
      activeGroupName: activeGroupName,
    );
  }

  final statuses = computeFollowChapterGroupStatuses(
    snapshot: snapshot,
    readEpisodeKeys: readEpisodeKeys,
    ignoredChapterGroups: ignoredChapterGroups,
  );
  if (statuses.isNotEmpty) {
    final tracked = [
      for (final g in statuses)
        if (!g.ignored) g,
    ];
    if (tracked.isEmpty) return null;
    if (statuses.length == 1) {
      final single = tracked.first;
      return make(
        total: single.totalChapters,
        read: single.readChapters,
        unreadOverride: single.trailingUnreadCount,
        nextTitle: single.nextUnreadChapterTitle,
        latestTitle: single.latestChapterTitle,
        groupStatuses: statuses,
        activeGroupName: single.groupName.isEmpty ? null : single.groupName,
      );
    }
    final withProgress = [
      for (final g in tracked)
        if (g.hasReadProgress) g,
    ];
    final withTrailing = [
      for (final g in withProgress)
        if (g.trailingUnreadCount > 0) g,
    ];
    final FollowChapterGroupStatus primary;
    if (withTrailing.isNotEmpty) {
      withTrailing.sort((a, b) {
        final byTotal = b.totalChapters.compareTo(a.totalChapters);
        if (byTotal != 0) return byTotal;
        return b.readChapters.compareTo(a.readChapters);
      });
      primary = withTrailing.first;
    } else if (withProgress.isNotEmpty) {
      return null;
    } else {
      primary = tracked.first;
    }
    return make(
      total: primary.totalChapters,
      read: primary.readChapters,
      unreadOverride: primary.trailingUnreadCount,
      nextTitle: primary.nextUnreadChapterTitle,
      latestTitle: primary.latestChapterTitle,
      groupStatuses: statuses,
      activeGroupName: primary.groupName.isEmpty ? null : primary.groupName,
    );
  }
  final total = snapshot?.chapterCount ?? work.chapterCount ?? 0;
  final ep = work.historyEp;
  if (total > 0 && ep != null && total > ep) {
    return make(total: total, read: ep < 0 ? 0 : ep);
  }
  return null;
}

/// Cold-start fallback for direct single-work follows not yet in
/// favorites/history pools. Only non-local keys present in
/// [config.followedWorkKeys] and missing from [existingWorks] (by
/// workKey or memberKeys) are synthesized from [snapshotsByWorkKey].
List<TopicWorkItem> synthesizeFollowedWorksFromSnapshots({
  required List<TopicWorkItem> existingWorks,
  required TopicFollowConfig config,
  required Map<String, FollowWorkSnapshot> snapshotsByWorkKey,
}) {
  if (config.followedWorkKeys.isEmpty || snapshotsByWorkKey.isEmpty) {
    return const [];
  }
  final existingKeys = <String>{
    for (final w in existingWorks) ...[w.workKey, ...w.memberKeys],
  };
  final out = <TopicWorkItem>[];
  final seen = <String>{};
  for (final rawKey in config.followedWorkKeys) {
    final key = rawKey.trim();
    if (key.isEmpty || key.startsWith('local@')) continue;
    if (existingKeys.contains(key) || !seen.add(key)) continue;
    final snap = snapshotsByWorkKey[key];
    if (snap == null) continue;
    out.add(
      TopicWorkItem(
        workKey: snap.workKey,
        memberKeys: [snap.workKey],
        title: snap.title.isNotEmpty ? snap.title : null,
        cover: snap.cover.isNotEmpty ? snap.cover : null,
        chapterCount: snap.chapterCount > 0 ? snap.chapterCount : null,
      ),
    );
    existingKeys.add(snap.workKey);
  }
  return out;
}

class FollowWorkChangeSummary {
  final Map<String, List<FollowChapterEntry>> newChaptersByGroup;
  final ({int oldMaxPage, int newMaxPage})? pageChange;
  final ({String oldTime, String newTime})? updateTimeChange;
  final FollowCatchUpItem? catchUp;
  final ({
    int? ep,
    int? page,
    int? maxPage,
    String? groupName,
    String? chapterTitle,
  })?
  lastProgress;
  final bool isLocalOnly;
  final bool hasAnySnapshotChange;
  final int unseenNewChapterCount;

  const FollowWorkChangeSummary({
    this.newChaptersByGroup = const {},
    this.pageChange,
    this.updateTimeChange,
    this.catchUp,
    this.lastProgress,
    this.isLocalOnly = false,
    this.hasAnySnapshotChange = false,
    this.unseenNewChapterCount = 0,
  });
}

FollowWorkChangeSummary buildFollowWorkChangeSummary({
  required TopicWorkItem work,
  FollowWorkSnapshot? snapshot,
  FollowUpdateEvent? latestEvent,
  FollowCatchUpItem? catchUp,
  bool isLocalOnly = false,
  int? lastReadEp,
  int? lastReadPage,
  int? lastReadMaxPage,
  String? lastReadGroupName,
}) {
  final byGroup = <String, List<FollowChapterEntry>>{};
  if (latestEvent != null && latestEvent.newChapters.isNotEmpty) {
    for (final c in latestEvent.newChapters) {
      byGroup.putIfAbsent(c.group, () => <FollowChapterEntry>[]).add(c);
    }
  }
  final ({int oldMaxPage, int newMaxPage})? pageChange =
      (latestEvent != null &&
          latestEvent.hasPageChange &&
          latestEvent.oldMaxPage != null &&
          latestEvent.newMaxPage != null)
      ? (
          oldMaxPage: latestEvent.oldMaxPage!,
          newMaxPage: latestEvent.newMaxPage!,
        )
      : null;
  final ({String oldTime, String newTime})? updateTimeChange =
      (latestEvent != null &&
          latestEvent.hasTimeChange &&
          latestEvent.newUpdateTime != null)
      ? (
          oldTime: latestEvent.oldUpdateTime ?? '',
          newTime: latestEvent.newUpdateTime!,
        )
      : null;
  final ep = lastReadEp ?? work.historyEp;
  final page = lastReadPage ?? work.historyPage;
  final maxPage = lastReadMaxPage ?? work.historyMaxPage;
  final groupName = lastReadGroupName ?? catchUp?.activeGroupName;
  String? chapterTitle;
  final chapters = snapshot?.chapters ?? const <FollowChapterEntry>[];
  if (ep != null && ep > 0 && chapters.isNotEmpty) {
    if (groupName != null && groupName.isNotEmpty) {
      final groupChapters = [
        for (final c in chapters)
          if (c.group == groupName) c,
      ];
      if (ep <= groupChapters.length) {
        chapterTitle = groupChapters[ep - 1].title;
      }
    } else if (ep <= chapters.length) {
      final distinctGroups = {for (final c in chapters) c.group};
      if (distinctGroups.length <= 1) {
        chapterTitle = chapters[ep - 1].title;
      }
    }
  }
  final hasProgress =
      ep != null || page != null || (groupName != null && groupName.isNotEmpty);
  final hasAnyChange =
      byGroup.isNotEmpty || pageChange != null || updateTimeChange != null;
  final unseenCount = (latestEvent != null && !latestEvent.seen)
      ? latestEvent.newChapters.length
      : 0;
  return FollowWorkChangeSummary(
    newChaptersByGroup: byGroup,
    pageChange: pageChange,
    updateTimeChange: updateTimeChange,
    catchUp: catchUp,
    lastProgress: hasProgress
        ? (
            ep: ep,
            page: page,
            maxPage: maxPage,
            groupName: groupName,
            chapterTitle: chapterTitle,
          )
        : null,
    isLocalOnly: isLocalOnly,
    hasAnySnapshotChange: hasAnyChange,
    unseenNewChapterCount: unseenCount,
  );
}

class HeroReminderState {
  final String targetKey;
  final String lastAckFingerprint;
  final int lastAckAtMs;
  final String lastShownFingerprint;
  final int lastShownAtMs;
  final String dayBucket;
  final int dayShownCount;
  const HeroReminderState({
    required this.targetKey,
    this.lastAckFingerprint = '',
    this.lastAckAtMs = 0,
    this.lastShownFingerprint = '',
    this.lastShownAtMs = 0,
    this.dayBucket = '',
    this.dayShownCount = 0,
  });
}

class CatchUpReminderState {
  final String targetKey;
  final String lastAckFingerprint;
  final int lastAckAtMs;
  final int periodStartMs;
  final int periodShownCount;
  final int periodAckCount;
  const CatchUpReminderState({
    required this.targetKey,
    this.lastAckFingerprint = '',
    this.lastAckAtMs = 0,
    this.periodStartMs = 0,
    this.periodShownCount = 0,
    this.periodAckCount = 0,
  });
}

/// A followed work that still has trailing unread chapters in tracked groups
/// and has been idle for at least `staleDays`.
class FollowStaleItem {
  final String workKey;
  final String memberKey;
  final String title;
  final String cover;
  final String? activeGroupName;
  final int unreadChapters;
  final int idleDays;
  final int referenceAtMs;
  final FollowCatchUpItem catchUp;

  const FollowStaleItem({
    required this.workKey,
    required this.memberKey,
    required this.title,
    required this.cover,
    this.activeGroupName,
    required this.unreadChapters,
    required this.idleDays,
    required this.referenceAtMs,
    required this.catchUp,
  });
}

/// Computes whether a followed work qualifies as a stale/idle reminder.
/// Pure function with zero SQLite access.
FollowStaleItem? computeFollowStaleItem({
  required TopicWorkItem work,
  required FollowWorkSnapshot? snapshot,
  Set<String> readEpisodeKeys = const {},
  Set<String> ignoredChapterGroups = const {},
  int staleDays = 14,
  int? snoozeUntilMs,
  required int nowMs,
}) {
  if (snoozeUntilMs != null && snoozeUntilMs > 0 && nowMs < snoozeUntilMs) {
    return null;
  }
  final catchUp = computeFollowCatchUpItem(
    work: work,
    snapshot: snapshot,
    readEpisodeKeys: readEpisodeKeys,
    minUnreadChapters: 1,
    ignoredChapterGroups: ignoredChapterGroups,
  );
  if (catchUp == null) return null;

  int? firstPositive(Iterable<int?> candidates) {
    for (final v in candidates) {
      if (v != null && v > 0) return v;
    }
    return null;
  }

  final refMs = firstPositive([
    work.lastReadAtMs,
    work.addedAtMs,
    snapshot?.lastEventAtMs,
    snapshot?.lastCheckAtMs,
  ]);
  if (refMs == null) return null;

  final thresholdDays = staleDays.clamp(1, 365);
  final elapsedMs = nowMs - refMs;
  if (elapsedMs < thresholdDays * 86400000) return null;

  return FollowStaleItem(
    workKey: work.workKey,
    memberKey: catchUp.memberKey,
    title: catchUp.title,
    cover: catchUp.cover,
    activeGroupName: catchUp.activeGroupName,
    unreadChapters: catchUp.unreadChapters,
    idleDays: elapsedMs ~/ 86400000,
    referenceAtMs: refMs,
    catchUp: catchUp,
  );
}

/// Lightweight O(1) snapshot published for the main navigation bar badge.
class FollowNavBadgeSnapshot {
  final int unseenUpdates;
  final int staleCount;
  final int catchUpCount;
  final String? singleReminderWorkKey;
  final String? singleReminderTitle;

  const FollowNavBadgeSnapshot({
    this.unseenUpdates = 0,
    this.staleCount = 0,
    this.catchUpCount = 0,
    this.singleReminderWorkKey,
    this.singleReminderTitle,
  });

  @override
  bool operator ==(Object other) =>
      other is FollowNavBadgeSnapshot &&
      unseenUpdates == other.unseenUpdates &&
      staleCount == other.staleCount &&
      catchUpCount == other.catchUpCount &&
      singleReminderWorkKey == other.singleReminderWorkKey &&
      singleReminderTitle == other.singleReminderTitle;

  @override
  int get hashCode => Object.hash(
    unseenUpdates,
    staleCount,
    catchUpCount,
    singleReminderWorkKey,
    singleReminderTitle,
  );
}

class FollowUpdateStore {
  FollowUpdateStore._({String? dbPathOverride})
    : _dbPathOverride = dbPathOverride;

  static final FollowUpdateStore _instance = FollowUpdateStore._();

  factory FollowUpdateStore() => _instance;

  factory FollowUpdateStore.forTesting({required String dbPath}) =>
      FollowUpdateStore._(dbPathOverride: dbPath);

  final String? _dbPathOverride;
  Database? _db;
  bool _openFailed = false;
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);
  ValueNotifier<int> get revision => _revision;

  final ValueNotifier<FollowNavBadgeSnapshot> _navBadgeState =
      ValueNotifier<FollowNavBadgeSnapshot>(const FollowNavBadgeSnapshot());
  ValueNotifier<FollowNavBadgeSnapshot> get navBadgeState => _navBadgeState;

  void publishNavBadgeState(FollowNavBadgeSnapshot next) {
    if (_navBadgeState.value == next) return;
    _navBadgeState.value = next;
  }

  String get _resolvedDbPath =>
      _dbPathOverride ?? '${App.dataPath}/$followUpdateSnapshotDbName';

  void dispose() {
    try {
      _db?.dispose();
    } catch (_) {}
    _db = null;
    _openFailed = false;
  }

  void _bump() => _revision.value++;

  /// Read handle: never creates the file. Returns (db, closeAfter).
  (Database?, bool) _openExistingDbIfAny() {
    if (_db != null) return (_db, false);
    try {
      if (!File(_resolvedDbPath).existsSync()) return (null, false);
      final db = sqlite3.open(_resolvedDbPath, mode: OpenMode.readOnly);
      db.execute('PRAGMA query_only = ON;');
      return (db, true);
    } catch (_) {
      return (null, false);
    }
  }

  Database? _ensureDb() {
    if (_db != null) return _db;
    if (_openFailed) return null;
    try {
      final path = _resolvedDbPath;
      final parent = File(path).parent;
      if (!parent.existsSync()) parent.createSync(recursive: true);
      final db = sqlite3.open(path);
      db.execute('PRAGMA journal_mode=WAL;');
      db.execute('PRAGMA synchronous=NORMAL;');
      db.execute('''
        CREATE TABLE IF NOT EXISTS fu_work(
          source_key TEXT NOT NULL,
          comic_id TEXT NOT NULL,
          title TEXT NOT NULL DEFAULT '',
          cover TEXT NOT NULL DEFAULT '',
          update_time TEXT,
          upload_time TEXT,
          max_page INTEGER,
          chapters_json TEXT NOT NULL DEFAULT '[]',
          chapter_count INTEGER NOT NULL DEFAULT 0,
          last_check_at INTEGER NOT NULL DEFAULT 0,
          last_event_at INTEGER,
          PRIMARY KEY(source_key, comic_id)
        );''');
      db.execute('''
        CREATE TABLE IF NOT EXISTS fu_event(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          source_key TEXT NOT NULL,
          comic_id TEXT NOT NULL,
          title TEXT NOT NULL DEFAULT '',
          cover TEXT NOT NULL DEFAULT '',
          new_chapters_json TEXT NOT NULL DEFAULT '[]',
          old_chapter_count INTEGER NOT NULL DEFAULT 0,
          new_chapter_count INTEGER NOT NULL DEFAULT 0,
          old_max_page INTEGER,
          new_max_page INTEGER,
          old_update_time TEXT,
          new_update_time TEXT,
          detected_at INTEGER NOT NULL DEFAULT 0,
          seen INTEGER NOT NULL DEFAULT 0,
          has_new_chapters INTEGER NOT NULL DEFAULT 0,
          has_page_change INTEGER NOT NULL DEFAULT 0,
          has_time_change INTEGER NOT NULL DEFAULT 0
        );''');
      db.execute('''
        CREATE TABLE IF NOT EXISTS fu_hero_reminder(
          target_key TEXT PRIMARY KEY,
          last_ack_fingerprint TEXT NOT NULL DEFAULT '',
          last_ack_at_ms INTEGER NOT NULL DEFAULT 0,
          last_shown_fingerprint TEXT NOT NULL DEFAULT '',
          last_shown_at_ms INTEGER NOT NULL DEFAULT 0,
          day_bucket TEXT NOT NULL DEFAULT '',
          day_shown_count INTEGER NOT NULL DEFAULT 0
        );''');
      db.execute('''
        CREATE TABLE IF NOT EXISTS fu_catchup_reminder(
          target_key TEXT PRIMARY KEY,
          last_ack_fingerprint TEXT NOT NULL DEFAULT '',
          last_ack_at_ms INTEGER NOT NULL DEFAULT 0,
          period_start_ms INTEGER NOT NULL DEFAULT 0,
          period_shown_count INTEGER NOT NULL DEFAULT 0,
          period_ack_count INTEGER NOT NULL DEFAULT 0
        );''');
      _db = db;
      return db;
    } catch (_) {
      _openFailed = true;
      return null;
    }
  }

  static List<FollowChapterEntry> _decodeChapters(dynamic raw) {
    try {
      final decoded = jsonDecode('${raw ?? '[]'}');
      if (decoded is! List) return const [];
      return [
        for (final e in decoded)
          if (FollowChapterEntry.fromJson(e) != null)
            FollowChapterEntry.fromJson(e)!,
      ];
    } catch (_) {
      return const [];
    }
  }

  static FollowWorkSnapshot _snapshotFromRow(Row r) => FollowWorkSnapshot(
    sourceKey: '${r['source_key']}',
    comicId: '${r['comic_id']}',
    title: '${r['title'] ?? ''}',
    cover: '${r['cover'] ?? ''}',
    updateTime: r['update_time'] as String?,
    uploadTime: r['upload_time'] as String?,
    maxPage: (r['max_page'] as num?)?.toInt(),
    chapters: _decodeChapters(r['chapters_json']),
    chapterCount: (r['chapter_count'] as num?)?.toInt() ?? 0,
    lastCheckAtMs: (r['last_check_at'] as num?)?.toInt() ?? 0,
    lastEventAtMs: (r['last_event_at'] as num?)?.toInt(),
  );

  static FollowUpdateEvent _eventFromRow(Row r) => FollowUpdateEvent(
    id: (r['id'] as num?)?.toInt(),
    sourceKey: '${r['source_key']}',
    comicId: '${r['comic_id']}',
    title: '${r['title'] ?? ''}',
    cover: '${r['cover'] ?? ''}',
    newChapters: _decodeChapters(r['new_chapters_json']),
    oldChapterCount: (r['old_chapter_count'] as num?)?.toInt() ?? 0,
    newChapterCount: (r['new_chapter_count'] as num?)?.toInt() ?? 0,
    oldMaxPage: (r['old_max_page'] as num?)?.toInt(),
    newMaxPage: (r['new_max_page'] as num?)?.toInt(),
    oldUpdateTime: r['old_update_time'] as String?,
    newUpdateTime: r['new_update_time'] as String?,
    detectedAtMs: (r['detected_at'] as num?)?.toInt() ?? 0,
    seen: ((r['seen'] as num?)?.toInt() ?? 0) != 0,
    hasNewChapters: ((r['has_new_chapters'] as num?)?.toInt() ?? 0) != 0,
    hasPageChange: ((r['has_page_change'] as num?)?.toInt() ?? 0) != 0,
    hasTimeChange: ((r['has_time_change'] as num?)?.toInt() ?? 0) != 0,
  );

  FollowWorkSnapshot? getWorkSnapshot(String sourceKey, String comicId) {
    final (db, closeAfter) = _openExistingDbIfAny();
    if (db == null) return null;
    try {
      final rows = db.select(
        'SELECT * FROM fu_work WHERE source_key = ? AND comic_id = ?',
        [sourceKey, comicId],
      );
      return rows.isEmpty ? null : _snapshotFromRow(rows.first);
    } catch (_) {
      return null;
    } finally {
      if (closeAfter) db.dispose();
    }
  }

  List<FollowWorkSnapshot> getAllSnapshots() {
    final (db, closeAfter) = _openExistingDbIfAny();
    if (db == null) return const [];
    try {
      return [
        for (final r in db.select(
          'SELECT * FROM fu_work ORDER BY source_key, comic_id',
        ))
          _snapshotFromRow(r),
      ];
    } catch (_) {
      return const [];
    } finally {
      if (closeAfter) db.dispose();
    }
  }

  List<FollowUpdateEvent> listEvents({
    bool unseenOnly = false,
    int limit = 200,
  }) {
    final (db, closeAfter) = _openExistingDbIfAny();
    if (db == null) return const [];
    try {
      final rows = db.select(
        'SELECT * FROM fu_event ${unseenOnly ? 'WHERE seen = 0' : ''} '
        'ORDER BY detected_at DESC, id DESC LIMIT ?',
        [limit.clamp(1, 1000)],
      );
      return [for (final r in rows) _eventFromRow(r)];
    } catch (_) {
      return const [];
    } finally {
      if (closeAfter) db.dispose();
    }
  }

  /// Read-only lookup of the latest recorded update event per `source@id`
  /// work key. Never creates the database file.
  Map<String, FollowUpdateEvent> latestEventsByWorkKeys(
    Iterable<String> workKeys,
  ) {
    final pairs = <(String, String)>[];
    final seen = <String>{};
    for (final raw in workKeys) {
      final key = raw.trim();
      if (key.isEmpty || !seen.add(key)) continue;
      final sep = key.indexOf('@');
      if (sep <= 0 || sep >= key.length - 1) continue;
      pairs.add((key.substring(0, sep), key.substring(sep + 1)));
    }
    if (pairs.isEmpty) return const {};
    final (db, closeAfter) = _openExistingDbIfAny();
    if (db == null) return const {};
    try {
      final out = <String, FollowUpdateEvent>{};
      final stmt = db.prepare(
        'SELECT * FROM fu_event WHERE source_key = ? AND comic_id = ? '
        'ORDER BY detected_at DESC, id DESC LIMIT 1',
      );
      try {
        for (final (sourceKey, comicId) in pairs) {
          final rows = stmt.select([sourceKey, comicId]);
          if (rows.isNotEmpty) {
            final ev = _eventFromRow(rows.first);
            out[ev.workKey] = ev;
          }
        }
      } finally {
        stmt.dispose();
      }
      return out;
    } catch (_) {
      return const {};
    } finally {
      if (closeAfter) db.dispose();
    }
  }

  /// Read-only unified index combining `fu_work` snapshots and the latest
  /// `fu_event` diff per `source@id` work key (ordered by `detected_at DESC,
  /// id DESC`). Never creates the database file and avoids N+1 queries.
  TopicObservedUpdateIndex loadObservedUpdateIndex({int eventLimit = 500}) {
    final (db, closeAfter) = _openExistingDbIfAny();
    if (db == null) return const TopicObservedUpdateIndex.empty();
    try {
      final snapRows = db.select(
        'SELECT source_key, comic_id, chapter_count, last_check_at '
        'FROM fu_work',
      );
      final snapshots = <String, ({int chapterCount, int lastCheckAtMs})>{};
      for (final r in snapRows) {
        final key = '${r['source_key']}@${r['comic_id']}';
        snapshots[key] = (
          chapterCount: (r['chapter_count'] as num?)?.toInt() ?? 0,
          lastCheckAtMs: (r['last_check_at'] as num?)?.toInt() ?? 0,
        );
      }

      final eventRows = db.select(
        'SELECT source_key, comic_id, new_chapters_json, '
        'old_chapter_count, new_chapter_count, '
        'detected_at, seen, '
        'has_new_chapters, has_page_change, has_time_change '
        'FROM fu_event '
        'ORDER BY detected_at DESC, id DESC LIMIT ?',
        [eventLimit.clamp(1, 5000)],
      );

      final byKey = <String, TopicObservedWorkDiff>{};
      for (final r in eventRows) {
        final key = '${r['source_key']}@${r['comic_id']}';
        if (byKey.containsKey(key)) continue;
        final snap = snapshots[key];
        final newChapters = _decodeChapters(r['new_chapters_json']);
        final oldCount = (r['old_chapter_count'] as num?)?.toInt() ?? 0;
        final newCount = (r['new_chapter_count'] as num?)?.toInt() ?? 0;
        final deltaCount = newCount > oldCount ? newCount - oldCount : 0;
        final addedChapterCount = deltaCount >= newChapters.length
            ? deltaCount
            : newChapters.length;
        final titles = <String>[];
        for (final ch in newChapters) {
          final t = ch.title.trim();
          if (t.isNotEmpty) {
            titles.add(t);
            if (titles.length >= 5) break;
          }
        }
        final seen = ((r['seen'] as num?)?.toInt() ?? 0) != 0;
        byKey[key] = TopicObservedWorkDiff(
          workKey: key,
          latestEventAtMs: (r['detected_at'] as num?)?.toInt() ?? 0,
          lastCheckAtMs: snap?.lastCheckAtMs ?? 0,
          chapterCount: snap?.chapterCount ?? newCount,
          addedChapterCount: addedChapterCount,
          newChapterTitles: List.unmodifiable(titles),
          hasNewChapters: ((r['has_new_chapters'] as num?)?.toInt() ?? 0) != 0,
          hasPageChange: ((r['has_page_change'] as num?)?.toInt() ?? 0) != 0,
          hasTimeChange: ((r['has_time_change'] as num?)?.toInt() ?? 0) != 0,
          unseen: !seen,
        );
      }

      for (final entry in snapshots.entries) {
        byKey.putIfAbsent(
          entry.key,
          () => TopicObservedWorkDiff(
            workKey: entry.key,
            lastCheckAtMs: entry.value.lastCheckAtMs,
            chapterCount: entry.value.chapterCount,
          ),
        );
      }

      if (byKey.isEmpty) return const TopicObservedUpdateIndex.empty();
      return TopicObservedUpdateIndex(byKey: Map.unmodifiable(byKey));
    } catch (_) {
      return const TopicObservedUpdateIndex.empty();
    } finally {
      if (closeAfter) db.dispose();
    }
  }

  int countUnseenEvents() {
    final (db, closeAfter) = _openExistingDbIfAny();
    if (db == null) return 0;
    try {
      final rows = db.select(
        'SELECT COUNT(*) AS c FROM fu_event WHERE seen = 0',
      );
      return rows.isEmpty ? 0 : ((rows.first['c'] as num?)?.toInt() ?? 0);
    } catch (_) {
      return 0;
    } finally {
      if (closeAfter) db.dispose();
    }
  }

  /// One transaction: read previous, diff, upsert work, insert event.
  FollowDiffResult recordObservation({
    required String sourceKey,
    required String comicId,
    String title = '',
    String cover = '',
    String? updateTime,
    String? uploadTime,
    int? maxPage,
    List<FollowChapterEntry> chapters = const [],
    int? chapterCount,
    bool chaptersKnown = true,
    bool detectChapters = true,
    bool detectPages = true,
    bool detectUpdateTime = true,
    bool markEventSeenImmediately = false,
    Set<String> ignoredChapterGroups = const {},
    required int nowMs,
  }) {
    final db = _ensureDb();
    if (db == null) {
      return diffFollowWorkSnapshot(
        previous: null,
        sourceKey: sourceKey,
        comicId: comicId,
        title: title,
        cover: cover,
        updateTime: updateTime,
        uploadTime: uploadTime,
        maxPage: maxPage,
        chapters: chapters,
        chapterCount: chapterCount,
        chaptersKnown: chaptersKnown,
        detectChapters: detectChapters,
        detectPages: detectPages,
        detectUpdateTime: detectUpdateTime,
        ignoredChapterGroups: ignoredChapterGroups,
        nowMs: nowMs,
      );
    }
    late FollowDiffResult result;
    db.execute('BEGIN IMMEDIATE;');
    try {
      final rows = db.select(
        'SELECT * FROM fu_work WHERE source_key = ? AND comic_id = ?',
        [sourceKey, comicId],
      );
      final previous = rows.isEmpty ? null : _snapshotFromRow(rows.first);
      result = diffFollowWorkSnapshot(
        previous: previous,
        sourceKey: sourceKey,
        comicId: comicId,
        title: title,
        cover: cover,
        updateTime: updateTime,
        uploadTime: uploadTime,
        maxPage: maxPage,
        chapters: chapters,
        chapterCount: chapterCount,
        chaptersKnown: chaptersKnown,
        detectChapters: detectChapters,
        detectPages: detectPages,
        detectUpdateTime: detectUpdateTime,
        ignoredChapterGroups: ignoredChapterGroups,
        nowMs: nowMs,
      );
      final snap = result.snapshot;
      db.execute(
        '''INSERT INTO fu_work(source_key, comic_id, title, cover,
             update_time, upload_time, max_page, chapters_json,
             chapter_count, last_check_at, last_event_at)
           VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT(source_key, comic_id) DO UPDATE SET
             title = excluded.title, cover = excluded.cover,
             update_time = excluded.update_time,
             upload_time = excluded.upload_time,
             max_page = excluded.max_page,
             chapters_json = excluded.chapters_json,
             chapter_count = excluded.chapter_count,
             last_check_at = excluded.last_check_at,
             last_event_at = excluded.last_event_at''',
        [
          snap.sourceKey,
          snap.comicId,
          snap.title,
          snap.cover,
          snap.updateTime,
          snap.uploadTime,
          snap.maxPage,
          jsonEncode([for (final c in snap.chapters) c.toJson()]),
          snap.chapterCount,
          snap.lastCheckAtMs,
          snap.lastEventAtMs,
        ],
      );
      final event = result.event;
      if (event != null) {
        final seenFlag = markEventSeenImmediately ? 1 : 0;
        db.execute(
          '''INSERT INTO fu_event(source_key, comic_id, title, cover,
               new_chapters_json, old_chapter_count, new_chapter_count,
               old_max_page, new_max_page, old_update_time,
               new_update_time, detected_at, seen, has_new_chapters,
               has_page_change, has_time_change)
             VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
          [
            event.sourceKey,
            event.comicId,
            event.title,
            event.cover,
            jsonEncode([for (final c in event.newChapters) c.toJson()]),
            event.oldChapterCount,
            event.newChapterCount,
            event.oldMaxPage,
            event.newMaxPage,
            event.oldUpdateTime,
            event.newUpdateTime,
            event.detectedAtMs,
            seenFlag,
            event.hasNewChapters ? 1 : 0,
            event.hasPageChange ? 1 : 0,
            event.hasTimeChange ? 1 : 0,
          ],
        );
        result = FollowDiffResult(
          snapshot: snap,
          event: event.copyWith(
            id: db.lastInsertRowId,
            seen: markEventSeenImmediately,
          ),
        );
      }
      db.execute('COMMIT;');
    } catch (_) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
    _bump();
    return result;
  }

  void _syncNavUnseenFromDb() {
    final nextUnseen = countUnseenEvents();
    final prev = _navBadgeState.value;
    if (prev.unseenUpdates == nextUnseen) return;
    _navBadgeState.value = FollowNavBadgeSnapshot(
      unseenUpdates: nextUnseen,
      staleCount: prev.staleCount,
      catchUpCount: prev.catchUpCount,
      singleReminderWorkKey:
          nextUnseen == 0 && prev.unseenUpdates == 1 && prev.staleCount == 0
          ? null
          : prev.singleReminderWorkKey,
      singleReminderTitle:
          nextUnseen == 0 && prev.unseenUpdates == 1 && prev.staleCount == 0
          ? null
          : prev.singleReminderTitle,
    );
  }

  void _write(String sql, List<Object?> params) {
    final db = _ensureDb();
    if (db == null) return;
    db.execute(sql, params);
    _syncNavUnseenFromDb();
    _bump();
  }

  void markEventSeen(int eventId) =>
      _write('UPDATE fu_event SET seen = 1 WHERE id = ?', [eventId]);

  void markWorkEventsSeen(String sourceKey, String comicId) => _write(
    'UPDATE fu_event SET seen = 1 WHERE source_key = ? AND comic_id = ?',
    [sourceKey, comicId],
  );

  void markAllEventsSeen() =>
      _write('UPDATE fu_event SET seen = 1 WHERE seen = 0', const []);

  static String heroDayBucket(int nowMs) {
    final d = DateTime.fromMillisecondsSinceEpoch(nowMs);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }

  HeroReminderState? getHeroReminderState(String targetKey) {
    final (db, closeAfter) = _openExistingDbIfAny();
    if (db == null) return null;
    try {
      final rows = db.select(
        'SELECT * FROM fu_hero_reminder WHERE target_key = ?',
        [targetKey],
      );
      if (rows.isEmpty) return null;
      final r = rows.first;
      return HeroReminderState(
        targetKey: '${r['target_key']}',
        lastAckFingerprint: '${r['last_ack_fingerprint'] ?? ''}',
        lastAckAtMs: (r['last_ack_at_ms'] as num?)?.toInt() ?? 0,
        lastShownFingerprint: '${r['last_shown_fingerprint'] ?? ''}',
        lastShownAtMs: (r['last_shown_at_ms'] as num?)?.toInt() ?? 0,
        dayBucket: '${r['day_bucket'] ?? ''}',
        dayShownCount: (r['day_shown_count'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    } finally {
      if (closeAfter) db.dispose();
    }
  }

  void recordHeroReminderShown({
    required String targetKey,
    required String fingerprint,
    required int nowMs,
  }) {
    final db = _ensureDb();
    if (db == null || targetKey.isEmpty) return;
    final today = heroDayBucket(nowMs);
    final prev = getHeroReminderState(targetKey);
    final count = (prev != null && prev.dayBucket == today)
        ? prev.dayShownCount + 1
        : 1;
    db.execute(
      '''INSERT INTO fu_hero_reminder(target_key, last_shown_fingerprint,
           last_shown_at_ms, day_bucket, day_shown_count)
         VALUES(?, ?, ?, ?, ?)
         ON CONFLICT(target_key) DO UPDATE SET
           last_shown_fingerprint = excluded.last_shown_fingerprint,
           last_shown_at_ms = excluded.last_shown_at_ms,
           day_bucket = excluded.day_bucket,
           day_shown_count = excluded.day_shown_count''',
      [targetKey, fingerprint, nowMs, today, count],
    );
    // No revision bump: shown is recorded from home build;
    // bumping would rebuild-loop. Interaction bumps.
  }

  void recordHeroReminderInteraction({
    required String targetKey,
    required String fingerprint,
    required int nowMs,
  }) {
    final db = _ensureDb();
    if (db == null || targetKey.isEmpty) return;
    db.execute(
      '''INSERT INTO fu_hero_reminder(target_key, last_ack_fingerprint,
           last_ack_at_ms) VALUES(?, ?, ?)
         ON CONFLICT(target_key) DO UPDATE SET
           last_ack_fingerprint = excluded.last_ack_fingerprint,
           last_ack_at_ms = excluded.last_ack_at_ms''',
      [targetKey, fingerprint, nowMs],
    );
    _bump();
  }

  bool isHeroReminderEligible({
    required String targetKey,
    required String fingerprint,
    required TopicFollowConfig config,
    required int nowMs,
    bool ignoreFrequencyCooldown = false,
  }) {
    final state = getHeroReminderState(targetKey);
    if (state == null) return true;
    if (fingerprint.isNotEmpty && state.lastAckFingerprint == fingerprint) {
      return false;
    }
    if (state.lastAckFingerprint.isNotEmpty &&
        fingerprint != state.lastAckFingerprint &&
        config.homeHeroNewUpdateBypassesCooldown) {
      return true;
    }
    // HeroFollowFix-1 P1-2: an item already shown this visit
    // must not filter itself out on rebuild; ack above wins.
    if (ignoreFrequencyCooldown) return true;
    switch (config.homeHeroReminderFrequency) {
      case TopicFollowReminderFrequency.unlimited:
        return true;
      case TopicFollowReminderFrequency.dailyLimit:
        return !(state.dayBucket == heroDayBucket(nowMs) &&
            state.dayShownCount >= config.homeHeroReminderMaxPerDay);
      case TopicFollowReminderFrequency.everyNDays:
        final last = state.lastShownAtMs > state.lastAckAtMs
            ? state.lastShownAtMs
            : state.lastAckAtMs;
        if (last <= 0) return true;
        return (nowMs - last) >= config.homeHeroReminderIntervalDays * 86400000;
    }
  }

  CatchUpReminderState? getCatchUpReminderState(String targetKey) {
    final (db, closeAfter) = _openExistingDbIfAny();
    if (db == null) return null;
    try {
      // Existing DBs created before this stage lack the table
      // until a write opens them; treat that as no state.
      final tables = db.select(
        "SELECT name FROM sqlite_master WHERE type='table' AND name='fu_catchup_reminder'",
      );
      if (tables.isEmpty) return null;
      final rows = db.select(
        'SELECT * FROM fu_catchup_reminder WHERE target_key = ?',
        [targetKey],
      );
      if (rows.isEmpty) return null;
      final r = rows.first;
      return CatchUpReminderState(
        targetKey: '${r['target_key']}',
        lastAckFingerprint: '${r['last_ack_fingerprint'] ?? ''}',
        lastAckAtMs: (r['last_ack_at_ms'] as num?)?.toInt() ?? 0,
        periodStartMs: (r['period_start_ms'] as num?)?.toInt() ?? 0,
        periodShownCount: (r['period_shown_count'] as num?)?.toInt() ?? 0,
        periodAckCount: (r['period_ack_count'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    } finally {
      if (closeAfter) db.dispose();
    }
  }

  bool _catchUpInWindow(CatchUpReminderState? state, int nowMs, int days) =>
      state != null &&
      state.periodStartMs > 0 &&
      nowMs - state.periodStartMs < days.clamp(1, 60) * 86400000 &&
      nowMs >= state.periodStartMs;

  void recordCatchUpReminderShown({
    required String targetKey,
    required String fingerprint,
    required int nowMs,
    required int periodDays,
  }) {
    final db = _ensureDb();
    if (db == null || targetKey.isEmpty) return;
    final prev = getCatchUpReminderState(targetKey);
    final inWindow = _catchUpInWindow(prev, nowMs, periodDays);
    db.execute(
      '''INSERT INTO fu_catchup_reminder(target_key, period_start_ms,
           period_shown_count, period_ack_count) VALUES(?, ?, ?, ?)
         ON CONFLICT(target_key) DO UPDATE SET
           period_start_ms = excluded.period_start_ms,
           period_shown_count = excluded.period_shown_count,
           period_ack_count = excluded.period_ack_count''',
      [
        targetKey,
        inWindow ? prev!.periodStartMs : nowMs,
        inWindow ? prev!.periodShownCount + 1 : 1,
        inWindow ? prev!.periodAckCount : 0,
      ],
    );
    // No revision bump (build-path recording).
  }

  void recordCatchUpReminderInteraction({
    required String targetKey,
    required String fingerprint,
    required int nowMs,
    required int periodDays,
  }) {
    final db = _ensureDb();
    if (db == null || targetKey.isEmpty) return;
    final prev = getCatchUpReminderState(targetKey);
    final inWindow = _catchUpInWindow(prev, nowMs, periodDays);
    db.execute(
      '''INSERT INTO fu_catchup_reminder(target_key, last_ack_fingerprint,
           last_ack_at_ms, period_start_ms, period_ack_count,
           period_shown_count)
         VALUES(?, ?, ?, ?, ?, ?)
         ON CONFLICT(target_key) DO UPDATE SET
           last_ack_fingerprint = excluded.last_ack_fingerprint,
           last_ack_at_ms = excluded.last_ack_at_ms,
           period_start_ms = excluded.period_start_ms,
           period_ack_count = excluded.period_ack_count,
           period_shown_count = excluded.period_shown_count''',
      [
        targetKey,
        fingerprint,
        nowMs,
        inWindow ? prev!.periodStartMs : nowMs,
        inWindow ? prev!.periodAckCount + 1 : 1,
        inWindow ? prev!.periodShownCount : 0,
      ],
    );
    _bump();
  }

  bool isCatchUpReminderEligible({
    required String targetKey,
    required String fingerprint,
    required TopicFollowConfig config,
    required int nowMs,
    bool ignoreCooldownThisVisit = false,
    bool ackedThisVisit = false,
    int visitSeed = 0,
  }) {
    if (ackedThisVisit) return false;
    if (ignoreCooldownThisVisit) return true;
    final state = getCatchUpReminderState(targetKey);
    if (config.catchUpReminderFrequency ==
        TopicFollowCatchUpFrequency.unlimited) {
      return !(state != null &&
          fingerprint.isNotEmpty &&
          state.lastAckFingerprint == fingerprint);
    }
    if (_catchUpInWindow(state, nowMs, config.catchUpReminderPeriodDays)) {
      final cap = config.catchUpReminderMaxPerPeriod.clamp(1, 20);
      if (state!.periodShownCount >= cap || state.periodAckCount >= cap) {
        return false;
      }
    }
    if (config.catchUpReminderFrequency == TopicFollowCatchUpFrequency.random) {
      var hash = visitSeed & 0x7fffffff;
      for (final unit in targetKey.codeUnits) {
        hash = ((hash * 31) + unit) & 0x7fffffff;
      }
      return hash % 100 < config.catchUpRandomChancePercent.clamp(5, 100);
    }
    return true;
  }

  void deleteWorkSnapshot(String sourceKey, String comicId) => _write(
    'DELETE FROM fu_work WHERE source_key = ? AND comic_id = ?',
    [sourceKey, comicId],
  );
}
