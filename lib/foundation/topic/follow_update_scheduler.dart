/// Multi-strategy follow-update scheduler (Stage 8-FollowStore-1).
/// Pure due evaluation (injected clock) + deduplicated, throttled
/// batch execution. No UI; triggers are wired by later stages.
library;

import 'dart:async';

import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/topic_engine.dart';

enum FollowCheckTrigger { manual, timer, homeEnter, topicEnter }

Set<String> _disabledExpandedKeys(
  TopicFollowConfig config,
  List<TopicAlbum> albums,
) {
  final out = {...config.networkCheckDisabledWorkKeys};
  for (final album in albums) {
    for (final w in album.works) {
      if (isWorkNetworkCheckDisabled(w, config)) {
        out.add(w.workKey);
        out.addAll(w.memberKeys);
      }
    }
  }
  return out;
}

class FollowCheckDueResult {
  final bool due;
  final bool ignoreWorkCooldown;
  final bool triggeredDailyWindow;
  final String reason;

  const FollowCheckDueResult({
    required this.due,
    this.ignoreWorkCooldown = false,
    this.triggeredDailyWindow = false,
    this.reason = '',
  });
}

/// Pure due decision. All time comes from [nowMs]; the daily target
/// uses local calendar fields of that instant.
FollowCheckDueResult evaluateFollowCheckDue({
  required TopicFollowConfig config,
  required FollowCheckTrigger trigger,
  required int nowMs,
  int? lastRunAtMs,
  int? lastDailyRunAtMs,
}) {
  if (!config.hasAnyFollowTargets) {
    return const FollowCheckDueResult(due: false, reason: 'no-followed-topics');
  }
  if (trigger == FollowCheckTrigger.manual) {
    return const FollowCheckDueResult(
      due: true,
      ignoreWorkCooldown: true,
      reason: 'manual',
    );
  }
  if (config.enableDailyTimeCheck) {
    final now = DateTime.fromMillisecondsSinceEpoch(nowMs);
    final todayTarget = DateTime(
      now.year,
      now.month,
      now.day,
      config.dailyCheckHour.clamp(0, 23),
      config.dailyCheckMinute.clamp(0, 59),
    ).millisecondsSinceEpoch;
    if (nowMs >= todayTarget &&
        (lastDailyRunAtMs == null || lastDailyRunAtMs < todayTarget)) {
      return const FollowCheckDueResult(
        due: true,
        triggeredDailyWindow: true,
        reason: 'daily-window',
      );
    }
  }
  bool cooled(int cooldownMs) =>
      lastRunAtMs == null || nowMs - lastRunAtMs >= cooldownMs;
  switch (trigger) {
    case FollowCheckTrigger.homeEnter:
      if (config.checkOnHomeEnter &&
          cooled(config.entryCooldownMinutes.clamp(0, 1440) * 60000)) {
        return const FollowCheckDueResult(due: true, reason: 'home-enter');
      }
    case FollowCheckTrigger.topicEnter:
      if (config.checkOnTopicEnter &&
          cooled(config.entryCooldownMinutes.clamp(0, 1440) * 60000)) {
        return const FollowCheckDueResult(due: true, reason: 'topic-enter');
      }
    case FollowCheckTrigger.timer:
      if (config.enableIntervalCheck &&
          cooled(config.intervalHours.clamp(1, 720) * 3600000)) {
        return const FollowCheckDueResult(due: true, reason: 'interval');
      }
    case FollowCheckTrigger.manual:
      break;
  }
  return const FollowCheckDueResult(due: false, reason: 'not-due');
}

