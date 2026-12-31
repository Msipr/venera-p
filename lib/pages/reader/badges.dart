part of 'reader.dart';

extension _ReaderBadges on ReaderState {
  // Same page caliber as _pageInfoText: visible screens, excluding
  // the chapter-comments page that totalPages adds. Otherwise the
  // page-number badge (40/40) and progress badges (40/41, 98%)
  // disagree on the last page.
  int get _badgePageTotal => visibleScreenCount > 0 ? visibleScreenCount : 1;
  int get _badgePageCurrent => page.clamp(1, _badgePageTotal);

  String? _badgeText(ReaderBadgeSlot slot, ReaderBadgeContent content) {
    switch (content) {
      case ReaderBadgeContent.none:
      case ReaderBadgeContent.clock:
      case ReaderBadgeContent.battery:
      case ReaderBadgeContent.pageNumber:
        return null; // rendered by _badgeWidget (same badge system)
      case ReaderBadgeContent.readingProgress:
        return '${(_badgePageCurrent / _badgePageTotal * 100).round()}%';
      case ReaderBadgeContent.chapterProgress:
        return 'Ch.$chapter $_badgePageCurrent/$_badgePageTotal';
      case ReaderBadgeContent.comicTitle:
        return widget.name;
      case ReaderBadgeContent.sourceName:
        return ComicSource.find(type.sourceKey)?.name ?? type.sourceKey;
      case ReaderBadgeContent.chapterRatio:
        return 'Ch.$chapter/$maxChapter';
      case ReaderBadgeContent.chapterPercent:
        final total = maxChapter <= 0 ? 1 : maxChapter;
        return 'Ch ${(chapter.clamp(1, total) / total * 100).round()}%';
      case ReaderBadgeContent.pagePercent:
        return '${(_badgePageCurrent / _badgePageTotal * 100).round()}%';
      case ReaderBadgeContent.customText:
        final text =
            ReaderBadgesController.instance.state.customTexts[slot] ?? '';
        return text.isEmpty ? null : text;
      case ReaderBadgeContent.collabStatus:
        final client = CollabClient.instance.status;
        final server = CollabServer.instance.status;
        return switch (client.state) {
          CollabConnectionState.connected => '⇄ ✓',
          CollabConnectionState.connecting => '⇄ …',
          CollabConnectionState.degraded => '⇄ !',
          CollabConnectionState.disconnected =>
            server.isRunning
                ? (server.connectedClients > 0
                      ? '⇄ ✓${server.connectedClients}'
                      : '⇄ ○')
                : '⇄ ✗',
        };
      case ReaderBadgeContent.readingDuration:
        final elapsed = DateTime.now().difference(_badgeSessionStart);
        final h = elapsed.inHours;
        final m = elapsed.inMinutes.remainder(60).toString().padLeft(2, '0');
        final sec = elapsed.inSeconds.remainder(60).toString().padLeft(2, '0');
        return h > 0 ? '$h:$m:$sec' : '$m:$sec';
      case ReaderBadgeContent.nextDirection:
        return switch (gestureArrowDirection('down', mode.key)) {
          'left' => '←',
          'right' => '→',
          'up' => '↑',
          _ => '↓',
        };
      case ReaderBadgeContent.ocrStatus:
        final batch = _chapterBatchController;
        if (batch != null && batch.totalCount > 0) {
          return 'OCR ${batch.settledCount}/${batch.totalCount}';
        }
        final scheduler = _ocrScheduler;
        if (scheduler != null &&
            (scheduler.isRunning || scheduler.pendingCount > 0)) {
          return 'OCR …${scheduler.pendingCount + (scheduler.isRunning ? 1 : 0)}';
        }
        return 'OCR –';
      case ReaderBadgeContent.translationStatus:
        final status = _translationCoordinator?.status;
        if (status == null) return '译 –'.tl;
        return switch (status.phase) {
          TranslationCoordinatorPhase.running =>
            status.queuedPageCount > 0 ? 'Tr …@count'.tlParams({'count': status.queuedPageCount}) : 'Tr …'.tl,
          TranslationCoordinatorPhase.succeeded => '译 ✓'.tl,
          TranslationCoordinatorPhase.failed => '译 ✗'.tl,
          TranslationCoordinatorPhase.idle => '译 –'.tl,
        };
      case ReaderBadgeContent.downloadProgress:
        final task = LocalManager().downloadingTasks
            .where((t) => t.id == cid && t.comicType == type)
            .firstOrNull;
        if (task == null) return '↓ –';
        final pct = (task.progress.clamp(0.0, 1.0) * 100).round();
        if (task.isError) return '↓ ✗ $pct%';
        if (task.isPaused) return '↓ ⏸ $pct%';
        return '↓ $pct%';
      case ReaderBadgeContent.preloadProgress:
        final (done, total) = _preloadController.preloadProgress;
        return total == 0 ? '预 –'.tl : '预 $done/$total';
    }
  }