/// Per-source/topic policy due decision (FollowConfigFlex-1).
/// Daily/interval come from the effective policy; entry switches
/// and entry cooldown stay global. Disabled policy never runs.
FollowCheckDueResult evaluatePolicyFollowDue({
  required EffectiveFollowPolicy policy,
  required TopicFollowConfig config,
  required FollowCheckTrigger trigger,
  required int nowMs,
  int? lastRunAtMs,
  int? lastDailyRunAtMs,
}) {
  if (!policy.enabled) {
    return const FollowCheckDueResult(due: false, reason: 'source-disabled');
  }
  if (!config.hasAnyFollowTargets) {
    return const FollowCheckDueResult(due: false, reason: 'no-followed-topics');
  }
  if (trigger == FollowCheckTrigger.manual) {
    return const FollowCheckDueResult(
      due: true,
      ignoreWorkCooldown: true,
      reason: 'manual',
    );
  }
  if (policy.enableDailyTimeCheck) {
    final now = DateTime.fromMillisecondsSinceEpoch(nowMs);
    final todayTarget = DateTime(
      now.year,
      now.month,
      now.day,
      policy.dailyCheckHour.clamp(0, 23),
      policy.dailyCheckMinute.clamp(0, 59),
    ).millisecondsSinceEpoch;
    if (nowMs >= todayTarget &&
        (lastDailyRunAtMs == null || lastDailyRunAtMs < todayTarget)) {
      return const FollowCheckDueResult(
        due: true,
        triggeredDailyWindow: true,
        reason: 'daily-window',
      );
    }
  }
  bool cooled(int cooldownMs) =>
      lastRunAtMs == null || nowMs - lastRunAtMs >= cooldownMs;
  switch (trigger) {
    case FollowCheckTrigger.homeEnter:
      if (config.checkOnHomeEnter &&
          cooled(config.entryCooldownMinutes.clamp(0, 1440) * 60000)) {
        return const FollowCheckDueResult(due: true, reason: 'home-enter');
      }
    case FollowCheckTrigger.topicEnter:
      if (config.checkOnTopicEnter &&
          cooled(config.entryCooldownMinutes.clamp(0, 1440) * 60000)) {
        return const FollowCheckDueResult(due: true, reason: 'topic-enter');
      }
    case FollowCheckTrigger.timer:
      if (policy.enableIntervalCheck &&
          cooled(policy.intervalHours.clamp(1, 720) * 3600000)) {
        return const FollowCheckDueResult(due: true, reason: 'interval');
      }
    case FollowCheckTrigger.manual:
      break;
  }
  return const FollowCheckDueResult(due: false, reason: 'not-due');
}

/// Per-work schedule due decision (Stage 16-2b).
/// Supports interval cooldown (up to 365 days), weekly target weekdays,
/// and monthly target day (clamped for short months / leap years).
bool isFollowWorkScheduleDue({
  required EffectiveFollowPolicy policy,
  required int lastCheckAtMs,
  required int nowMs,
  int fallbackCheckHour = 0,
}) {
  if (lastCheckAtMs <= 0) return true;
  final now = DateTime.fromMillisecondsSinceEpoch(nowMs);
  final checkHour = (policy.scheduleCheckHour ?? fallbackCheckHour).clamp(
    0,
    23,
  );
  switch (policy.scheduleType) {
    case TopicFollowScheduleType.weekly:
      final weekdays = [
        for (final wd in policy.scheduleWeekdays)
          if (wd >= 1 && wd <= 7) wd,
      ];
      if (weekdays.isEmpty) {
        return nowMs - lastCheckAtMs >=
            policy.workCooldownMinutes.clamp(0, 525600) * 60000;
      }
      int? latestSlotMs;
      for (final wd in weekdays) {
        final daysBack = (now.weekday - wd + 7) % 7;
        var slot = DateTime(now.year, now.month, now.day - daysBack, checkHour);
        if (slot.millisecondsSinceEpoch > nowMs) {
          slot = DateTime(
            now.year,
            now.month,
            now.day - daysBack - 7,
            checkHour,
          );
        }
        final slotMs = slot.millisecondsSinceEpoch;
        if (latestSlotMs == null || slotMs > latestSlotMs) {
          latestSlotMs = slotMs;
        }
      }
      return latestSlotMs == null || lastCheckAtMs < latestSlotMs;
    case TopicFollowScheduleType.monthly:
      final targetDay = policy.scheduleMonthDay;
      if (targetDay == null || targetDay < 1 || targetDay > 31) {
        return nowMs - lastCheckAtMs >=
            policy.workCooldownMinutes.clamp(0, 525600) * 60000;
      }
      int daysInMonth(int year, int month) => DateTime(year, month + 1, 0).day;
      final currDay = targetDay.clamp(1, daysInMonth(now.year, now.month));
      final currSlot = DateTime(now.year, now.month, currDay, checkHour);
      final int latestSlotMs;
      if (currSlot.millisecondsSinceEpoch <= nowMs) {
        latestSlotMs = currSlot.millisecondsSinceEpoch;
      } else {
        final prevYear = now.month == 1 ? now.year - 1 : now.year;
        final prevMonth = now.month == 1 ? 12 : now.month - 1;
        final prevDay = targetDay.clamp(1, daysInMonth(prevYear, prevMonth));
        latestSlotMs = DateTime(
          prevYear,
          prevMonth,
          prevDay,
          checkHour,
        ).millisecondsSinceEpoch;
      }
      return lastCheckAtMs < latestSlotMs;
    case TopicFollowScheduleType.interval:
      return nowMs - lastCheckAtMs >=
          policy.workCooldownMinutes.clamp(0, 525600) * 60000;
  }
}

class FollowFetchedDetails {
  final String title;
  final String cover;
  final String? updateTime;
  final String? uploadTime;
  final int? maxPage;
  final List<FollowChapterEntry> chapters;
  final bool chaptersKnown;

  const FollowFetchedDetails({
    this.title = '',
    this.cover = '',
    this.updateTime,
    this.uploadTime,
    this.maxPage,
    this.chapters = const [],
    this.chaptersKnown = true,
  });
}

typedef FollowComicFetcher =
    Future<FollowFetchedDetails?> Function(String sourceKey, String comicId);

/// Default fetcher over the installed comic source. Missing source,
/// missing loader, or a failed result all yield null (no snapshot
/// is written for a failed fetch).
Future<FollowFetchedDetails?> defaultFollowComicFetcher(
  String sourceKey,
  String comicId,
) async {
  final loader = ComicSource.find(sourceKey)?.loadComicInfo;
  if (loader == null) return null;
  final res = await loader(comicId);
  if (res.error || res.dataOrNull == null) return null;
  final details = res.dataOrNull!;
  return FollowFetchedDetails(
    title: details.title,
    cover: details.cover,
    updateTime: details.updateTime ?? details.findUpdateTime(),
    uploadTime: details.uploadTime,
    maxPage: details.maxPage,
    chapters: extractFollowChapters(details.chapters),
    chaptersKnown: details.chapters != null,
  );
}

class FollowCheckRunSummary {
  final int checkedCount;
  final int skippedCount;
  final int updatedCount;
  final int failedCount;
  final List<FollowUpdateEvent> newEvents;
  final bool cancelled;

  const FollowCheckRunSummary({
    this.checkedCount = 0,
    this.skippedCount = 0,
    this.updatedCount = 0,
    this.failedCount = 0,
    this.newEvents = const [],
    this.cancelled = false,
  });
}

class FollowUpdateScheduler {
  FollowUpdateScheduler({
    required this.store,
    FollowComicFetcher? fetcher,
    this.maxConcurrency,
    this.maxRetries,
    this.retryDelay = const Duration(milliseconds: 800),
    this.workCooldown,
  }) : fetcher = fetcher ?? defaultFollowComicFetcher;

  final FollowUpdateStore store;
  final FollowComicFetcher fetcher;

  /// Test overrides; null follows TopicFollowConfig values.
  final int? maxConcurrency;
  final int? maxRetries;
  final Duration retryDelay;
  final Duration? workCooldown;

  bool _isRunning = false;
  bool _cancelRequested = false;
  bool get isRunning => _isRunning;

  void cancel() => _cancelRequested = true;

  static (String, String)? _splitMemberKey(String key) {
    final sep = key.indexOf('@');
    if (sep <= 0 || sep >= key.length - 1) return null;
    return (key.substring(0, sep), key.substring(sep + 1));
  }