  /// Original chapter/page display, now just the pageNumber badge
  /// content: selectable in any region, multi-select with others.
  String _pageInfoText() {
    var epName =
        widget.chapters?.titles.elementAtOrNull(chapter - 1) ?? "E$chapter";
    if (epName.length > 8) epName = "${epName.substring(0, 8)}...";
    final totalRaw = images?.length ?? 1;
    final totalScreens = visibleScreenCount;
    final current = page.clamp(1, totalScreens > 0 ? totalScreens : 1);
    String pageText;
    if (isOnChapterCommentsPage) {
      pageText = "Comments".tl;
    } else if (isAllPagesFiltered) {
      pageText = '0/0 (original P1-@total filtered)'.tlParams({'total': totalRaw});
    } else if (!isFilterCalculationCompleted || totalScreens == 0) {
      pageText = "$current";
    } else {
      final rawIndices =
          getVisibleScreen(current)?.rawImageIndices ?? const <int>[];
      if (hasActiveFilter && !tempShowAllPages && rawIndices.isNotEmpty) {
        final startRaw = rawIndices.first + 1;
        final endRaw = rawIndices.last + 1;
        final rawRange = startRaw == endRaw
            ? 'Original P@start/@total'.tlParams({'start': startRaw, 'total': totalRaw})
            : 'Original P@start-@end/@total'.tlParams({'start': startRaw, 'end': endRaw, 'total': totalRaw});
        pageText = "$current/$totalScreens ($rawRange)";
      } else {
        pageText = "$current/$totalScreens";
      }
    }
    return widget.chapters != null ? "$epName : $pageText" : pageText;
  }

  Widget? _badgeWidget(ReaderBadgeSlot slot, ReaderBadgeContent content) {
    try {
      return switch (content) {
        ReaderBadgeContent.pageNumber => ReaderCornerInfoText(_pageInfoText()),
        ReaderBadgeContent.clock => _ClockWidget(),
        ReaderBadgeContent.battery => _BatteryWidget(),
        _ => switch (_safeBadgeText(slot, content)) {
          final text? when text.isNotEmpty => ReaderCornerInfoText(text),
          _ => null,
        },
      };
    } catch (_) {
      return null;
    }
  }

  String? _safeBadgeText(ReaderBadgeSlot slot, ReaderBadgeContent content) {
    try {
      return _badgeText(slot, content);
    } catch (_) {
      return null; // one bad content must not hide the rest/originals
    }
  }

  Map<ReaderBadgeSlot, List<Widget>> _fallbackOriginals() {
    // Only originals the user actually kept selected, in their
    // selected regions: a badge failure must not resurrect
    // page/clock/battery the user deleted everywhere.
    try {
      final state = ReaderBadgesController.instance.state;
      const originals = [
        ReaderBadgeContent.pageNumber,
        ReaderBadgeContent.clock,
        ReaderBadgeContent.battery,
      ];
      return {
        for (final slot in ReaderBadgeSlot.values)
          slot: [
            for (final c in state[slot])
              if (originals.contains(c))
                if (_badgeWidget(slot, c) case final w?) w,
          ],
      };
    } catch (_) {
      return const {};
    }
  }

  Widget _buildBadgeOverlay() {
    // Never let badge state break/block the reader: any failure
    // degrades to no badges, and the overlay is IgnorePointer.
    try {
      ReaderBadgesController.instance.ensureLoaded();
      // Always listen (even when all slots off) so enabling a badge
      // from the gesture sheet takes effect immediately.
      return AnimatedBuilder(
        animation: Listenable.merge([
          ReaderBadgesController.instance,
          LocalManager(),
          ocrContextChangedNotifier,
          badgePageNotifier,
          _preloadController.preloadProgressNotifier,
          CollabClient.instance.statusNotifier,
          CollabServer.instance.statusNotifier,
        ]),
        builder: (context, _) {
          // Re-resolve task/batch/coordinator inside the builder so a
          // late-added download task or new chapter batch is listened
          // to (previously captured once -> stale/frozen badges).
          final task = LocalManager().downloadingTasks
              .where((t) => t.id == cid && t.comicType == type)
              .firstOrNull;
          return AnimatedBuilder(
            animation: Listenable.merge([
              if (task != null) task,
              if (_chapterBatchController != null) _chapterBatchController!,
              if (_translationCoordinator != null)
                _translationCoordinator!.statusListenable,
            ]),
            builder: (context, _) {
              try {
                final state = ReaderBadgesController.instance.state;
                Widget overlay() => ReaderBadgeOverlay(
                  items: {
                    for (final slot in ReaderBadgeSlot.values)
                      slot: [
                        for (final content in state[slot])
                          if (_badgeWidget(slot, content) case final w?) w,
                      ],
                  },
                );
                if (!state.slots.values.any(
                  (l) => l.contains(ReaderBadgeContent.readingDuration),
                )) {
                  return overlay();
                }
                return StreamBuilder<int>(
                  stream: Stream.periodic(const Duration(seconds: 1), (i) => i),
                  builder: (context, _) => overlay(),
                );
              } catch (_) {
                // Badge failure must not hide original corner infos.
                return ReaderBadgeOverlay(items: _fallbackOriginals());
              }
            },
          );
        },
      );
    } catch (_) {
      return ReaderBadgeOverlay(items: _fallbackOriginals());
    }
  }
}