  /// Collects followed works across [albums] (only followed topic
  /// ids), deduplicated by `sourceKey@comicId`, then checks them
  /// with a bounded worker pool.
  Future<FollowCheckRunSummary> run({
    required List<TopicAlbum> albums,
    required TopicFollowConfig config,
    required FollowCheckTrigger trigger,
    required int nowMs,
    bool ignoreWorkCooldown = false,
    Set<String>? onlySourceKeys,
    void Function(int done, int total, int updatedCount)? onProgress,
  }) async {
    if (_isRunning) {
      return const FollowCheckRunSummary(cancelled: true);
    }
    _isRunning = true;
    _cancelRequested = false;
    try {
      final followed = config.followedTopicIds.toSet();
      final disabledExpanded = _disabledExpandedKeys(config, albums);
      final works = <String, (String, String, Set<String>, Set<String>)>{};
      var skipped = 0;
      for (final album in albums) {
        if (!followed.contains(album.id)) continue;
        for (final work in resolveFollowedWorksForAlbum(album, config)) {
          if (disabledExpanded.contains(work.workKey) ||
              work.memberKeys.any(disabledExpanded.contains)) {
            skipped++;
            continue;
          }
          final keys = work.memberKeys.isEmpty
              ? [work.workKey]
              : work.memberKeys;
          (String, String)? picked;
          for (final k in keys) {
            final split = _splitMemberKey(k);
            if (split != null && split.$1 != 'local') {
              picked = split;
              break;
            }
          }
          if (picked == null) {
            skipped++;
            continue;
          }
          final entry = works.putIfAbsent(
            '${picked.$1}@${picked.$2}',
            () => (picked!.$1, picked.$2, <String>{}, <String>{}),
          );
          entry.$3.add(album.id);
          entry.$4
            ..add(work.workKey)
            ..addAll(work.memberKeys);
        }
      }
      for (final key in config.followedWorkKeys) {
        if (disabledExpanded.contains(key)) {
          skipped++;
          continue;
        }
        final split = _splitMemberKey(key);
        if (split == null || split.$1 == 'local') {
          skipped++;
          continue;
        }
        works.putIfAbsent(
          '${split.$1}@${split.$2}',
          () => (split.$1, split.$2, <String>{}, <String>{key}),
        );
      }
      final force = ignoreWorkCooldown || trigger == FollowCheckTrigger.manual;
      EffectiveFollowPolicy mergedPolicy(
        String sourceKey,
        String workKey,
        Set<String> topics,
        Set<String> aliases,
      ) {
        final policies = [
          for (final t in topics)
            resolveEffectiveFollowPolicy(
              config,
              sourceKey: sourceKey,
              topicId: t,
              workKey: workKey,
              aliases: aliases,
            ),
        ];
        if (policies.isEmpty) {
          return resolveEffectiveFollowPolicy(
            config,
            sourceKey: sourceKey,
            workKey: workKey,
            aliases: aliases,
          );
        }
        final first = policies.first;
        final mergedIgnored = <String>{
          for (final p in policies) ...p.ignoredChapterGroups,
        };
        return EffectiveFollowPolicy(
          enabled: first.enabled,
          detectChapters: policies.any((e) => e.detectChapters),
          detectPages: policies.any((e) => e.detectPages),
          detectUpdateTime: policies.any((e) => e.detectUpdateTime),
          enableIntervalCheck: policies.any((e) => e.enableIntervalCheck),
          intervalHours: policies
              .map((e) => e.intervalHours)
              .reduce((a, b) => a < b ? a : b),
          enableDailyTimeCheck: policies.any((e) => e.enableDailyTimeCheck),
          dailyCheckHour: first.dailyCheckHour,
          dailyCheckMinute: first.dailyCheckMinute,
          workCooldownMinutes: policies
              .map((e) => e.workCooldownMinutes)
              .reduce((a, b) => a < b ? a : b),
          requestDelayMs: policies
              .map((e) => e.requestDelayMs)
              .reduce((a, b) => a < b ? a : b),
          catchUpReminderEnabled: policies.any((e) => e.catchUpReminderEnabled),
          catchUpMinUnreadChapters: policies
              .map((e) => e.catchUpMinUnreadChapters)
              .reduce((a, b) => a < b ? a : b),
          scheduleType: first.scheduleType,
          scheduleWeekdays: first.scheduleWeekdays,
          scheduleMonthDay: first.scheduleMonthDay,
          scheduleCheckHour: first.scheduleCheckHour,
          ignoredChapterGroups: mergedIgnored,
        );
      }

      final queue = <(String, String, EffectiveFollowPolicy)>[];
      for (final entry in works.entries) {
        if (disabledExpanded.contains(entry.key)) {
          skipped++;
          continue;
        }
        if (onlySourceKeys != null &&
            onlySourceKeys.isNotEmpty &&
            !onlySourceKeys.contains(entry.value.$1)) {
          skipped++;
          continue;
        }
        final policy = mergedPolicy(
          entry.value.$1,
          entry.key,
          entry.value.$3,
          entry.value.$4,
        );
        if (!policy.enabled) {
          skipped++;
          continue;
        }
        if (!force) {
          final snap = store.getWorkSnapshot(entry.value.$1, entry.value.$2);
          if (snap != null && snap.lastCheckAtMs > 0) {
            final isDue = workCooldown != null
                ? nowMs - snap.lastCheckAtMs >= workCooldown!.inMilliseconds
                : isFollowWorkScheduleDue(
                    policy: policy,
                    lastCheckAtMs: snap.lastCheckAtMs,
                    nowMs: nowMs,
                    fallbackCheckHour: config.dailyCheckHour,
                  );
            if (!isDue) {
              skipped++;
              continue;
            }
          }
        }
        queue.add((entry.value.$1, entry.value.$2, policy));
      }
      final effectiveRetries = (maxRetries ?? config.maxRetries).clamp(0, 5);

      var done = 0;
      var checked = 0;
      var updated = 0;
      var failed = 0;
      final events = <FollowUpdateEvent>[];
      var index = 0;

      Future<void> worker() async {
        while (!_cancelRequested) {
          if (index >= queue.length) return;
          final (sourceKey, comicId, policy) = queue[index++];
          FollowFetchedDetails? fetched;
          var attempts = 0;
          while (true) {
            attempts++;
            try {
              fetched = await fetcher(sourceKey, comicId);
            } catch (_) {
              fetched = null;
            }
            if (fetched != null || attempts > effectiveRetries) break;
            if (_cancelRequested) break;
            if (retryDelay > Duration.zero) {
              await Future<void>.delayed(retryDelay);
            }
          }
          if (_cancelRequested) return;
          if (fetched == null) {
            failed++;
          } else {
            checked++;
            final result = store.recordObservation(
              sourceKey: sourceKey,
              comicId: comicId,
              title: fetched.title,
              cover: fetched.cover,
              updateTime: fetched.updateTime,
              uploadTime: fetched.uploadTime,
              maxPage: fetched.maxPage,
              chapters: fetched.chapters,
              chaptersKnown: fetched.chaptersKnown,
              detectChapters: policy.detectChapters,
              detectPages: policy.detectPages,
              detectUpdateTime: policy.detectUpdateTime,
              ignoredChapterGroups: policy.ignoredChapterGroups,
              nowMs: nowMs,
            );
            if (result.event != null) {
              updated++;
              events.add(result.event!);
            }
          }
          done++;
          onProgress?.call(done, queue.length, updated);
          if (policy.requestDelayMs > 0 && !_cancelRequested) {
            await Future<void>.delayed(
              Duration(milliseconds: policy.requestDelayMs.clamp(0, 10000)),
            );
          }
        }
      }

      final poolSize = (maxConcurrency ?? config.maxConcurrency).clamp(1, 5);
      await Future.wait([
        for (var i = 0; i < poolSize && i < queue.length; i++) worker(),
      ]);
      return FollowCheckRunSummary(
        checkedCount: checked,
        skippedCount: skipped,
        updatedCount: updated,
        failedCount: failed,
        newEvents: events,
        cancelled: _cancelRequested,
      );
    } finally {
      _isRunning = false;
    }
  }
}

/// Unified follow-check coordinator (Stage 8-FollowHomeIntegration-1).
/// Shared by startup foreground timer, home-enter and topic-enter:
/// per-source due evaluation, only-due-source execution and
/// timestamp persistence in one place. Stateless apart from the
/// foreground timer and a re-entrancy guard.
class TopicFollowCoordinator {
  TopicFollowCoordinator();

  static final TopicFollowCoordinator instance = TopicFollowCoordinator();

  Timer? _timer;
  bool _running = false;
  bool get isForegroundCheckerActive => _timer != null;

  /// Runs a check when any followed source is due for [trigger]
  /// (manual always runs). Returns null with zero writes/requests
  /// when nothing is followed or nothing is due.
  Future<FollowCheckRunSummary?> triggerIfDue({
    required FollowCheckTrigger trigger,
    required List<TopicAlbum> albums,
    required TopicScopeConfig scope,
    required TopicRepository repository,
    required FollowUpdateStore store,
    FollowUpdateScheduler? scheduler,
    int? nowMs,
  }) async {
    final config = scope.followConfig;
    if (!config.hasAnyFollowTargets || _running) return null;
    final disabledExpanded = _disabledExpandedKeys(config, albums);
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final sources = <String>{
      for (final album in albums)
        if (config.followedTopicIds.contains(album.id))
          for (final w in resolveFollowedWorksForAlbum(album, config))
            if (!disabledExpanded.contains(w.workKey) &&
                !w.memberKeys.any(disabledExpanded.contains))
              for (final k
                  in (w.memberKeys.isEmpty ? [w.workKey] : w.memberKeys))
                if (k.contains('@') && !k.startsWith('local@'))
                  k.substring(0, k.indexOf('@')),
      for (final k in config.followedWorkKeys)
        if (!disabledExpanded.contains(k) &&
            k.contains('@') &&
            !k.startsWith('local@'))
          k.substring(0, k.indexOf('@')),
      ...config.sourceRulesByKey.keys,
    };
    final lastRunMap = repository.loadFollowSourceLastRunMap();
    final lastDailyMap = repository.loadFollowSourceLastDailyMap();
    final dueSources = <String>{};
    var dailyTriggered = false;
    if (trigger == FollowCheckTrigger.manual) {
      dueSources.addAll(sources);
    } else if (sources.isEmpty) {
      final due = evaluateFollowCheckDue(
        config: config,
        trigger: trigger,
        nowMs: now,
        lastRunAtMs: repository.loadFollowLastRunAtMs(),
        lastDailyRunAtMs: repository.loadFollowLastDailyRunAtMs(),
      );
      if (!due.due) return null;
      dailyTriggered = due.triggeredDailyWindow;
    } else {
      for (final source in sources) {
        final due = evaluatePolicyFollowDue(
          policy: resolveEffectiveFollowPolicy(config, sourceKey: source),
          config: config,
          trigger: trigger,
          nowMs: now,
          lastRunAtMs: lastRunMap[source] ?? repository.loadFollowLastRunAtMs(),
          lastDailyRunAtMs:
              lastDailyMap[source] ?? repository.loadFollowLastDailyRunAtMs(),
        );
        if (due.due) {
          dueSources.add(source);
          if (due.triggeredDailyWindow) dailyTriggered = true;
        }
      }
      if (dueSources.isEmpty) return null;
    }
    _running = true;
    try {
      final summary = await (scheduler ?? FollowUpdateScheduler(store: store))
          .run(
            albums: albums,
            config: config,
            trigger: trigger,
            nowMs: now,
            ignoreWorkCooldown: trigger == FollowCheckTrigger.manual,
            onlySourceKeys: trigger == FollowCheckTrigger.manual
                ? null
                : dueSources,
          );
      repository.saveFollowLastRunAtMs(now);
      for (final source in dueSources) {
        repository.saveFollowSourceLastRun(source, now);
      }
      if (dailyTriggered) {
        repository.saveFollowLastDailyRunAtMs(now);
        for (final source in dueSources) {
          repository.saveFollowSourceLastDaily(source, now);
        }
      }
      return summary;
    } finally {
      _running = false;
    }
  }

  /// Foreground periodic checker. Idempotent; only starts when the
  /// app is initialized. Each tick is lazy: no followed topics
  /// means no snapshot load at all.
  void initForegroundChecker({Duration tick = const Duration(minutes: 10)}) {
    if (_timer != null || !App.isInitialized) return;
    _timer = Timer.periodic(tick, (_) async {
      try {
        final repository = TopicRepository();
        final scope = repository.loadScope();
        if (!scope.followConfig.hasAnyFollowTargets) return;
        final snapshot = repository.loadTopicSnapshot(scopeOverride: scope);
        await triggerIfDue(
          trigger: FollowCheckTrigger.timer,
          albums: [
            ...snapshot.customAlbums,
            ...snapshot.autoAlbums,
            ...snapshot.smartAlbums,
          ],
          scope: scope,
          repository: repository,
          store: FollowUpdateStore(),
        );
      } catch (_) {
        // Foreground checking must never crash the app.
      }
    });
  }

  void stopForegroundChecker() {
    _timer?.cancel();
    _timer = null;
  }
}
