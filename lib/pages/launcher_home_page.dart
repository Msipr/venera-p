import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Priority, SchedulerBinding;
import 'package:sqlite3/sqlite3.dart' show Database;
import 'package:venera/components/components.dart';
import 'package:venera/components/ken_burns.dart';
import 'package:venera/components/topic_slanted_covers.dart';
export 'package:venera/components/ken_burns.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/app_page_route.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/dual_pane_layout.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_provider/history_image_provider.dart';
import 'package:venera/foundation/image_provider/local_comic_image.dart';
import 'package:venera/foundation/launcher/hero_random_engine.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/reading_stats.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/image_provider/cached_image.dart';
import 'package:venera/foundation/image_provider/reader_image.dart';
import 'package:venera/utils/io.dart' show FilePath;
import 'package:venera/network/images.dart' show highResCoverUrl;
import 'package:venera/foundation/local.dart';
import 'package:venera/pages/hero_random_group_history_page.dart';
import 'package:venera/pages/history_page.dart';
import 'package:venera/pages/local_comics_page.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/downloading_page.dart';
import 'package:venera/pages/image_favorites_page/image_favorites_page.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/foundation/topic/follow_update_scheduler.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/foundation/topic/tag_extraction.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/utils/translations.dart';

Widget _coreHomeCleanTitle(
  String title, {
  String? author,
  Iterable<String> tags = const [],
  int? maxLines,
  TextStyle? style,
  TextAlign? textAlign,
}) => ValueListenableBuilder<TitleCleanConfig>(
  valueListenable: TopicRepository.titleCleanListenable,
  builder: (context, cfg, _) => Text(
    cleanDisplayTitle(
      title,
      author: author,
      tags: tags,
      config: cfg,
      surface: TitleCleanSurface.coreHome,
    ),
    maxLines: maxLines,
    overflow: TextOverflow.ellipsis,
    style: style,
    textAlign: textAlign,
  ),
);

enum LauncherHomePageMode { single, leftPane, rightPane }

/// Core Reading hero cover height for a pane of
/// [availableWidth] logical px. Single source for the
/// carousel height, card cover container, overlay
/// budget and decode sizing (previously four copies of
/// `availableWidth >= 500 ? 21/9 : 16/9`, whose 500px
/// cliff dropped the height from ~281px to ~214px and
/// made iPad split panes look flat).
///
/// Model: target ratio 16/10 below 720px, height
/// clamped to [220, 440]; at/above 720px the height
/// plateaus at the 440 cap (effective ratio widens
/// past 16/9 on wide desktops instead of growing
/// unbounded). Height is monotonic non-decreasing in
/// width: 360->225, 480->300, 520->325, 600->375,
/// 720->440, 900/1100->440.
double coreReadingHeroCoverHeight(
  double availableWidth, {
  HeroHeightTier tier = HeroHeightTier.standard,
  double? viewportHeight,
}) {
  final vh =
      (viewportHeight != null && viewportHeight.isFinite && viewportHeight > 0)
      ? viewportHeight
      : null;
  if (tier == HeroHeightTier.compact) {
    if (!availableWidth.isFinite || availableWidth <= 0) return 180;
    var h = (availableWidth / 1.85).clamp(180.0, 320.0);
    if (vh != null) h = math.min(h, math.max(180.0, vh * 0.36));
    return h;
  }
  if (tier == HeroHeightTier.large) {
    final widthBased = (!availableWidth.isFinite || availableWidth <= 0)
        ? 320.0
        : (availableWidth / 1.15).clamp(320.0, 560.0);
    if (vh == null) return widthBased;
    final viewportFloor = (vh * 0.54).clamp(360.0, 620.0);
    final viewportCeil = math.max(320.0, vh * 0.68);
    return math.max(widthBased, viewportFloor).clamp(320.0, viewportCeil);
  }
  if (tier == HeroHeightTier.tall) {
    if (!availableWidth.isFinite || availableWidth <= 0) return 320;
    return (availableWidth / 1.15).clamp(320.0, 560.0);
  }
  if (!availableWidth.isFinite || availableWidth <= 0) return 220;
  if (availableWidth >= 720) return 440;
  return (availableWidth / 1.6).clamp(220.0, 440.0);
}

/// Hero cover size (width x [coreReadingHeroCoverHeight]).
Size coreReadingHeroCoverSize(
  double availableWidth, {
  HeroHeightTier tier = HeroHeightTier.standard,
  double? viewportHeight,
}) => Size(
  availableWidth,
  coreReadingHeroCoverHeight(
    availableWidth,
    tier: tier,
    viewportHeight: viewportHeight,
  ),
);

/// Adaptive classic Topics-shelf card width (HomePolish-1):
/// keeps a 40-56px peek of the next card instead of a fake
/// near-full cut edge. Below 240 keeps the legacy clamp.
@visibleForTesting
double topicsShelfClassicCardWidth(double availableWidth) {
  if (!availableWidth.isFinite || availableWidth < 240) {
    return availableWidth.isFinite ? availableWidth.clamp(160.0, 232.0) : 232.0;
  }
  // Prefer n full cards + 48px peek of the next card, card
  // width within [200,260] (largest such card wins).
  double? best;
  for (var n = 1; n <= 8; n++) {
    final card = (availableWidth - 48 - 8 * n) / n;
    if (card >= 200 && card <= 260) {
      if (best == null || card > best) best = card;
    }
  }
  if (best != null) return best;
  return (availableWidth - 56).clamp(200.0, 260.0);
}

/// Effective single-cover layout (Stage 8): the
/// multi-cover canvas is never affected, and narrow
/// panes fall back to the classic banner without
/// changing the stored setting.
@visibleForTesting
HeroSingleCoverLayout resolveEffectiveSingleCoverLayout({
  required HeroSingleCoverLayout configured,
  required bool isMultiCoverActive,
  required double availableWidth,
}) {
  if (isMultiCoverActive) return HeroSingleCoverLayout.classicBanner;
  if (configured == HeroSingleCoverLayout.portraitSplit &&
      availableWidth < 340) {
    return HeroSingleCoverLayout.classicBanner;
  }
  if (configured == HeroSingleCoverLayout.centeredPoster &&
      availableWidth < 260) {
    return HeroSingleCoverLayout.classicBanner;
  }
  return configured;
}

/// Effective multi-cover gate (Stage 8-Fix-2, Phase 11-1):
/// narrow panes fall back to single-cover rendering at runtime
/// without changing the stored `heroMultiCover` setting.
/// Because MultiCoverKenBurns adapts the main tile width on
/// narrow panes (220-380dp), only ultra-narrow panes below
/// 220dp exit to single-cover fallback. Hysteresis: once
/// fallen back, width must reach exit+16 (236dp) to restore,
/// so dragging around the breakpoint does not flap.
@visibleForTesting
bool resolveEffectiveMultiCover({
  required bool configuredMultiCover,
  required int itemCount,
  required double availableWidth,
  required MultiCoverLayoutMode layoutMode,
  required int multiCoverCount,
  bool? currentlyActive,
  double hysteresisPx = 16.0,
}) {
  if (!configuredMultiCover || itemCount <= 1 || !availableWidth.isFinite) {
    return false;
  }
  const exitWidth = 220.0;
  if (currentlyActive == false) {
    return availableWidth >= exitWidth + hysteresisPx;
  }
  return availableWidth >= exitWidth;
}

class LauncherHomePage extends StatefulWidget {
  const LauncherHomePage({
    super.key,
    this.mode = LauncherHomePageMode.single,
    this.tagTranslationOverrides,
    this.followUpdateStore,
    this.followUpdateScheduler,
    this.topicRepository,
    this.readEpisodesLoader,
  });

  final LauncherHomePageMode mode;

  /// Test injection for built-in tag translation; null reads
  /// the cached built-in dictionary.
  final Map<String, String>? tagTranslationOverrides;

  /// Injectable follow store/scheduler/repository/read-episodes
  /// (Stage 8-FollowHomeIntegration-1); null uses production
  /// singletons and only auto-checks when the app is initialized.
  final FollowUpdateStore? followUpdateStore;
  final FollowUpdateScheduler? followUpdateScheduler;
  final TopicRepository? topicRepository;
  final Map<String, Set<String>> Function()? readEpisodesLoader;

  @visibleForTesting
  static int queryWeeklyReadingSeconds(Database db, {DateTime? testNow}) =>
      _AuxiliaryWidgetsRegion.queryWeeklyReadingSeconds(db, testNow: testNow);

  @visibleForTesting
  static HeroDisplayData? resolveHeroDataForTesting({
    required LauncherHeroSource heroSource,
    required History? lastHistory,
    required List<History> recentHistories,
    required List<FavoriteItem> allFavorites,
  }) {
    return _CoreReadingRegionState.resolveHeroData(
      heroSource: heroSource,
      lastHistory: lastHistory,
      recentHistories: recentHistories,
      allFavorites: allFavorites,
    );
  }

  @visibleForTesting
  static List<HeroDisplayData> resolveHeroListForTesting({
    required LauncherHeroSource heroSource,
    History? lastHistory,
    List<History> recentHistories = const [],
    List<FavoriteItem> allFavorites = const [],
    Map<String, List<FavoriteItem>> favoriteGroups = const {},
    int? count,
    int? randomSeed,
    String? favoriteGroup,
    LauncherHomeConfig? config,
    List<History> allHistories = const [],
    List<LocalComic> allLocals = const [],
    Map<String, int> readingSeconds = const {},
    Map<String, int> recentShownCounts = const {},
    DateTime? now,
    TopicSnapshot? topicSnapshot,
    Map<String, ComicMetaRecord> metaByKey = const {},
    TopicScopeConfig? topicScope,
    Map<String, String>? tagTranslationOverrides,
  }) {
    return _CoreReadingRegionState.resolveHeroList(
      heroSource: heroSource,
      lastHistory: lastHistory,
      recentHistories: recentHistories,
      allFavorites: allFavorites,
      favoriteGroups: favoriteGroups,
      count: count,
      randomSeed: randomSeed,
      favoriteGroup: favoriteGroup,
      config: config,
      allHistories: allHistories,
      allLocals: allLocals,
      readingSeconds: readingSeconds,
      recentShownCounts: recentShownCounts,
      now: now,
      topicSnapshot: topicSnapshot,
      metaByKey: metaByKey,
      topicScope: topicScope,
      tagTranslationOverrides: tagTranslationOverrides,
    );
  }

  @visibleForTesting
  static List<History> recentReadingItemsForTesting({
    required LauncherHeroSource heroSource,
    required bool showHeroCard,
    required History? lastHistory,
    required List<History> recentHistories,
    required int count,
  }) => _CoreReadingRegionState.recentReadingItems(
    heroSource: heroSource,
    showHeroCard: showHeroCard,
    lastHistory: lastHistory,
    recentHistories: recentHistories,
    count: count,
  );

  @visibleForTesting
  static Widget coreReadingForTesting({
    required LauncherHomeConfig config,
    History? lastHistory,
    List<History> recentHistories = const [],
    List<History> allHistories = const [],
    List<LocalComic> allLocals = const [],
    List<FavoriteItem> allFavorites = const [],
    Map<String, List<FavoriteItem>> favoriteGroups = const {},
    Map<String, int> readingSeconds = const {},
    Map<String, int>? recentShownCounts,
    int? randomSeed,
    TopicSnapshot? topicSnapshot,
    Map<String, ComicMetaRecord> metaByKey = const {},
    void Function()? onTopicsChanged,
    int? topicShelfSeed,
    TopicScopeConfig? topicScope,
    Map<String, String>? tagTranslationOverrides,
    FollowUpdateStore? followUpdateStore,
    FollowUpdateScheduler? followUpdateScheduler,
    TopicRepository? topicRepository,
    Map<String, Set<String>> Function()? readEpisodesLoader,
  }) => _CoreReadingRegion(
    config: config,
    isCompact: false,
    lastHistory: lastHistory,
    recentHistories: recentHistories,
    recentLocals: const [],
    allFavorites: allFavorites,
    favoriteGroups: favoriteGroups,
    allHistories: allHistories,
    allLocals: allLocals,
    readingSeconds: readingSeconds,
    recentShownCounts: recentShownCounts,
    randomSeed: randomSeed,
    topicSnapshot: topicSnapshot,
    metaByKey: metaByKey,
    onTopicsChanged: onTopicsChanged,
    topicShelfSeed: topicShelfSeed,
    topicScope: topicScope,
    tagTranslationOverrides: tagTranslationOverrides,
    followUpdateStore: followUpdateStore,
    followUpdateScheduler: followUpdateScheduler,
    topicRepository: topicRepository,
    readEpisodesLoader: readEpisodesLoader,
  );

  @visibleForTesting
  static Widget heroTopicCardForTesting({
    required HeroDisplayData data,
    required LauncherHomeConfig config,
    required double width,
    double? viewportHeight,
    VoidCallback? onCoverTap,
    VoidCallback? onReadTap,
  }) => SizedBox(
    width: width,
    child: _HeroComicCard(
      heroData: data,
      availableWidth: width,
      heightTier: config.heroHeightTier,
      showTopicActionCapsule: config.heroShowTopicActionCapsule,
      topicCardStyle: config.heroTopicCardStyle,
      viewportHeight: viewportHeight,
      onCoverTap: onCoverTap ?? () {},
      onReadTap: onReadTap ?? () {},
    ),
  );

  /// True when [newMain] was already rendered as an aux tile
  /// (normal continuous advance): its decode is ready, so the
  /// readiness gate may stay open without freezing. A manual
  /// jump to a non-aux target returns false and must pass the
  /// precache gate. Provider == is key-based, so a freshly
  /// created provider for the same cover still matches.
  @visibleForTesting
  static bool heroAdvanceWasPreloadedForTesting(
    List<ImageProvider?> oldAux,
    ImageProvider? newMain,
  ) => newMain != null && oldAux.any((e) => e == newMain);

  @visibleForTesting
  static bool isUsableFavoriteForTesting(FavoriteItem fav) =>
      _LauncherHomePageState._isUsableFavorite(fav);

  @visibleForTesting
  static bool isUsableHistoryForTesting(History history) =>
      _LauncherHomePageState._isUsableHistory(history);

  @visibleForTesting
  static bool isSearchInAppBarForTesting({
    required bool launcherHomeEnabled,
    required String homeStyle,
    required int pageIndex,
  }) {
    final isUsingLauncherHome =
        launcherHomeEnabled && homeStyle == 'eInkLauncher';
    return pageIndex != 0 || isUsingLauncherHome;
  }

  @override
  State<LauncherHomePage> createState() => _LauncherHomePageState();
}

class _LauncherHomePageState extends State<LauncherHomePage> {
  List<History> recentHistories = const [];
  List<LocalComic> recentLocals = const [];
  List<FavoriteItem> allFavorites = const [];
  Map<String, List<FavoriteItem>> favoriteGroups = const {};
  History? lastHistory;

  /// Full pools for weighted-random sources (Stage 5B);
  /// empty for non-random modes.
  List<History> allHistories = const [];
  List<LocalComic> allLocals = const [];
  Map<String, int> readingSeconds = const {};
  TopicSnapshot? topicSnapshot;
  Map<String, ComicMetaRecord> heroMetaByKey = const {};
  TopicScopeConfig _topicScope = const TopicScopeConfig();
  int _topicShelfSeed = DateTime.now().millisecondsSinceEpoch & 0x7fffffff;
  bool? _wasForegroundVisible;
  bool _shelfSeedRefreshPending = false;

  TopicRepository get _topicRepo =>
      widget.topicRepository ?? TopicRepository();
  bool _listeningGlobalScope = false;

  TopicScopeConfig _readTopicScope() {
    try {
      return _topicRepo.loadScope();
    } catch (_) {
      return const TopicScopeConfig();
    }
  }

  void _onScopeRevision() {
    if (!mounted) return;
    final next = _readTopicScope();
    if (next == _topicScope) return;
    setState(() {
      _topicScope = next;
      final config = _readConfig();
      if (widget.mode != LauncherHomePageMode.rightPane &&
          (config.showTopicsShelf ||
              (config.showHeroCard &&
                  config.heroSource == LauncherHeroSource.randomTopic))) {
        try {
          topicSnapshot = _topicRepo.loadTopicSnapshot();
        } catch (_) {}
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _syncData();
    appdata.settings.addListener(_onSettingsChanged);
    HistoryManager().addListener(_refreshData);
    LocalManager().addListener(_refreshData);
    LocalFavoritesManager().addListener(_refreshData);
    _topicRepo.scopeRevision.addListener(_onScopeRevision);
    _listeningGlobalScope = !_topicRepo.isIsolated;
    if (_listeningGlobalScope) {
      TopicRepository.globalScopeRevision.addListener(_onScopeRevision);
    }
  }

  bool _dataDirty = false;
  bool _idleSyncScheduled = false;
  Animation<double>? _secondaryAnimation;
  AnimationStatusListener? _secondaryListener;

  bool get _isForegroundVisible {
    if (!mounted) return false;
    if (!TickerMode.valuesOf(context).enabled) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    return true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Unconditional evaluation registers TickerMode + ModalRoute
    // dependencies at mount, so visibility recovery always notifies.
    final visible = _isForegroundVisible;
    final entered = _wasForegroundVisible == false && visible;
    _wasForegroundVisible = visible;
    if (entered && _readTopicScope().refreshHomeShelfOnEnter) {
      // Seed bump is deferred through the same transition-end
      // idle path as dirty sync, never between exit frames.
      _shelfSeedRefreshPending = true;
    }
    if ((_dataDirty || _shelfSeedRefreshPending) && visible) {
      _scheduleDirtySync();
    }
  }

  void _scheduleDirtySync() {
    if ((!_dataDirty && !_shelfSeedRefreshPending) || !mounted) return;
    final secondary = ModalRoute.of(context)?.secondaryAnimation;
    if (secondary != null && secondary.status != AnimationStatus.dismissed) {
      // Reader exit transition still running: wait for dismissed
      // so the full sync never lands between transition frames.
      if (_secondaryAnimation == secondary && _secondaryListener != null) {
        return;
      }
      _clearSecondaryListener();
      _secondaryAnimation = secondary;
      void listener(AnimationStatus status) {
        if (secondary.status == AnimationStatus.dismissed) {
          _clearSecondaryListener();
          _scheduleIdleSync();
        }
      }

      _secondaryListener = listener;
      secondary.addStatusListener(listener);
      return;
    }
    _scheduleIdleSync();
  }

  void _clearSecondaryListener() {
    if (_secondaryAnimation != null && _secondaryListener != null) {
      _secondaryAnimation!.removeStatusListener(_secondaryListener!);
    }
    _secondaryAnimation = null;
    _secondaryListener = null;
  }

  void _scheduleIdleSync() {
    if (_idleSyncScheduled || (!_dataDirty && !_shelfSeedRefreshPending)) {
      return;
    }
    _idleSyncScheduled = true;
    SchedulerBinding.instance.scheduleTask(() {
      _idleSyncScheduled = false;
      if (!mounted || (!_dataDirty && !_shelfSeedRefreshPending)) return;
      if (!_isForegroundVisible) return;
      final dirty = _dataDirty;
      _dataDirty = false;
      if (_shelfSeedRefreshPending) {
        _shelfSeedRefreshPending = false;
        _topicShelfSeed++;
      }
      setState(() {
        if (dirty) _syncData();
      });
      _maybeFollowHomeEnter();
    }, Priority.idle);
  }

  void _shuffleTopicShelf() {
    if (!mounted) return;
    setState(() => _topicShelfSeed++);
  }

  /// Home-enter follow check incl. daily-window catch-up
  /// (Stage 8-FollowHomeIntegration-1). Async, non-blocking;
  /// never requests in tests without an injected scheduler.
  void _maybeFollowHomeEnter() {
    final snapshot = topicSnapshot;
    if (snapshot == null) return;
    if (widget.followUpdateScheduler == null && !App.isInitialized) return;
    final scope = _topicScope;
    if (!scope.followConfig.hasAnyFollowTargets) return;
    unawaited(
      TopicFollowCoordinator.instance
          .triggerIfDue(
            trigger: FollowCheckTrigger.homeEnter,
            albums: [
              ...snapshot.customAlbums,
              ...snapshot.autoAlbums,
              ...snapshot.smartAlbums,
            ],
            scope: scope,
            repository: widget.topicRepository ?? TopicRepository(),
            store: widget.followUpdateStore ?? FollowUpdateStore(),
            scheduler: widget.followUpdateScheduler,
          )
          .catchError((_) => null),
    );
  }

  @override
  void dispose() {
    _clearSecondaryListener();
    appdata.settings.removeListener(_onSettingsChanged);
    HistoryManager().removeListener(_refreshData);
    LocalManager().removeListener(_refreshData);
    LocalFavoritesManager().removeListener(_refreshData);
    _topicRepo.scopeRevision.removeListener(_onScopeRevision);
    if (_listeningGlobalScope) {
      TopicRepository.globalScopeRevision.removeListener(_onScopeRevision);
    }
    super.dispose();
  }

  String? _lastConfigJson;
  void _onSettingsChanged() {
    // Settings notify, but nothing rebuilt a kept-alive home page:
    // hero source / Ken Burns changes appeared to do nothing.
    final raw = appdata.settings['launcherHomeConfig'];
    final encoded = raw?.toString();
    if (encoded == _lastConfigJson) return;
    _lastConfigJson = encoded;
    if (!mounted) return;
    if (!_isForegroundVisible) {
      _dataDirty = true;
      return;
    }
    setState(_syncData);
  }

  bool _refreshScheduled = false;
  void _refreshData() {
    // Startup: history/local/favorites managers notify in a
    // burst; coalesce into one sync+rebuild per frame instead
    // of re-querying everything (incl. all favorites) per notify.
    if (_refreshScheduled || !mounted) return;
    _refreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshScheduled = false;
      if (!mounted) return;
      // Background kept-alive home must not synchronously rescan
      // everything between reader page-turn frames; mark dirty
      // and refresh once after returning to the foreground.
      if (!_isForegroundVisible) {
        _dataDirty = true;
        return;
      }
      setState(_syncData);
    });
  }

  void _syncData() {
    try {
      if (!HistoryManager().isInitialized) {
        lastHistory = null;
        recentHistories = const [];
        recentLocals = const [];
        allFavorites = const [];
        return;
      }

      final recentPool = HistoryManager()
          .getRecent()
          .where(_isUsableHistory)
          .toList();
      final dedupedHistories = <History>[];
      for (final history in recentPool) {
        final alreadyAdded = dedupedHistories.any(
          (item) => item.id == history.id && item.type == history.type,
        );
        if (!alreadyAdded) {
          dedupedHistories.add(history);
        }
      }

      // Weighted random needs the full usable history, not
      // just the recent 20 (also feeds progress/recency
      // signals for favorite/local candidates).
      final syncConfig = _readConfig();
      if (syncConfig.showHeroCard && syncConfig.heroSource.isRandom) {
        try {
          final seenKeys = <String>{};
          allHistories = [
            for (final h in HistoryManager().getAll().where(_isUsableHistory))
              if (seenKeys.add('${h.sourceKey}@${h.id}')) h,
          ];
        } catch (_) {
          allHistories = dedupedHistories;
        }
        try {
          readingSeconds = ReadingStatsManager().getAllComicReadingSeconds();
        } catch (_) {
          readingSeconds = const {};
        }
      } else {
        allHistories = const [];
        readingSeconds = const {};
      }

      lastHistory = dedupedHistories.isNotEmpty ? dedupedHistories.first : null;
      recentHistories = dedupedHistories
          .where(
            (history) =>
                lastHistory == null ||
                history.id != lastHistory!.id ||
                history.type != lastHistory!.type,
          )
          .take(20)
          .toList();
    } catch (_) {
      lastHistory = null;
      recentHistories = const [];
      allHistories = const [];
      readingSeconds = const {};
    }

    try {
      if (LocalManager().path.isNotEmpty) {
        recentLocals = LocalManager().getRecent().take(20).toList();
        final syncConfig = _readConfig();
        final needsLocal =
            syncConfig.showHeroCard &&
            (syncConfig.heroSource == LauncherHeroSource.randomLocal ||
                (syncConfig.heroSource == LauncherHeroSource.randomMixed &&
                    syncConfig.heroRandomIncludeLocal));
        // getComics throws LateInitializationError before the
        // local DB is ready; the catch below leaves it empty.
        allLocals = needsLocal
            ? LocalManager()
                  .getComics(LocalSortType.timeDesc)
                  .where((c) => c.id.isNotEmpty && c.cover.isNotEmpty)
                  .toList()
            : const [];
      } else {
        recentLocals = const [];
        allLocals = const [];
      }
    } catch (_) {
      // Local database/bootstrap is not ready yet; leave the content empty.
      recentLocals = const [];
      allLocals = const [];
    }

    try {
      final config = _readConfig();
      final needsFavorites =
          config.heroSource == LauncherHeroSource.favoriteRecommend ||
          config.heroSource == LauncherHeroSource.recentFavoriteGroups ||
          config.heroSource == LauncherHeroSource.randomFavorites ||
          (config.heroSource == LauncherHeroSource.randomMixed &&
              config.heroRandomIncludeFavorites);
      if (!config.showHeroCard || !needsFavorites) {
        // Hero does not consume favorites: skip the full
        // synchronous scan of every favorite folder on startup.
        allFavorites = const [];
        favoriteGroups = const {};
      } else {
        final mgr = LocalFavoritesManager();
        final group = config.heroFavoriteGroup;
        final usesLegacySingleGroup =
            group != null &&
            (config.heroSource == LauncherHeroSource.favoriteRecommend ||
                config.heroSource == LauncherHeroSource.recentFavoriteGroups ||
                (config.heroSource == LauncherHeroSource.randomFavorites &&
                    config.heroRandomFavoriteGroups.isEmpty));
        if (usesLegacySingleGroup) {
          final comics = mgr
              .getFolderComics(group)
              .where(_isUsableFavorite)
              .toList();
          allFavorites = comics;
          favoriteGroups = {group: comics};
        } else {
          // One query per folder, union derived from it.
          // (getAllComics()+getFolderComics() scanned every
          // folder twice, synchronously, on every refresh.)
          favoriteGroups = {
            for (final folder in mgr.folderNames)
              folder: mgr
                  .getFolderComics(folder)
                  .where(_isUsableFavorite)
                  .toList(),
          };
          final seen = <String>{};
          allFavorites = [
            for (final comics in favoriteGroups.values)
              for (final c in comics)
                if (seen.add('${c.type.value}@${c.id}')) c,
          ];
        }
      }
    } catch (_) {
      allFavorites = const [];
      favoriteGroups = const {};
    }

    // Topic snapshot (Stage 7B-3B): only when the shelf or
    // the topic-random hero actually consumes it; never in
    // build. Failure degrades to an empty snapshot.
    try {
      final config = _readConfig();
      // Right pane renders only auxiliary widgets: it never
      // consumes the topic snapshot or hero metadata.
      if (widget.mode != LauncherHomePageMode.rightPane &&
          (config.showTopicsShelf ||
              (config.showHeroCard &&
                  config.heroSource == LauncherHeroSource.randomTopic))) {
        topicSnapshot = TopicRepository().loadTopicSnapshot();
        _topicScope = _readTopicScope();
      } else {
        topicSnapshot = null;
      }
    } catch (_) {
      topicSnapshot = null;
    }

    // Hero metadata (Stage 7C) plus placeholder-title rescue:
    // when the meta slot is off, only placeholder keys are queried.
    try {
      if (widget.mode == LauncherHomePageMode.rightPane) {
        heroMetaByKey = const {};
        return;
      }
      final config = _readConfig();
      final placeholderKeys = <String>{
        if (lastHistory != null &&
            isPlaceholderComicTitle(
              lastHistory!.title,
              comicId: lastHistory!.id,
              sourceKey: lastHistory!.sourceKey,
            ))
          '${lastHistory!.sourceKey}@${lastHistory!.id}',
        for (final h in [...recentHistories, ...allHistories])
          if (isPlaceholderComicTitle(
            h.title,
            comicId: h.id,
            sourceKey: h.sourceKey,
          ))
            '${h.sourceKey}@${h.id}',
        for (final f in allFavorites)
          if (isPlaceholderComicTitle(
            f.name,
            comicId: f.id,
            sourceKey: f.sourceKey,
          ))
            '${f.sourceKey}@${f.id}',
        for (final c in allLocals)
          if (isPlaceholderComicTitle(
            c.title,
            comicId: c.id,
            sourceKey: c.sourceKey,
          ))
            '${c.sourceKey}@${c.id}',
        if (topicSnapshot != null)
          for (final album in [
            ...topicSnapshot!.customAlbums,
            ...topicSnapshot!.autoAlbums,
          ])
            for (final work in album.works)
              if (isPlaceholderComicTitle(work.title)) ...work.memberKeys,
      };
      final metaEnabled =
          config.showHeroCard &&
          config.heroMetaPlacement != HeroMetaPlacement.off;
      if (metaEnabled) {
        final keys = <String>{
          ...placeholderKeys,
          if (lastHistory != null)
            '${lastHistory!.sourceKey}@${lastHistory!.id}',
          for (final h in [...recentHistories, ...allHistories])
            '${h.sourceKey}@${h.id}',
          for (final f in allFavorites) '${f.sourceKey}@${f.id}',
          for (final c in allLocals) '${c.sourceKey}@${c.id}',
          if (topicSnapshot != null)
            for (final album in [
              ...topicSnapshot!.customAlbums,
              ...topicSnapshot!.autoAlbums,
            ])
              for (final work in album.works) ...work.memberKeys,
        };
        heroMetaByKey = keys.isEmpty
            ? const {}
            : ComicMetaCache().getByKeys(keys);
      } else if (placeholderKeys.isNotEmpty) {
        final found = ComicMetaCache().getByKeys(placeholderKeys);
        // Title-only records: placement off must not enable meta slots.
        heroMetaByKey = {
          for (final e in found.entries)
            e.key: ComicMetaRecord(
              sourceKey: e.value.sourceKey,
              comicId: e.value.comicId,
              title: e.value.title,
            ),
        };
      } else {
        heroMetaByKey = const {};
      }
    } catch (_) {
      heroMetaByKey = const {};
    }
  }

  /// True only when sources have loaded and this type's source
  /// is definitively gone (uninstalled). While no source is
  /// registered yet (cold start / unit tests with unregistered
  /// ComicTypes) nothing is filtered on this basis.
  static bool _isSourceUninstalled(ComicType type) =>
      type != ComicType.local &&
      ComicSource.all().isNotEmpty &&
      type.comicSource == null;

  static bool _isUsableHistory(History history) {
    if (history.id.isEmpty) {
      return false;
    }
    if (history.sourceKey == 'local') {
      try {
        return LocalManager().find(history.id, ComicType.local) != null;
      } catch (_) {
        return false; // LocalManager not initialized yet.
      }
    }
    if (_isSourceUninstalled(history.type)) {
      return false;
    }
    return history.sourceKey.isNotEmpty;
  }

  /// Favorites pool gate, aligned with [_isUsableHistory]:
  /// deleted locals, empty covers and uninstalled sources
  /// never enter Core Reading (database rows are untouched).
  static bool _isUsableFavorite(FavoriteItem fav) {
    if (fav.id.isEmpty) {
      return false;
    }
    if (fav.sourceKey == 'local') {
      try {
        final local = LocalManager().find(fav.id, ComicType.local);
        return local != null && local.cover.isNotEmpty;
      } catch (_) {
        return false; // LocalManager not initialized yet.
      }
    }
    if (fav.coverPath.isEmpty) {
      return false;
    }
    return !_isSourceUninstalled(fav.type);
  }

  @override
  Widget build(BuildContext context) {
    final config = _readConfig();
    final isCompact = MediaQuery.sizeOf(context).width < 700;
    final leftRegion = _CoreReadingRegion(
      config: config,
      isCompact: isCompact,
      lastHistory: lastHistory,
      recentHistories: recentHistories,
      recentLocals: recentLocals,
      allFavorites: allFavorites,
      favoriteGroups: favoriteGroups,
      allHistories: allHistories,
      allLocals: allLocals,
      readingSeconds: readingSeconds,
      topicSnapshot: topicSnapshot,
      metaByKey: heroMetaByKey,
      topicShelfSeed: _topicShelfSeed,
      topicScope: _topicScope,
      tagTranslationOverrides: widget.tagTranslationOverrides,
      followUpdateStore: widget.followUpdateStore,
      followUpdateScheduler: widget.followUpdateScheduler,
      topicRepository: widget.topicRepository,
      readEpisodesLoader: widget.readEpisodesLoader,
      onShuffleTopics: _shuffleTopicShelf,
      onTopicsChanged: () {
        if (mounted) setState(_syncData);
      },
    );
    Widget rightRegion({bool independentRightColumn = false}) =>
        _AuxiliaryWidgetsRegion(
          config: config,
          isCompact: isCompact,
          independentRightColumn: independentRightColumn,
        );

    switch (widget.mode) {
      case LauncherHomePageMode.leftPane:
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: leftRegion,
          ),
        );
      case LauncherHomePageMode.rightPane:
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: rightRegion(independentRightColumn: true),
          ),
        );
      case LauncherHomePageMode.single:
        return SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = MediaQuery.sizeOf(context);
              final smart = useSmartWideShortLayout(
                appdata.settings['smartDualPaneLayout'],
                constraints.maxWidth,
                size.height,
              );
              if (smart) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 3, child: leftRegion),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: rightRegion(independentRightColumn: true),
                      ),
                    ],
                  ),
                );
              }
              final auxHidden =
                  config.auxiliaryInfoMode == AuxiliaryInfoMode.hidden;
              final body = <Widget>[
                leftRegion,
                if (!auxHidden) ...[const SizedBox(height: 12), rightRegion()],
              ];

              return SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: body,
                ),
              );
            },
          ),
        );
    }
  }

  LauncherHomeConfig _readConfig() {
    final raw = appdata.settings['launcherHomeConfig'];
    if (raw is Map) {
      final map = <String, dynamic>{};
      for (final entry in raw.entries) {
        map[entry.key.toString()] = entry.value;
      }
      return LauncherHomeConfig.fromJson(map);
    }
    return LauncherHomeConfig.defaultConfig();
  }
}

class HeroDisplayData {
  const HeroDisplayData({
    required this.id,
    required this.sourceKey,
    required this.title,
    required this.cover,
    this.chapterText,
    this.progressText,
    required this.hasProgress,
    this.ep = 0,
    this.page = 0,
    this.historyItem,
    this.favoriteItem,
    this.groupName,
    this.localItem,
    this.author,
    this.tags = const [],
    this.description,
    this.topicAlbumId,
    this.topicTitle,
    this.topicWorkCount,
    this.topicStatsSummary,
    this.topicPreviewCovers = const [],
    this.topicSliceWeights,
    this.followBadgeText,
    this.followChangeLines = const [],
    this.followNewChapters = const [],
    this.followTargetKey,
    this.followUpdateFingerprint,
    this.isCatchUpReminder = false,
    this.followEffectiveMode,
  });

  final String id;
  final String sourceKey;
  final String title;
  final String cover;
  final String? chapterText;
  final String? progressText;
  final bool hasProgress;
  final int ep;
  final int page;
  final History? historyItem;
  final FavoriteItem? favoriteItem;
  final String? groupName;
  final LocalComic? localItem;
  final String? author;
  final List<String> tags;
  final String? description;

  /// Topic identity for randomTopic recommendations
  /// (HomeTopicSync-1 scheme A); null for non-topic sources.
  final String? topicAlbumId;
  final String? topicTitle;
  final int? topicWorkCount;
  final String? topicStatsSummary;
  final List<({String cover, String memberKey})> topicPreviewCovers;
  final List<double>? topicSliceWeights;
  final String? followBadgeText;
  final List<String> followChangeLines;

  /// New-chapter titles for follow takeover cards
  /// (FollowFinalPolish); rendered as chips, kept out of
  /// [followChangeLines] (page/time/catch-up lines only).
  final List<String> followNewChapters;
  final String? followTargetKey;
  final String? followUpdateFingerprint;
  final bool isCatchUpReminder;
  final TopicFollowHeroMode? followEffectiveMode;
  bool get isFollowTakeover => followTargetKey != null;

  double? get progressValue {
    if (historyItem != null &&
        historyItem!.page > 0 &&
        historyItem!.maxPage != null &&
        historyItem!.maxPage! > 0) {
      return (historyItem!.page / historyItem!.maxPage!).clamp(0.0, 1.0);
    }
    return null;
  }

  ImageProvider? get imageProvider => imageProviderFor();

  ImageProvider? imageProviderFor({bool highRes = true}) {
    // Downloaded locals keep their origin sourceKey for
    // identity merging, but the cover file is on disk.
    if (localItem != null && localItem!.cover.isNotEmpty) {
      return LocalComicImageProvider(localItem!);
    }
    if (sourceKey == 'local') {
      LocalComic? localComic;
      try {
        localComic = LocalManager().find(id, ComicType.local);
      } catch (_) {
        localComic = null;
      }
      if (localComic != null && localComic.cover.isNotEmpty) {
        return LocalComicImageProvider(localComic);
      }
      // Follow takeover / history-backed locals may carry a real
      // cover path even when the local DB has no row (or is not
      // initialized yet): fall back instead of a placeholder.
      if (historyItem != null && historyItem!.cover.isNotEmpty) {
        return HistoryImageProvider(historyItem!, highRes: highRes);
      }
      if (cover.isEmpty) return null;
      return CachedImageProvider(cover, sourceKey: sourceKey, cid: id);
    }
    // HistoryImageProvider reads historyItem.cover, not [cover]:
    // only take that path when it actually has a cover. A
    // favorite matched to an old cover-less history falls back
    // to the favorite's own coverPath via CachedImageProvider.
    if (historyItem != null && historyItem!.cover.isNotEmpty) {
      return HistoryImageProvider(historyItem!, highRes: highRes);
    }
    if (cover.isEmpty) return null;
    // Ken Burns zooms the cover: prefer the original-resolution
    // variant over a sized thumbnail, retrying the stored URL if
    // the source rejects the upgrade.
    final highResUrl = highRes ? highResCoverUrl(cover) : null;
    return CachedImageProvider(
      highResUrl ?? cover,
      sourceKey: sourceKey,
      cid: id,
      fallbackToLocalCover: favoriteItem != null,
      fallbackUrl: highResUrl == null ? null : cover,
    );
  }

  static final _firstImageCache = <String, Future<ImageProvider?>>{};

  /// First chapter's first image (often the real cover), cached
  /// per comic; null on any failure so callers keep the cover.
  Future<ImageProvider?> firstChapterImage() {
    final key = '$sourceKey@$id';
    final cached = _firstImageCache[key];
    if (cached != null) return cached;
    // Bound growth: evict oldest entries (insertion order).
    while (_firstImageCache.length >= 200) {
      _firstImageCache.remove(_firstImageCache.keys.first);
    }
    final future = _loadFirstChapterImage().timeout(
      const Duration(seconds: 20),
      onTimeout: () => null,
    );
    _firstImageCache[key] = future;
    // Never cache failure permanently: a null/error result is
    // evicted so the next request retries (one offline moment
    // must not disable first-chapter covers for the process).
    future.then(
      (value) {
        if (value == null && identical(_firstImageCache[key], future)) {
          _firstImageCache.remove(key);
        }
      },
      onError: (_) {
        if (identical(_firstImageCache[key], future)) {
          _firstImageCache.remove(key);
        }
      },
    );
    return future;
  }

  Future<ImageProvider?> _loadFirstChapterImage() async {
    try {
      final type = historyItem?.type ?? favoriteItem?.type ?? ComicType.local;
      final local =
          LocalManager().find(id, type) ??
          LocalManager().find(id, ComicType.local);
      if (local != null) {
        final chapters = <String>[
          ...?local.chapters?.ids,
          ...local.downloadedChapters,
        ];
        for (final chapter in chapters) {
          final dir = Directory(
            FilePath.join(
              local.baseDir,
              LocalManager.getChapterDirectoryName(chapter),
            ),
          );
          if (!await dir.exists()) continue;
          final files =
              await dir
                    .list()
                    .where((e) => e is File)
                    .cast<File>()
                    .where(
                      (f) => RegExp(
                        r'\.(jpe?g|png|webp|avif|gif|bmp)$',
                        caseSensitive: false,
                      ).hasMatch(f.path),
                    )
                    .toList()
                ..sort((a, b) => a.path.compareTo(b.path));
          if (files.isNotEmpty) return FileImage(files.first);
        }
        if (sourceKey == 'local') return null;
      }
      final source = ComicSource.find(sourceKey);
      if (source?.loadComicInfo == null || source?.loadComicPages == null) {
        return null;
      }
      final details = await source!.loadComicInfo!(id);
      if (details.error || details.dataOrNull == null) return null;
      final ep = details.data.chapters?.ids.firstOrNull;
      final pages = await source.loadComicPages!(id, ep);
      if (pages.error || pages.dataOrNull == null || pages.data.isEmpty) {
        return null;
      }
      return ReaderImageProvider(pages.data.first, sourceKey, id, ep ?? '0', 1);
    } catch (_) {
      return null;
    }
  }
}

/// Mutable merge holder for one comic appearing in
/// several random pools (favorite + history + local).
class _MergedHeroCandidate {
  _MergedHeroCandidate(this.data, {this.lastReadAt})
    : hasProgress = data.hasProgress;

  HeroDisplayData data;
  bool hasProgress;
  DateTime? lastReadAt;

  void merge(HeroDisplayData other, {DateTime? lastReadAt}) {
    hasProgress = hasProgress || other.hasProgress;
    if (lastReadAt != null &&
        (this.lastReadAt == null || lastReadAt.isAfter(this.lastReadAt!))) {
      this.lastReadAt = lastReadAt;
    }
    data = HeroDisplayData(
      id: data.id,
      sourceKey: data.sourceKey,
      title: data.title.isNotEmpty ? data.title : other.title,
      cover: data.cover.isNotEmpty ? data.cover : other.cover,
      chapterText: data.chapterText ?? other.chapterText,
      progressText: data.progressText ?? other.progressText,
      hasProgress: hasProgress,
      ep: data.ep > 0 ? data.ep : other.ep,
      page: data.page > 0 ? data.page : other.page,
      historyItem: data.historyItem ?? other.historyItem,
      favoriteItem: data.favoriteItem ?? other.favoriteItem,
      groupName: data.groupName ?? other.groupName,
      localItem: data.localItem ?? other.localItem,
      author: (data.author != null && data.author!.isNotEmpty)
          ? data.author
          : other.author,
      tags: data.tags.isNotEmpty ? data.tags : other.tags,
      description: (data.description != null && data.description!.isNotEmpty)
          ? data.description
          : other.description,
      topicAlbumId: data.topicAlbumId ?? other.topicAlbumId,
      topicTitle: data.topicTitle ?? other.topicTitle,
      topicWorkCount: data.topicWorkCount ?? other.topicWorkCount,
      topicStatsSummary: data.topicStatsSummary ?? other.topicStatsSummary,
      topicPreviewCovers: data.topicPreviewCovers.isNotEmpty
          ? data.topicPreviewCovers
          : other.topicPreviewCovers,
      topicSliceWeights: data.topicSliceWeights ?? other.topicSliceWeights,
      followBadgeText: data.followBadgeText ?? other.followBadgeText,
      followChangeLines: data.followChangeLines.isNotEmpty
          ? data.followChangeLines
          : other.followChangeLines,
      followNewChapters: data.followNewChapters.isNotEmpty
          ? data.followNewChapters
          : other.followNewChapters,
      followTargetKey: data.followTargetKey ?? other.followTargetKey,
      followUpdateFingerprint:
          data.followUpdateFingerprint ?? other.followUpdateFingerprint,
      isCatchUpReminder: data.isCatchUpReminder || other.isCatchUpReminder,
      followEffectiveMode:
          data.followEffectiveMode ?? other.followEffectiveMode,
    );
  }
}

Map<String, String> _resolvedLauncherBuiltInTagDictionary() {
  try {
    return App.locale.languageCode == 'zh'
        ? builtInTopicTagDictionary()
        : const {};
  } catch (_) {
    return const {};
  }
}

/// Core Reading follow takeover items (Stage
/// 8-FollowHomeIntegration-1): unseen update events first, then
/// catch-up backlog, for followed topics only. Pure over injected
/// snapshot/events/work snapshots; zero DB queries.
List<HeroDisplayData> buildFollowHeroTakeoverItems({
  required TopicSnapshot snapshot,
  required TopicScopeConfig scope,
  required List<FollowUpdateEvent> unseenEvents,
  required List<FollowWorkSnapshot> workSnapshots,
  required Map<String, Set<String>> readEpisodesByWorkKey,
  List<History> allHistories = const [],
  List<FavoriteItem> allFavorites = const [],
  int maxItems = 5,
  Map<String, String>? tagDictionary,
  int? nowMs,
  bool filterByEligibility = true,
  FollowUpdateStore? reminderStore,
  Set<String> exemptShownKeys = const {},
  Set<String> ackedThisVisitKeys = const {},
  int visitSeed = 0,
}) {
  final config = scope.followConfig;
  // HeroFollowFix-1 P2-8: eligibility is checked per candidate
  // BEFORE maxItems truncation so later items can backfill.
  bool isEligible(HeroDisplayData d) {
    if (!filterByEligibility || reminderStore == null) return true;
    if (d.followTargetKey == null) return true;
    final key = '${d.followTargetKey}|${d.followUpdateFingerprint}';
    if (d.isCatchUpReminder) {
      return reminderStore.isCatchUpReminderEligible(
        targetKey: d.followTargetKey!,
        fingerprint: d.followUpdateFingerprint ?? '',
        config: config,
        nowMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
        ignoreCooldownThisVisit: exemptShownKeys.contains(key),
        ackedThisVisit: ackedThisVisitKeys.contains(key),
        visitSeed: visitSeed,
      );
    }
    if (ackedThisVisitKeys.contains(key)) return false;
    return reminderStore.isHeroReminderEligible(
      targetKey: d.followTargetKey!,
      fingerprint: d.followUpdateFingerprint ?? '',
      config: config,
      nowMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
      ignoreFrequencyCooldown: exemptShownKeys.contains(key),
    );
  }

  bool heroChannel(TopicFollowHeroMode mode) =>
      mode == TopicFollowHeroMode.takeover ||
      mode == TopicFollowHeroMode.integrate;
  if ((!heroChannel(config.effectiveHeroMode) &&
          !heroChannel(config.effectiveCatchUpHeroMode) &&
          !hasAnyHeroChannelWorkOverride(config)) ||
      !config.hasAnyFollowTargets) {
    return const [];
  }
  final albums = [
    ...snapshot.customAlbums,
    ...snapshot.autoAlbums,
    ...snapshot.smartAlbums,
  ];
  // memberKey -> (album, work), followed works only. Unified
  // candidate collection (FollowWorkspace-1): followed topics
  // first, then direct single-work follows under all-followed.
  final followed = <String, ({TopicAlbum album, TopicWorkItem work})>{};
  for (final candidate in resolveFollowedCatchUpCandidates(
    works: snapshot.works,
    albums: albums,
    config: config,
  )) {
    for (final k in {candidate.work.workKey, ...candidate.work.memberKeys}) {
      followed.putIfAbsent(
        k,
        () => (album: candidate.album, work: candidate.work),
      );
    }
  }
  if (followed.isEmpty) return const [];
  History? historyFor(String key) {
    for (final h in allHistories) {
      if ('${h.sourceKey}@${h.id}' == key) return h;
    }
    return null;
  }

  FavoriteItem? favoriteFor(String key) {
    for (final f in allFavorites) {
      if ('${f.sourceKey}@${f.id}' == key) return f;
    }
    return null;
  }

  final dict = tagDictionary ?? _resolvedLauncherBuiltInTagDictionary();
  List<String> displayTags(TopicWorkItem work, FavoriteItem? fav) {
    final raw = work.canonicalTags.isNotEmpty
        ? work.canonicalTags
        : (fav?.tags ?? const <String>[]);
    final seen = <String>{};
    return [
      for (final t in raw)
        if (translateTopicTagForDisplay(
              t.trim(),
              enabled: scope.showTranslatedTags,
              dictionary: dict,
            ).trim()
            case final v when v.isNotEmpty && seen.add(v))
          v,
    ].take(6).toList();
  }

  HeroDisplayData make({
    required String key,
    required TopicAlbum album,
    required TopicWorkItem work,
    required String title,
    required String cover,
    required String badge,
    required List<String> lines,
    List<String> newChapters = const [],
    String? topicAlbumId,
    int? topicWorkCount,
    String? followTargetKey,
    String? followUpdateFingerprint,
    bool isCatchUpReminder = false,
    TopicFollowHeroMode? followEffectiveMode,
  }) {
    final sep = key.indexOf('@');
    final history = historyFor(key);
    final fav = favoriteFor(key);
    final author = (work.author != null && work.author!.trim().isNotEmpty)
        ? work.author!.trim()
        : (fav != null && fav.author.trim().isNotEmpty
              ? fav.author.trim()
              : null);
    final progressPercent =
        (history != null &&
            history.page > 0 &&
            history.maxPage != null &&
            history.maxPage! > 0)
        ? ((history.page / history.maxPage!) * 100).round().clamp(0, 100)
        : null;
    return HeroDisplayData(
      id: sep > 0 ? key.substring(sep + 1) : key,
      sourceKey: sep > 0 ? key.substring(0, sep) : '',
      title: title.isNotEmpty ? title : (work.title ?? key),
      cover: cover.isNotEmpty ? cover : (work.cover ?? ''),
      chapterText: (history?.ep ?? work.historyEp ?? 0) > 0
          ? 'Chapter ${history?.ep ?? work.historyEp}'
          : null,
      progressText: progressPercent == null ? null : '$progressPercent%',
      hasProgress:
          (history != null && (history.ep > 0 || history.page > 0)) ||
          (work.historyEp ?? 0) > 0 ||
          (work.historyPage ?? 0) > 0,
      ep: history?.ep ?? work.historyEp ?? 0,
      page: history?.page ?? work.historyPage ?? 0,
      historyItem: history,
      favoriteItem: fav,
      groupName: localizedTopicAlbumTitle(
        album,
        translateTag: scope.showTranslatedTags,
        tagDictionary: dict,
      ),
      author: author,
      tags: displayTags(work, fav),
      followBadgeText: badge,
      followChangeLines: lines,
      followNewChapters: newChapters,
      topicAlbumId: topicAlbumId,
      topicTitle: topicAlbumId == null
          ? null
          : localizedTopicAlbumTitle(
              album,
              translateTag: scope.showTranslatedTags,
              tagDictionary: dict,
            ),
      topicWorkCount: topicWorkCount,
      followTargetKey: followTargetKey,
      followUpdateFingerprint: followUpdateFingerprint,
      isCatchUpReminder: isCatchUpReminder,
      followEffectiveMode: followEffectiveMode,
    );
  }

  final out = <HeroDisplayData>[];
  final usedKeys = <String>{};
  final hasUpdateHeroWorkOverride = config.workRulesByKey.values.any(
    (r) =>
        r.updateHeroMode == TopicFollowHeroMode.takeover ||
        r.updateHeroMode == TopicFollowHeroMode.integrate,
  );
  if (config.homeHeroIncludeUpdates &&
      (heroChannel(config.effectiveHeroMode) || hasUpdateHeroWorkOverride)) {
    final events = unseenEvents.where((e) => !e.seen).toList()
      ..sort((a, b) => b.detectedAtMs.compareTo(a.detectedAtMs));
    final entries =
        <
          ({
            FollowUpdateEvent e,
            TopicAlbum album,
            TopicWorkItem work,
            TopicFollowHeroMode updateMode,
          })
        >[];
    for (final e in events) {
      final hit = followed[e.workKey];
      if (hit == null) continue;
      final modes = resolveEffectiveWorkHeroModes(
        config,
        workKey: e.workKey,
        aliases: {hit.work.workKey, ...hit.work.memberKeys},
      );
      if (!heroChannel(modes.updateMode)) continue;
      if (!usedKeys.add(e.workKey)) continue;
      entries.add((
        e: e,
        album: hit.album,
        work: hit.work,
        updateMode: modes.updateMode,
      ));
    }
    HeroDisplayData individual(
      ({
        FollowUpdateEvent e,
        TopicAlbum album,
        TopicWorkItem work,
        TopicFollowHeroMode updateMode,
      })
      entry, {
      bool linkTopic = false,
    }) {
      final e = entry.e;
      final badge = e.newChapters.isNotEmpty
          ? '+${e.newChapters.length} ${'New chapters'.tl}'
          : e.hasPageChange
          ? 'Page count updated'.tl
          : 'Update time changed'.tl;
      return make(
        key: e.workKey,
        album: entry.album,
        work: entry.work,
        title: e.title,
        cover: e.cover,
        badge: badge,
        lines: [
          if (e.hasPageChange && e.oldMaxPage != null && e.newMaxPage != null)
            '${e.oldMaxPage}p → ${e.newMaxPage}p',
          if (e.hasTimeChange)
            '${e.oldUpdateTime ?? ''} → ${e.newUpdateTime ?? ''}',
        ],
        newChapters: [
          for (final c in e.newChapters)
            if (c.title.trim().isNotEmpty) c.title.trim(),
        ],
        topicAlbumId: linkTopic ? entry.album.id : null,
        topicWorkCount: linkTopic ? 1 : null,
        followTargetKey: entry.album.id == allFollowedSmartTopicId
            ? 'work:${e.workKey}'
            : 'topic:${entry.album.id}',
        followUpdateFingerprint:
            '${e.id ?? ''}|${e.detectedAtMs}|${e.newChapterCount}|${e.newMaxPage ?? ''}',
        followEffectiveMode: entry.updateMode,
      );
    }

    HeroDisplayData merged(
      List<
        ({
          FollowUpdateEvent e,
          TopicAlbum album,
          TopicWorkItem work,
          TopicFollowHeroMode updateMode,
        })
      >
      group, {
      required String albumId,
      required String title,
      required String badge,
    }) {
      final first = group.first;
      final mergedMode = group.any(
        (g) => g.updateMode == TopicFollowHeroMode.takeover,
      )
          ? TopicFollowHeroMode.takeover
          : TopicFollowHeroMode.integrate;
      final covers = <({String cover, String memberKey})>[];
      for (final entry in group.take(6)) {
        final member = entry.work.memberKeys.firstWhere(
          (k) => !k.startsWith('local@'),
          orElse: () => entry.e.workKey,
        );
        covers.add((
          cover: entry.e.cover.isNotEmpty
              ? entry.e.cover
              : (entry.work.cover ?? ''),
          memberKey: member,
        ));
      }
      final totalNew = group.fold<int>(
        0,
        (sum, entry) => sum + entry.e.newChapters.length,
      );
      final albumForWeights = TopicAlbum(
        id: albumId,
        title: title,
        kind: TopicKind.smart,
        works: [for (final entry in group) entry.work],
      );
      final sep = first.e.workKey.indexOf('@');
      final badgeHasNewChapters = badge.contains('New chapters'.tl);
      return HeroDisplayData(
        id: sep > 0 ? first.e.workKey.substring(sep + 1) : first.e.workKey,
        sourceKey: sep > 0 ? first.e.workKey.substring(0, sep) : '',
        title: title,
        cover: covers.firstOrNull?.cover ?? '',
        hasProgress: false,
        groupName: title,
        topicAlbumId: albumId,
        topicTitle: title,
        topicWorkCount: group.length,
        topicStatsSummary: [
          if (totalNew > 0 && !badgeHasNewChapters)
            '+$totalNew ${'New chapters'.tl}',
          for (final entry in group.take(3))
            entry.e.title.isNotEmpty
                ? entry.e.title
                : (entry.work.title ?? entry.e.workKey),
        ].join(' · '),
        topicPreviewCovers: covers,
        topicSliceWeights: computeTopicCoverSliceWeights(
          albumForWeights,
          covers,
          enabled: scope.hubWeightedCoverSlices,
        ),
        followBadgeText: badge,
        followChangeLines: [
          if (totalNew > 0 && !badgeHasNewChapters)
            '+$totalNew ${'New chapters'.tl}',
          for (final entry in group.take(3))
            entry.e.title.isNotEmpty
                ? entry.e.title
                : (entry.work.title ?? entry.e.workKey),
        ],
        followNewChapters: [
          for (final entry in group)
            for (final c in entry.e.newChapters)
              if (c.title.trim().isNotEmpty) c.title.trim(),
        ],
        followTargetKey: albumId == allFollowedSmartTopicId
            ? 'merged:all_followed'
            : 'topic:$albumId',
        followUpdateFingerprint: [
          for (final entry in group)
            '${entry.e.id ?? ''}|${entry.e.detectedAtMs}|${entry.e.newChapterCount}|${entry.e.newMaxPage ?? ''}',
        ].join(';'),
        followEffectiveMode: mergedMode,
      );
    }

    switch (config.homeHeroMultiMode) {
      case FollowHeroMultiMode.perComic:
        for (final entry in entries) {
          final d = individual(entry);
          if (!isEligible(d)) continue;
          out.add(d);
          if (out.length >= maxItems) return out;
        }
      case FollowHeroMultiMode.artMerged:
        if (entries.length == 1) {
          final d = individual(entries.first);
          if (isEligible(d)) out.add(d);
        } else if (entries.isNotEmpty) {
          final d = merged(
            entries,
            albumId: allFollowedSmartTopicId,
            title: 'All followed'.tl,
            badge: '${entries.length} ${'followed comics updated'.tl}',
          );
          if (isEligible(d)) out.add(d);
        }
      case FollowHeroMultiMode.byTopic:
        final groups =
            <
              String,
              List<
                ({
                  FollowUpdateEvent e,
                  TopicAlbum album,
                  TopicWorkItem work,
                  TopicFollowHeroMode updateMode,
                })
              >
            >{};
        for (final entry in entries) {
          groups.putIfAbsent(entry.album.id, () => []).add(entry);
        }
        for (final group in groups.values) {
          if (out.length >= maxItems) break;
          final HeroDisplayData d;
          if (group.length == 1) {
            d = individual(group.first, linkTopic: true);
          } else {
            final album = group.first.album;
            final totalNew = group.fold<int>(
              0,
              (sum, entry) => sum + entry.e.newChapters.length,
            );
            d = merged(
              group,
              albumId: album.id,
              title: localizedTopicAlbumTitle(
                album,
                translateTag: scope.showTranslatedTags,
                tagDictionary: dict,
              ),
              badge: totalNew > 0
                  ? '+$totalNew ${'New chapters'.tl}'
                  : '${group.length} ${'updates'.tl}',
            );
          }
          if (isEligible(d)) out.add(d);
        }
    }
    if (out.length >= maxItems) return out;
  }
  final hasCatchUpHeroWorkOverride = config.workRulesByKey.values.any(
    (r) =>
        r.catchUpHeroMode == TopicFollowHeroMode.takeover ||
        r.catchUpHeroMode == TopicFollowHeroMode.integrate,
  );
  if (heroChannel(config.effectiveCatchUpHeroMode) ||
      hasCatchUpHeroWorkOverride) {
    final snapByKey = {for (final s in workSnapshots) s.workKey: s};
    final items =
        <
          ({
            TopicAlbum album,
            TopicWorkItem work,
            FollowCatchUpItem item,
            TopicFollowHeroMode catchUpMode,
          })
        >[];
    final seenWorks = <String>{};
    for (final entry in followed.entries) {
      final work = entry.value.work;
      if (!seenWorks.add(work.workKey)) continue;
      final member = work.memberKeys.isNotEmpty
          ? work.memberKeys.first
          : work.workKey;
      if (usedKeys.contains(member) || usedKeys.contains(work.workKey)) {
        continue;
      }
      final aliases = {work.workKey, ...work.memberKeys};
      final modes = resolveEffectiveWorkHeroModes(
        config,
        workKey: member,
        aliases: aliases,
      );
      if (!heroChannel(modes.catchUpMode)) continue;
      final policy = resolveEffectiveFollowPolicy(
        config,
        sourceKey: member.split('@').first,
        topicId: entry.value.album.id,
        workKey: member,
        aliases: aliases,
      );
      if (!policy.catchUpReminderEnabled) continue;
      final item = computeFollowCatchUpItem(
        work: work,
        snapshot: snapByKey[member] ?? snapByKey[work.workKey],
        readEpisodeKeys: {
          ...?readEpisodesByWorkKey[work.workKey],
          ...?readEpisodesByWorkKey[member],
        },
        minUnreadChapters: policy.catchUpMinUnreadChapters,
        ignoredChapterGroups: resolveIgnoredChapterGroups(
          config,
          workKey: member,
          aliases: aliases,
        ),
      );
      if (item != null) {
        items.add((
          album: entry.value.album,
          work: work,
          item: item,
          catchUpMode: modes.catchUpMode,
        ));
      }
    }
    items.sort(
      (a, b) => b.item.unreadChapters.compareTo(a.item.unreadChapters),
    );
    for (final e in items) {
      if (out.length >= maxItems) break;
      final item = e.item;
      final d = make(
        key: item.memberKey,
        album: e.album,
        work: e.work,
        title: item.title,
        cover: item.cover,
        badge: '${'Catch-up'.tl} ${item.unreadChapters} ${'unread'.tl}',
        lines: [
          '${'Read chapters'.tl} ${item.readChapters} / ${item.totalChapters}',
          if ((item.nextUnreadChapterTitle ?? '').isNotEmpty)
            '${'Next chapter'.tl}: ${item.nextUnreadChapterTitle}',
          if ((item.latestChapterTitle ?? '').isNotEmpty)
            '${'Latest'.tl}: ${item.latestChapterTitle}',
        ],
        followTargetKey: e.album.id == allFollowedSmartTopicId
            ? 'catchup:work:${item.memberKey}'
            : 'catchup:topic:${e.album.id}:${item.memberKey}',
        followUpdateFingerprint:
            'catchup|${item.totalChapters}|${item.latestChapterTitle ?? ''}',
        isCatchUpReminder: true,
        followEffectiveMode: e.catchUpMode,
      );
      if (isEligible(d)) out.add(d);
    }
  }
  return out;
}

class _CoreReadingRegion extends StatefulWidget {
  const _CoreReadingRegion({
    required this.config,
    required this.isCompact,
    required this.lastHistory,
    required this.recentHistories,
    required this.recentLocals,
    required this.allFavorites,
    this.favoriteGroups = const {},
    this.allHistories = const [],
    this.allLocals = const [],
    this.readingSeconds = const {},
    this.recentShownCounts,
    this.randomSeed,
    this.topicSnapshot,
    this.metaByKey = const {},
    this.onTopicsChanged,
    this.topicShelfSeed,
    this.topicScope,
    this.onShuffleTopics,
    this.tagTranslationOverrides,
    this.followUpdateStore,
    this.followUpdateScheduler,
    this.topicRepository,
    this.readEpisodesLoader,
  });

  final LauncherHomeConfig config;
  final bool isCompact;
  final History? lastHistory;
  final List<History> recentHistories;
  final List<LocalComic> recentLocals;
  final List<FavoriteItem> allFavorites;
  final Map<String, List<FavoriteItem>> favoriteGroups;
  final List<History> allHistories;
  final List<LocalComic> allLocals;
  final Map<String, int> readingSeconds;

  /// Injected recent-shown counts (tests); null derives
  /// from the stored display-group records.
  final Map<String, int>? recentShownCounts;
  final int? randomSeed;
  final TopicSnapshot? topicSnapshot;
  final Map<String, ComicMetaRecord> metaByKey;

  /// Refresh home data after returning from Topic Hub so
  /// new/pinned/scope changes take effect immediately.
  final void Function()? onTopicsChanged;
  final int? topicShelfSeed;
  final TopicScopeConfig? topicScope;
  final VoidCallback? onShuffleTopics;
  final Map<String, String>? tagTranslationOverrides;
  final FollowUpdateStore? followUpdateStore;
  final FollowUpdateScheduler? followUpdateScheduler;
  final TopicRepository? topicRepository;
  final Map<String, Set<String>> Function()? readEpisodesLoader;

  @override
  State<_CoreReadingRegion> createState() => _CoreReadingRegionState();
}

class _CoreReadingRegionState extends State<_CoreReadingRegion> {
  late int _randomSeed =
      widget.randomSeed ?? (DateTime.now().millisecondsSinceEpoch & 0x7fffffff);

  /// Recent-shown counts snapshot for the current seed.
  /// Writing a display-group record must not change the
  /// batch on the next rebuild (that would write again);
  /// shuffle captures fresh counts under the new seed.
  Map<String, int>? _countsSnapshot;
  int? _countsSeed;
  String? _lastRecordSignature;
  String? _pendingRecordSignature;

  /// Topics shelf session plan (Stage 8-TopicArch-3): recomputed
  /// only when seed / scope / snapshot identity / hero covers
  /// change, so scroll and unrelated setState never reshuffle.
  ({
    int seed,
    String scopeSig,
    List<String> albumIds,
    Map<String, List<({String cover, String memberKey})>> previews,
  })?
  _topicShelfPlan;
  int _topicShelfShuffleOffset = 0;
  late final int _localTopicShelfSeed =
      DateTime.now().millisecondsSinceEpoch & 0x7fffffff;
  bool? _shelfWasVisible;
  bool _heroTakeoverConsumedThisVisit = false;
  final Set<String> _shownReminderKeys = {};
  final Set<String> _ackedThisVisitKeys = {};
  int _visitRandomSeed = DateTime.now().millisecondsSinceEpoch & 0x7fffffff;
  ({int unseen, int catchUp, Map<String, int> perAlbum})
  _followBadgeCountsCache = (unseen: 0, catchUp: 0, perAlbum: const {});
  List<FollowStaleItem> _followStaleItemsCache = const [];
  FollowUpdateEvent? _followSingleUnseenEventCache;
  Map<String, Set<String>> _followAliasesCache = const {};

  /// O(1) cache key for [_followBadgeCounts] (FollowFinalPolish):
  /// store revision + snapshot identity + follow-config signature.
  /// Rebuilds with an unchanged key reuse the cached counts
  /// instead of rescanning albums/events/catch-up works.
  (int, int, String)? _followBadgeCountsCacheKey;

  int get _effectiveTopicShelfSeed =>
      (widget.topicShelfSeed ?? _localTopicShelfSeed) +
      _topicShelfShuffleOffset;

  TopicRepository get _topicRepo =>
      widget.topicRepository ?? TopicRepository();
  bool _listeningGlobalScope = false;
  bool _followChecking = false;
  TopicScopeConfig? _cachedScope;
  TopicScopeConfig? _localFollowScopeOverride;

  TopicScopeConfig get _topicScope {
    if (_localFollowScopeOverride != null) return _localFollowScopeOverride!;
    if (widget.topicScope != null) return widget.topicScope!;
    try {
      return _topicRepo.loadScope();
    } catch (_) {
      return const TopicScopeConfig();
    }
  }

  Map<String, String> get _tagDictionary =>
      widget.tagTranslationOverrides ?? _resolvedLauncherBuiltInTagDictionary();

  FollowUpdateStore get _followStore =>
      widget.followUpdateStore ?? FollowUpdateStore();

  void _onFollowRevision() {
    if (mounted) setState(() {});
  }

  void _onScopeRevision() {
    if (!mounted) return;
    if (widget.topicScope != null) return;
    final next = _topicScope;
    if (next == _cachedScope) return;
    setState(() {
      _cachedScope = next;
      _followBadgeCountsCacheKey = null;
    });
  }

  @override
  void initState() {
    super.initState();
    _cachedScope = _topicScope;
    _followStore.revision.addListener(_onFollowRevision);
    _topicRepo.scopeRevision.addListener(_onScopeRevision);
    _listeningGlobalScope = !_topicRepo.isIsolated;
    if (_listeningGlobalScope) {
      TopicRepository.globalScopeRevision.addListener(_onScopeRevision);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _maybeFollowHomeEnter();
    });
  }

  @override
  void dispose() {
    _followStore.revision.removeListener(_onFollowRevision);
    _topicRepo.scopeRevision.removeListener(_onScopeRevision);
    if (_listeningGlobalScope) {
      TopicRepository.globalScopeRevision.removeListener(_onScopeRevision);
    }
    super.dispose();
  }

  int? _safeFollowLastRunAtMs() {
    try {
      return _topicRepo.loadFollowLastRunAtMs();
    } catch (_) {
      return null;
    }
  }

  String _formatFollowCheckTime(int? lastRunAtMs) {
    if (lastRunAtMs == null || lastRunAtMs <= 0) return 'Never checked'.tl;
    final dt = DateTime.fromMillisecondsSinceEpoch(lastRunAtMs);
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final hhmm = '${two(dt.hour)}:${two(dt.minute)}';
    final sameDay =
        dt.year == now.year && dt.month == now.month && dt.day == now.day;
    final stamp = sameDay ? hhmm : '${two(dt.month)}-${two(dt.day)} $hhmm';
    return '${'Last checked'.tl} $stamp';
  }

  Future<void> _triggerManualFollowCheck() async {
    if (_followChecking) return;
    if (widget.followUpdateScheduler == null && !App.isInitialized) return;
    setState(() => _followChecking = true);
    try {
      final scope = _topicScope;
      var albums = <TopicAlbum>[];
      final injectedSnap = widget.topicSnapshot;
      if (injectedSnap != null) {
        albums = [
          ...injectedSnap.customAlbums,
          ...injectedSnap.autoAlbums,
          ...injectedSnap.smartAlbums,
        ];
      } else {
        try {
          final snap = _topicRepo.loadTopicSnapshot(scopeOverride: scope);
          albums = [
            ...snap.customAlbums,
            ...snap.autoAlbums,
            ...snap.smartAlbums,
          ];
        } catch (_) {}
      }
      final scheduler =
          widget.followUpdateScheduler ??
          FollowUpdateScheduler(store: _followStore);
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      await scheduler.run(
        albums: albums,
        config: scope.followConfig,
        trigger: FollowCheckTrigger.manual,
        nowMs: nowMs,
        ignoreWorkCooldown: true,
      );
      try {
        _topicRepo.saveFollowLastRunAtMs(nowMs);
      } catch (_) {}
    } catch (_) {
      // Safe fail-closed on network/scheduler error.
    } finally {
      if (mounted) {
        setState(() {
          _followChecking = false;
          _followBadgeCountsCacheKey = null;
        });
      }
    }
  }

  Widget _buildTopicsFollowBadge(
    BuildContext context, {
    required int unseen,
    required int catchUp,
    int staleCount = 0,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final hasUnseen = unseen > 0;
    final hasSoft = staleCount > 0 || catchUp > 0;
    final targetTab = hasUnseen ? 2 : (hasSoft ? 1 : 0);
    final labelText = hasUnseen
        ? '${'Follow center'.tl} · $unseen'
        : staleCount > 0
        ? '${'Follow center'.tl} · $staleCount'
        : catchUp > 0
        ? '${'Follow center'.tl} · $catchUp'
        : 'Follow center'.tl;
    return ActionChip(
      key: const ValueKey('home_topics_follow_badge'),
      backgroundColor: hasUnseen
          ? scheme.primaryContainer
          : (hasSoft
                ? scheme.surfaceContainerLow
                : scheme.surfaceContainerLowest),
      side: BorderSide(
        color: hasUnseen
            ? scheme.primary
            : scheme.outlineVariant.withValues(alpha: hasSoft ? 1.0 : 0.6),
      ),
      avatar: Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(
            Icons.update,
            size: 14,
            color: hasUnseen ? scheme.primary : scheme.onSurfaceVariant,
          ),
          if (hasUnseen)
            Positioned(
              right: -3,
              top: -3,
              child: Container(
                key: const ValueKey('home_topics_follow_badge_dot'),
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: scheme.error,
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
      label: Text(labelText),
      onPressed: () => _openTopicHub(null, true, false, targetTab),
    );
  }

  Future<void> _ackSingleStaleReminder(FollowStaleItem item) async {
    final aliases = _followAliasesCache[item.workKey] ?? const <String>{};
    final sourceKey = item.memberKey.split('@').first;
    final policy = resolveEffectiveFollowPolicy(
      _topicScope.followConfig,
      sourceKey: sourceKey,
      workKey: item.memberKey,
      aliases: aliases,
    );
    final snoozeUntil =
        DateTime.now().millisecondsSinceEpoch +
        policy.staleReminderDays * 86400000;
    final nextConfig = setWorkStaleSnooze(
      _topicScope.followConfig,
      workKey: item.workKey,
      snoozeUntilMs: snoozeUntil,
      aliases: aliases,
    );
    final nextScope = _topicScope.copyWith(followConfig: nextConfig);
    try {
      _topicRepo.saveScope(nextScope);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _localFollowScopeOverride = nextScope;
      _cachedScope = nextScope;
      _followBadgeCountsCacheKey = null;
      _followBadgeCountsCache = _followBadgeCounts();
    });
  }

  Future<void> _ackSingleUnseenEvent(FollowUpdateEvent event) async {
    try {
      _followStore.markWorkEventsSeen(event.sourceKey, event.comicId);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _followBadgeCountsCacheKey = null;
      _followBadgeCountsCache = _followBadgeCounts();
    });
  }

  Widget _buildTopicsFollowBar(
    BuildContext context, {
    required int unseen,
    required int catchUp,
    List<FollowStaleItem> staleItems = const [],
    FollowUpdateEvent? singleUnseenEvent,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final staleCount = staleItems.length;
    final hasUnseen = unseen > 0;
    final hasCatchUp = catchUp > 0;
    final hasStale = staleCount > 0;
    final hasSoft = hasStale || hasCatchUp;
    final targetTab = hasUnseen ? 2 : (hasSoft ? 1 : 0);

    final isSingleStale = !hasUnseen && staleCount == 1 && !hasCatchUp;
    final isSingleUnseen =
        unseen == 1 && !hasStale && !hasCatchUp && singleUnseenEvent != null;
    final showSingleAck = isSingleStale || isSingleUnseen;

    final bgColor = hasUnseen
        ? scheme.primaryContainer
        : (hasSoft
              ? scheme.surfaceContainerLow
              : scheme.surfaceContainerLowest);
    final borderColor = hasUnseen
        ? scheme.primary.withValues(alpha: 0.55)
        : (hasSoft
              ? scheme.outlineVariant
              : scheme.outlineVariant.withValues(alpha: 0.5));
    final fgColor = hasUnseen
        ? scheme.onPrimaryContainer
        : (hasSoft ? scheme.onSurface : scheme.onSurfaceVariant);

    final parts = <String>['Follow center'.tl];
    if (isSingleUnseen) {
      final title = singleUnseenEvent.title.trim().isNotEmpty
          ? singleUnseenEvent.title.trim()
          : singleUnseenEvent.workKey;
      parts.add('${'New updates'.tl}: $title');
    } else if (isSingleStale) {
      final s = staleItems.first;
      final title = s.title.trim().isNotEmpty ? s.title.trim() : s.workKey;
      parts.add('${'Idle reminder'.tl}: $title');
      parts.add('${s.idleDays}${'d unread'.tl}');
      parts.add('${s.unreadChapters}');
    } else {
      if (hasUnseen) {
        parts.add('${'New updates'.tl} $unseen');
      }
      if (hasStale) {
        parts.add('${'Idle reminder'.tl} $staleCount');
      }
      if (hasCatchUp) {
        parts.add('${'Catch-up'.tl} $catchUp');
      }
    }
    if (config.followEntryShowCheckTime) {
      parts.add(_formatFollowCheckTime(_safeFollowLastRunAtMs()));
    }

    return Material(
      key: const ValueKey('home_topics_follow_bar'),
      color: bgColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: borderColor, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: 36,
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                key: const ValueKey('home_topics_follow_badge'),
                borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(9),
                ),
                onTap: () => _openTopicHub(null, true, false, targetTab),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Icon(
                            Icons.update_outlined,
                            size: 16,
                            color: hasUnseen
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                          if (hasUnseen)
                            Positioned(
                              right: -2,
                              top: -2,
                              child: Container(
                                key: const ValueKey(
                                  'home_topics_follow_badge_dot',
                                ),
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: scheme.error,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          parts.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: hasUnseen
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: fgColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (showSingleAck)
              IconButton(
                key: const ValueKey('home_topics_follow_single_ack'),
                tooltip: 'Dismiss reminder'.tl,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                onPressed: () {
                  if (isSingleStale) {
                    _ackSingleStaleReminder(staleItems.first);
                  } else if (isSingleUnseen) {
                    _ackSingleUnseenEvent(singleUnseenEvent);
                  }
                },
                icon: Icon(
                  Icons.check_rounded,
                  size: 16,
                  color: hasUnseen ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
            IconButton(
              key: const ValueKey('home_topics_follow_refresh'),
              tooltip: 'Check now'.tl,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              onPressed: _followChecking ? null : _triggerManualFollowCheck,
              icon: _followChecking
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      Icons.refresh,
                      size: 16,
                      color: hasUnseen ? scheme.primary : scheme.onSurfaceVariant,
                    ),
            ),
            const SizedBox(width: 2),
          ],
        ),
      ),
    );
  }

  void _maybeFollowHomeEnter() {
    final snapshot = widget.topicSnapshot;
    if (snapshot == null) return;
    if (widget.followUpdateScheduler == null && !App.isInitialized) return;
    final scope = _topicScope;
    if (!scope.followConfig.hasAnyFollowTargets) return;
    unawaited(
      TopicFollowCoordinator.instance
          .triggerIfDue(
            trigger: FollowCheckTrigger.homeEnter,
            albums: [
              ...snapshot.customAlbums,
              ...snapshot.autoAlbums,
              ...snapshot.smartAlbums,
            ],
            scope: scope,
            repository: widget.topicRepository ?? TopicRepository(),
            store: _followStore,
            scheduler: widget.followUpdateScheduler,
          )
          .catchError((_) => null),
    );
  }

  Map<String, Set<String>> _readEpisodes() {
    try {
      return widget.readEpisodesLoader?.call() ??
          (widget.topicRepository ?? TopicRepository())
              .loadReadEpisodesByWorkKey();
    } catch (_) {
      return const {};
    }
  }

  /// Shelf follow badge counts: total unseen / catch-up works and
  /// per-album unseen counts. Zero when badge indicator is off.
  ({int unseen, int catchUp, Map<String, int> perAlbum}) _followBadgeCounts() {
    const empty = (unseen: 0, catchUp: 0, perAlbum: <String, int>{});
    final snapshot = widget.topicSnapshot;
    final scope = _topicScope;
    final config = scope.followConfig;
    final cacheKey = (
      _followStore.revision.value,
      identityHashCode(snapshot),
      config.toJson().toString(),
    );
    if (_followBadgeCountsCacheKey == cacheKey) {
      return _followBadgeCountsCache;
    }
    ({int unseen, int catchUp, Map<String, int> perAlbum}) store(
      ({int unseen, int catchUp, Map<String, int> perAlbum}) value, {
      List<FollowStaleItem> staleItems = const [],
      FollowUpdateEvent? singleUnseenEvent,
      Map<String, Set<String>> aliasesByKey = const {},
    }) {
      _followBadgeCountsCacheKey = cacheKey;
      _followBadgeCountsCache = value;
      _followStaleItemsCache = staleItems;
      _followSingleUnseenEventCache = singleUnseenEvent;
      _followAliasesCache = aliasesByKey;
      String? singleKey;
      String? singleTitle;
      if (value.unseen == 1 &&
          staleItems.isEmpty &&
          value.catchUp == 0 &&
          singleUnseenEvent != null) {
        singleKey = singleUnseenEvent.workKey;
        singleTitle = singleUnseenEvent.title.trim().isNotEmpty
            ? singleUnseenEvent.title.trim()
            : singleUnseenEvent.workKey;
      } else if (value.unseen == 0 &&
          staleItems.length == 1 &&
          value.catchUp == 0) {
        final s = staleItems.first;
        singleKey = s.workKey;
        singleTitle = s.title.trim().isNotEmpty ? s.title.trim() : s.workKey;
      }
      _followStore.publishNavBadgeState(
        FollowNavBadgeSnapshot(
          unseenUpdates: value.unseen,
          staleCount: staleItems.length,
          catchUpCount: value.catchUp,
          singleReminderWorkKey: singleKey,
          singleReminderTitle: singleTitle,
        ),
      );
      return value;
    }

    if (snapshot == null ||
        !config.homeBadgeIndicator ||
        !config.hasAnyFollowTargets) {
      return store(empty);
    }
    try {
      final albums = [
        ...snapshot.customAlbums,
        ...snapshot.autoAlbums,
        ...snapshot.smartAlbums,
      ];
      final memberAlbums = <String, Set<String>>{};
      final aliasesByKey = <String, Set<String>>{};
      for (final album in albums) {
        if (!config.followedTopicIds.contains(album.id)) continue;
        for (final work in resolveFollowedWorksForAlbum(album, config)) {
          final ks = {work.workKey, ...work.memberKeys};
          for (final k in ks) {
            memberAlbums.putIfAbsent(k, () => {}).addAll({
              album.id,
              allFollowedSmartTopicId,
            });
            aliasesByKey.putIfAbsent(k, () => {}).addAll(ks);
          }
        }
      }
      for (final work in snapshot.works) {
        final keys = {work.workKey, ...work.memberKeys};
        if (!keys.any(config.followedWorkKeys.contains)) continue;
        for (final k in keys) {
          memberAlbums.putIfAbsent(k, () => {}).add(allFollowedSmartTopicId);
          aliasesByKey.putIfAbsent(k, () => {}).addAll(keys);
        }
      }
      final hasEnabledUpdateWorkOverride = config.workRulesByKey.values.any(
        (r) =>
            r.updateHeroMode != null &&
            r.updateHeroMode != TopicFollowHeroMode.disabled,
      );
      final perAlbum = <String, int>{};
      var unseen = 0;
      FollowUpdateEvent? firstUnseenEvent;
      for (final e
          in (config.effectiveHeroMode == TopicFollowHeroMode.disabled &&
                  !hasEnabledUpdateWorkOverride)
              ? const <FollowUpdateEvent>[]
              : _followStore.listEvents(limit: 200)) {
        if (e.seen) continue;
        final hits = memberAlbums[e.workKey];
        if (hits == null) continue;
        final modes = resolveEffectiveWorkHeroModes(
          config,
          workKey: e.workKey,
          aliases: aliasesByKey[e.workKey] ?? const {},
        );
        if (modes.updateMode == TopicFollowHeroMode.disabled) continue;
        unseen++;
        firstUnseenEvent ??= e;
        for (final id in hits) {
          perAlbum[id] = (perAlbum[id] ?? 0) + 1;
        }
      }
      final hasEnabledCatchUpWorkOverride = config.workRulesByKey.values.any(
        (r) =>
            r.catchUpHeroMode != null &&
            r.catchUpHeroMode != TopicFollowHeroMode.disabled,
      );
      final catchUpEnabled =
          config.effectiveCatchUpHeroMode != TopicFollowHeroMode.disabled ||
          hasEnabledCatchUpWorkOverride;
      final staleEnabled =
          config.staleReminderEnabled ||
          config.workRulesByKey.values.any(
            (r) => r.staleReminderEnabled == true,
          );
      var catchUp = 0;
      final staleItems = <FollowStaleItem>[];
      if (catchUpEnabled || staleEnabled) {
        final snaps = {
          for (final s in _followStore.getAllSnapshots()) s.workKey: s,
        };
        final read = _readEpisodes();
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final seenCatchUpWorks = <String>{};
        for (final candidate in resolveFollowedCatchUpCandidates(
          works: snapshot.works,
          albums: albums,
          config: config,
        )) {
          final work = candidate.work;
          if (!seenCatchUpWorks.add(work.workKey)) continue;
          final member = work.memberKeys.firstWhere(
            (k) => !k.startsWith('local@'),
            orElse: () => work.memberKeys.isNotEmpty
                ? work.memberKeys.first
                : work.workKey,
          );
          final aliases = {work.workKey, ...work.memberKeys};
          aliasesByKey.putIfAbsent(work.workKey, () => {}).addAll(aliases);
          final policy = resolveEffectiveFollowPolicy(
            config,
            sourceKey: member.split('@').first,
            topicId: candidate.policyTopicId,
            workKey: member,
            aliases: aliases,
          );
          final snap =
              snaps[member] ??
              snaps[work.workKey] ??
              work.memberKeys
                  .map((k) => snaps[k])
                  .whereType<FollowWorkSnapshot>()
                  .firstOrNull;
          final readKeys = {
            ...?read[work.workKey],
            ...?read[member],
            for (final k in work.memberKeys) ...?read[k],
          };
          final ignoredGroups = resolveIgnoredChapterGroups(
            config,
            workKey: member,
            aliases: aliases,
          );
          if (catchUpEnabled) {
            final modes = resolveEffectiveWorkHeroModes(
              config,
              workKey: member,
              aliases: aliases,
            );
            if (modes.catchUpMode != TopicFollowHeroMode.disabled &&
                policy.catchUpReminderEnabled) {
              final item = computeFollowCatchUpItem(
                work: work,
                snapshot: snap,
                readEpisodeKeys: readKeys,
                minUnreadChapters: policy.catchUpMinUnreadChapters,
                ignoredChapterGroups: ignoredGroups,
              );
              if (item != null) catchUp++;
            }
          }
          if (policy.staleReminderEnabled) {
            final stale = computeFollowStaleItem(
              work: work,
              snapshot: snap,
              readEpisodeKeys: readKeys,
              ignoredChapterGroups: ignoredGroups,
              staleDays: policy.staleReminderDays,
              snoozeUntilMs: policy.staleSnoozeUntilMs,
              nowMs: nowMs,
            );
            if (stale != null) staleItems.add(stale);
          }
        }
      }
      return store(
        (unseen: unseen, catchUp: catchUp, perAlbum: perAlbum),
        staleItems: staleItems,
        singleUnseenEvent: unseen == 1 ? firstUnseenEvent : null,
        aliasesByKey: aliasesByKey,
      );
    } catch (_) {
      return store(empty);
    }
  }

  String _albumTitle(TopicAlbum album) => localizedTopicAlbumTitle(
    album,
    translateTag: _topicScope.showTranslatedTags,
    tagDictionary: _tagDictionary,
  );

  // Reverse comic -> topic lookup over the in-memory snapshot
  // (zero DB queries), cached by snapshot identity + pinned ids.
  // Priority: pinned > custom > tag > author > smart (unread
  // smart excluded so it never claims every unread comic).
  (int, String, Map<String, ({TopicAlbum album, TopicWorkItem work})>)?
  _topicLookupCache;
  (int, Set<String>)? _shallowDenoiseCache;

  Map<String, ({TopicAlbum album, TopicWorkItem work})> _topicLookup() {
    final snapshot = widget.topicSnapshot;
    if (snapshot == null) return const {};
    final scope = _topicScope;
    final pinnedKey = scope.pinnedTopicIds.join(',');
    final cached = _topicLookupCache;
    if (cached != null &&
        cached.$1 == identityHashCode(snapshot) &&
        cached.$2 == pinnedKey) {
      return cached.$3;
    }
    int rank(TopicAlbum a) {
      if (a.isPinned || scope.pinnedTopicIds.contains(a.id)) return 5;
      return switch (a.kind) {
        TopicKind.custom => 4,
        TopicKind.tag => 3,
        TopicKind.author => 2,
        TopicKind.smart => 1,
      };
    }

    final albums = [
      ...snapshot.customAlbums,
      ...snapshot.autoAlbums,
      ...snapshot.smartAlbums.where(
        (a) => a.id != 'auto:smart:progress-unread',
      ),
    ]..sort((a, b) => rank(a).compareTo(rank(b)));
    final map = <String, ({TopicAlbum album, TopicWorkItem work})>{};
    for (final album in albums) {
      for (final work in album.works) {
        for (final key in {work.workKey, ...work.memberKeys}) {
          if (key.contains('@')) map[key] = (album: album, work: work);
        }
      }
    }
    _topicLookupCache = (identityHashCode(snapshot), pinnedKey, map);
    return map;
  }

  Set<String> get _shallowDenoiseKeys {
    if (!_topicScope.albumDenoiseShallowProgress) return const {};
    final snapshot = widget.topicSnapshot;
    if (snapshot == null) return const {};
    final cached = _shallowDenoiseCache;
    if (cached != null && cached.$1 == identityHashCode(snapshot)) {
      return cached.$2;
    }
    // Cover ALL snapshot works, including shallow works not
    // claimed by any album, so Core/Recent denoise agrees.
    final keys = <String>{
      for (final w in snapshot.works)
        if (isShallowReadWork(w)) ...{w.workKey, ...w.memberKeys},
    };
    _shallowDenoiseCache = (identityHashCode(snapshot), keys);
    return keys;
  }

  void _shuffleTopicShelf() {
    if (widget.onShuffleTopics != null) {
      widget.onShuffleTopics!();
    } else {
      setState(() => _topicShelfShuffleOffset++);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible =
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true);
    final entered = _shelfWasVisible == false && visible;
    _shelfWasVisible = visible;
    // Standalone region (tests): the parent LauncherHomePage
    // owns the deferred seed bump in production, so only
    // self-refresh when no parent shuffle callback is wired.
    if (entered &&
        widget.onShuffleTopics == null &&
        _topicScope.refreshHomeShelfOnEnter) {
      _topicShelfShuffleOffset++;
    }
    if (entered) {
      // HeroFollowFix-1 P2-7: a new visit re-evaluates
      // remaining targets and frequency counts from scratch.
      _heroTakeoverConsumedThisVisit = false;
      _shownReminderKeys.clear();
      _ackedThisVisitKeys.clear();
      _visitRandomSeed = DateTime.now().millisecondsSinceEpoch & 0x7fffffff;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _maybeFollowHomeEnter();
      });
    }
  }

  LauncherHomeConfig get config => widget.config;
  History? get lastHistory => widget.lastHistory;
  List<History> get recentHistories => widget.recentHistories;
  List<LocalComic> get recentLocals => widget.recentLocals;
  List<FavoriteItem> get allFavorites => widget.allFavorites;
  Map<String, List<FavoriteItem>> get favoriteGroups => widget.favoriteGroups;

  void _openComicReader(BuildContext context, HeroDisplayData heroData) {
    if (heroData.id.isEmpty || heroData.sourceKey.isEmpty) {
      return;
    }
    final targetContext = App.rootNavigatorKey.currentContext ?? context;
    targetContext.to(
      () => ReaderWithLoading(
        id: heroData.id,
        sourceKey: heroData.sourceKey,
        initialEp: heroData.ep > 0 ? heroData.ep : 1,
        initialPage: heroData.page > 0 ? heroData.page : 1,
      ),
    );
  }

  void _openComicDetails(
    BuildContext context, {
    required String id,
    required String sourceKey,
    required String cover,
    required String title,
    int? heroID,
  }) {
    if (id.isEmpty || sourceKey.isEmpty) return;
    TabletDualPaneController.openComicFromList(
      id: id,
      sourceKey: sourceKey,
      cover: cover,
      title: title,
      heroID: heroID,
    );
  }

  Map<String, int> _shownCounts() {
    if (_countsSnapshot != null && _countsSeed == _randomSeed) {
      return _countsSnapshot!;
    }
    final counts =
        widget.recentShownCounts ??
        buildRecentShownCounts(
          parseHeroRandomGroupRecords(
            appdata.settings[heroRandomGroupHistoryPrefsKey],
          ),
        );
    _countsSnapshot = counts;
    _countsSeed = _randomSeed;
    return counts;
  }

  void _shuffleRandom() {
    var next = math.Random().nextInt(0x7fffffff);
    if (next == _randomSeed) next = (next + 1) & 0x7fffffff;
    setState(() {
      _randomSeed = next;
      _countsSnapshot = null;
      _countsSeed = null;
    });
  }

  Future<void> _openRandomHistory() async {
    // The counts snapshot stays frozen for the current seed:
    // the active batch is already recorded, so re-reading
    // counts on return would redraw a ghost batch and write
    // a duplicate record. Deletions take effect on the next
    // shuffle (which clears the snapshot) or page rebuild.
    await _openSecondaryPage(context, const HeroRandomGroupHistoryPage());
  }

  /// Append a display-group record when the random batch
  /// truly changed (seed + source + member keys). Never
  /// writes from build: the write runs post-frame, and
  /// rebuilds with the same signature are no-ops.
  void _maybeScheduleRecord(List<HeroDisplayData> list) {
    if (!config.heroSource.isRandom || list.isEmpty) return;
    final signature =
        '$_randomSeed|${config.heroSource.name}|'
        '${list.map((e) => '${e.sourceKey}@${e.id}').join(',')}';
    if (signature == _lastRecordSignature ||
        signature == _pendingRecordSignature) {
      return;
    }
    _pendingRecordSignature = signature;
    final seed = _randomSeed;
    final source = config.heroSource;
    final limit = config.heroRandomHistoryLimit;
    final items = [
      for (final e in list)
        HeroRandomGroupItem(
          id: e.id,
          sourceKey: e.sourceKey,
          title: e.title,
          cover: e.cover,
          groupName: e.groupName,
        ),
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pendingRecordSignature != signature) return;
      _pendingRecordSignature = null;
      try {
        final records = parseHeroRandomGroupRecords(
          appdata.settings[heroRandomGroupHistoryPrefsKey],
        );
        final newest = records.isEmpty ? null : records.first;
        final newestSignature = newest == null
            ? null
            : '${newest.seed}|${newest.sourceSummary}|'
                  '${newest.items.map((e) => e.key).join(',')}';
        if (newestSignature != signature) {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          appdata.settings[heroRandomGroupHistoryPrefsKey] =
              heroRandomGroupRecordsToJson([
                HeroRandomGroupRecord(
                  id: '$nowMs-$seed',
                  createdAtMs: nowMs,
                  seed: seed,
                  sourceSummary: source.name,
                  items: items,
                ),
                ...records,
              ], limit);
          // Local-only key: persist without cloud sync.
          unawaited(appdata.saveData(false).catchError((_) {}));
        }
        _lastRecordSignature = signature;
      } catch (_) {
        // Record keeping must never break the home page.
      }
    });
  }

  void _recordFollowShown(HeroDisplayData d) {
    final target = d.followTargetKey;
    if (target == null) return;
    final mode =
        d.followEffectiveMode ??
        (d.isCatchUpReminder
            ? _topicScope.followConfig.effectiveCatchUpHeroMode
            : _topicScope.followConfig.effectiveHeroMode);
    if (mode == TopicFollowHeroMode.badgeOnly ||
        mode == TopicFollowHeroMode.disabled) {
      return;
    }
    final shownKey = '$target|${d.followUpdateFingerprint}';
    if (!_shownReminderKeys.add(shownKey)) return;
    try {
      if (d.isCatchUpReminder) {
        _followStore.recordCatchUpReminderShown(
          targetKey: target,
          fingerprint: d.followUpdateFingerprint ?? '',
          nowMs: DateTime.now().millisecondsSinceEpoch,
          periodDays: _topicScope.followConfig.catchUpReminderPeriodDays,
        );
      } else {
        _followStore.recordHeroReminderShown(
          targetKey: target,
          fingerprint: d.followUpdateFingerprint ?? '',
          nowMs: DateTime.now().millisecondsSinceEpoch,
        );
      }
    } catch (_) {}
  }

  void _recordFollowInteraction(HeroDisplayData d, {bool manual = false}) {
    final target = d.followTargetKey;
    if (target == null) return;
    final mode =
        d.followEffectiveMode ??
        (d.isCatchUpReminder
            ? _topicScope.followConfig.effectiveCatchUpHeroMode
            : _topicScope.followConfig.effectiveHeroMode);
    if (manual && mode != TopicFollowHeroMode.takeover) return;
    _ackedThisVisitKeys.add('$target|${d.followUpdateFingerprint}');
    try {
      if (d.isCatchUpReminder) {
        _followStore.recordCatchUpReminderInteraction(
          targetKey: target,
          fingerprint: d.followUpdateFingerprint ?? '',
          nowMs: DateTime.now().millisecondsSinceEpoch,
          periodDays: _topicScope.followConfig.catchUpReminderPeriodDays,
        );
      } else {
        _followStore.recordHeroReminderInteraction(
          targetKey: target,
          fingerprint: d.followUpdateFingerprint ?? '',
          nowMs: DateTime.now().millisecondsSinceEpoch,
        );
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        if (mode == TopicFollowHeroMode.takeover) {
          _heroTakeoverConsumedThisVisit = true;
        }
      });
    }
  }

  List<HeroDisplayData> _resolveHeroList() {
    final list = _CoreReadingRegionState.resolveHeroList(
      heroSource: config.heroSource,
      lastHistory: lastHistory,
      recentHistories: recentHistories,
      allFavorites: allFavorites,
      favoriteGroups: favoriteGroups,
      count: config.heroCarouselCount,
      favoriteGroup: config.heroFavoriteGroup,
      randomSeed: _randomSeed,
      config: config,
      allHistories: widget.allHistories,
      allLocals: widget.allLocals,
      readingSeconds: widget.readingSeconds,
      recentShownCounts: config.heroSource.isRandom ? _shownCounts() : const {},
      topicSnapshot: widget.topicSnapshot,
      metaByKey: widget.metaByKey,
      topicScope: _topicScope,
      tagTranslationOverrides: _tagDictionary,
    );
    _maybeScheduleRecord(list);
    final snapshot = widget.topicSnapshot;
    final scope = _topicScope;
    final heroMode = scope.followConfig.effectiveHeroMode;
    final catchUpMode = scope.followConfig.effectiveCatchUpHeroMode;
    bool channel(TopicFollowHeroMode m) =>
        m == TopicFollowHeroMode.takeover || m == TopicFollowHeroMode.integrate;
    final hasIntegrate =
        heroMode == TopicFollowHeroMode.integrate ||
        catchUpMode == TopicFollowHeroMode.integrate ||
        scope.followConfig.workRulesByKey.values.any(
          (r) =>
              r.updateHeroMode == TopicFollowHeroMode.integrate ||
              r.catchUpHeroMode == TopicFollowHeroMode.integrate,
        );
    if (snapshot == null ||
        (!channel(heroMode) &&
            !channel(catchUpMode) &&
            !hasAnyHeroChannelWorkOverride(scope.followConfig)) ||
        (_heroTakeoverConsumedThisVisit && !hasIntegrate) ||
        !scope.followConfig.hasAnyFollowTargets) {
      return list;
    }
    try {
      final takeover =
          buildFollowHeroTakeoverItems(
                snapshot: snapshot,
                scope: scope,
                unseenEvents: _followStore.listEvents(limit: 100),
                workSnapshots: _followStore.getAllSnapshots(),
                readEpisodesByWorkKey: _readEpisodes(),
                allHistories: [
                  if (lastHistory != null) lastHistory!,
                  ...recentHistories,
                  ...widget.allHistories,
                ],
                allFavorites: allFavorites,
                tagDictionary: _tagDictionary,
                reminderStore: _followStore,
                exemptShownKeys: _shownReminderKeys,
                ackedThisVisitKeys: _ackedThisVisitKeys,
                visitSeed: _visitRandomSeed,
              )
              .where(
                (d) =>
                    !_heroTakeoverConsumedThisVisit ||
                    (d.followEffectiveMode ?? heroMode) !=
                        TopicFollowHeroMode.takeover,
              )
              .toList();
      if (takeover.isEmpty) return list;
      final seen = <String>{};
      final merged = <HeroDisplayData>[
        for (final d in [...takeover, ...list])
          if (seen.add('${d.sourceKey}@${d.id}')) d,
      ];
      final cap = math.max(config.heroCarouselCount, takeover.length);
      return merged.take(cap < 1 ? takeover.length : cap).toList();
    } catch (_) {
      return list;
    }
  }

  static HeroDisplayData _fromHistory(History h) {
    final chapterText = h.subtitle.isNotEmpty
        ? h.subtitle
        : (h.ep > 0 ? 'Chapter ${h.ep}' : null);
    final pageText = (h.page > 0)
        ? (h.maxPage != null && h.maxPage! > 0
              ? "Read @p%".tlParams({
                  "p": ((h.page / h.maxPage!) * 100).toInt().clamp(0, 100),
                })
              : 'Page ${h.page}')
        : null;
    return HeroDisplayData(
      id: h.id,
      sourceKey: h.sourceKey,
      title: h.title,
      cover: h.cover,
      chapterText: chapterText,
      progressText: pageText,
      hasProgress: (h.ep > 0 || h.page > 0 || h.subtitle.isNotEmpty),
      ep: h.ep,
      page: h.page,
      historyItem: h,
    );
  }

  static HeroDisplayData _fromFavorite(
    FavoriteItem fav, {
    required History? lastHistory,
    required List<History> recentHistories,
    String? groupName,
  }) {
    final matching =
        (lastHistory != null &&
            lastHistory.id == fav.id &&
            lastHistory.type == fav.type)
        ? lastHistory
        : recentHistories
              .where((h) => h.id == fav.id && h.type == fav.type)
              .firstOrNull;
    if (matching == null) {
      return HeroDisplayData(
        id: fav.id,
        sourceKey: fav.sourceKey,
        title: fav.name,
        cover: fav.coverPath,
        hasProgress: false,
        favoriteItem: fav,
        groupName: groupName,
        author: fav.author.trim().isEmpty ? null : fav.author.trim(),
        tags: _cleanHeroTags(fav.tags),
      );
    }
    final base = _fromHistory(matching);
    return HeroDisplayData(
      id: fav.id,
      sourceKey: fav.sourceKey,
      title: fav.name,
      cover: fav.coverPath,
      chapterText: base.chapterText,
      progressText: base.progressText,
      hasProgress: base.hasProgress,
      ep: base.ep,
      page: base.page,
      historyItem: matching,
      favoriteItem: fav,
      groupName: groupName,
      author: fav.author.trim().isEmpty ? null : fav.author.trim(),
      tags: _cleanHeroTags(fav.tags),
    );
  }

  static HeroDisplayData _fromLocal(
    LocalComic local, {
    History? matchingHistory,
  }) {
    final base = matchingHistory == null ? null : _fromHistory(matchingHistory);
    return HeroDisplayData(
      id: local.id,
      sourceKey: local.sourceKey,
      title: local.title,
      cover: local.cover,
      chapterText: base?.chapterText,
      progressText: base?.progressText,
      hasProgress: base?.hasProgress ?? false,
      ep: base?.ep ?? 0,
      page: base?.page ?? 0,
      historyItem: matchingHistory,
      localItem: local,
    );
  }

  static List<String> _cleanHeroTags(Iterable<String> raw) {
    final seen = <String>{};
    return [
      for (final t in raw)
        if (t.trim().isNotEmpty && seen.add(t.trim())) t.trim(),
    ].take(6).toList();
  }

  static HeroDisplayData _withMeta(
    HeroDisplayData data,
    Map<String, ComicMetaRecord> metaByKey,
  ) {
    final meta = metaByKey['${data.sourceKey}@${data.id}'];
    if (meta == null) return data;
    final metaTags = _cleanHeroTags(
      extractMetaTagsForDimension(meta, dimension: 'genre'),
    );
    String? clean(String? v) =>
        (v == null || v.trim().isEmpty) ? null : v.trim();
    return HeroDisplayData(
      id: data.id,
      sourceKey: data.sourceKey,
      title:
          isPlaceholderComicTitle(
                data.title,
                comicId: data.id,
                sourceKey: data.sourceKey,
              ) &&
              !isPlaceholderComicTitle(
                meta.title,
                comicId: data.id,
                sourceKey: data.sourceKey,
              )
          ? meta.title!.trim()
          : data.title,
      cover: data.cover,
      chapterText: data.chapterText,
      progressText: data.progressText,
      hasProgress: data.hasProgress,
      ep: data.ep,
      page: data.page,
      historyItem: data.historyItem,
      favoriteItem: data.favoriteItem,
      groupName: data.groupName,
      localItem: data.localItem,
      author: clean(meta.author) ?? data.author,
      tags: metaTags.isNotEmpty ? metaTags : data.tags,
      description: clean(meta.description) ?? data.description,
      topicAlbumId: data.topicAlbumId,
      topicTitle: data.topicTitle,
      topicWorkCount: data.topicWorkCount,
      topicStatsSummary: data.topicStatsSummary,
      topicPreviewCovers: data.topicPreviewCovers,
      topicSliceWeights: data.topicSliceWeights,
      followBadgeText: data.followBadgeText,
      followChangeLines: data.followChangeLines,
      followNewChapters: data.followNewChapters,
      followTargetKey: data.followTargetKey,
      followUpdateFingerprint: data.followUpdateFingerprint,
    );
  }

  @visibleForTesting
  static List<HeroDisplayData> resolveHeroList({
    required LauncherHeroSource heroSource,
    required History? lastHistory,
    required List<History> recentHistories,
    required List<FavoriteItem> allFavorites,
    Map<String, List<FavoriteItem>> favoriteGroups = const {},
    int? count,
    int? randomSeed,
    String? favoriteGroup,
    LauncherHomeConfig? config,
    List<History> allHistories = const [],
    List<LocalComic> allLocals = const [],
    Map<String, int> readingSeconds = const {},
    Map<String, int> recentShownCounts = const {},
    DateTime? now,
    TopicSnapshot? topicSnapshot,
    Map<String, ComicMetaRecord> metaByKey = const {},
    TopicScopeConfig? topicScope,
    Map<String, String>? tagTranslationOverrides,
  }) {
    final effectiveConfig =
        config ??
        LauncherHomeConfig(
          heroSource: heroSource,
          heroFavoriteGroup: favoriteGroup,
        );
    final effectiveCount = count ?? effectiveConfig.heroCarouselCount;
    // Full history index for signal merging; falls back to
    // the recent window when the full pool was not loaded.
    final historyPool = allHistories.isNotEmpty
        ? allHistories
        : [?lastHistory, ...recentHistories];
    final historyByKey = <String, History>{
      for (final h in historyPool) '${h.sourceKey}@${h.id}': h,
    };
    HeroDisplayData fav(FavoriteItem f, [String? g]) => _fromFavorite(
      f,
      lastHistory: lastHistory,
      recentHistories: historyPool,
      groupName: g,
    );
    // Pool honoring selected group; unknown/empty group stays empty
    // (never silently widened to all favorites or last-read).
    List<(FavoriteItem, String?)> pool() {
      if (favoriteGroup != null) {
        return [
          for (final f
              in favoriteGroups[favoriteGroup] ?? const <FavoriteItem>[])
            (f, favoriteGroup),
        ];
      }
      final groupOf = <String, String>{};
      for (final e in favoriteGroups.entries) {
        for (final f in e.value) {
          groupOf.putIfAbsent('${f.type.value}@${f.id}', () => e.key);
        }
      }
      final seen = <String>{};
      final out = <(FavoriteItem, String?)>[];
      for (final f in allFavorites) {
        if (seen.add('${f.type.value}@${f.id}')) {
          out.add((f, groupOf['${f.type.value}@${f.id}']));
        }
      }
      return out;
    }

    List<HeroDisplayData> take(List<(FavoriteItem, String?)> items) {
      final limited = effectiveCount <= 0
          ? items
          : items.take(effectiveCount).toList();
      return [for (final (f, g) in limited) fav(f, g)];
    }

    // Weighted-random batch over the merged multi-source
    // pool. Same comic in several pools merges signals
    // (group, progress, latest read time, history item)
    // instead of the first pool masking the rest.
    List<HeroDisplayData> weightedRandom() {
      final merged = <String, _MergedHeroCandidate>{};
      void add(HeroDisplayData data, {DateTime? lastReadAt}) {
        final key = '${data.sourceKey}@${data.id}';
        final existing = merged[key];
        if (existing == null) {
          merged[key] = _MergedHeroCandidate(data, lastReadAt: lastReadAt);
        } else {
          existing.merge(data, lastReadAt: lastReadAt);
        }
      }

      final includeFavorites =
          heroSource == LauncherHeroSource.randomFavorites ||
          (heroSource == LauncherHeroSource.randomMixed &&
              effectiveConfig.heroRandomIncludeFavorites);
      final includeHistory =
          heroSource == LauncherHeroSource.randomHistory ||
          (heroSource == LauncherHeroSource.randomMixed &&
              effectiveConfig.heroRandomIncludeHistory);
      final includeLocal =
          heroSource == LauncherHeroSource.randomLocal ||
          (heroSource == LauncherHeroSource.randomMixed &&
              effectiveConfig.heroRandomIncludeLocal);

      if (includeFavorites) {
        // Legacy single-group field never narrows the random
        // pool here; selectWeightedBatch applies the
        // multi-group scope (with legacy fallback below).
        final items = _allFavoritePool(allFavorites, favoriteGroups);
        for (final (f, g) in items) {
          final data = fav(f, g);
          add(data, lastReadAt: data.historyItem?.time);
        }
      }
      if (includeHistory) {
        for (final h in historyPool) {
          // History-only candidates keep groupName null so
          // the favorite-group scope never filters them.
          add(_fromHistory(h), lastReadAt: h.time);
        }
      }
      if (includeLocal) {
        for (final local in allLocals) {
          if (local.id.isEmpty || local.cover.isEmpty) continue;
          final matching =
              historyByKey['${local.sourceKey}@${local.id}'] ??
              historyByKey['local@${local.id}'];
          add(
            _fromLocal(local, matchingHistory: matching),
            lastReadAt: matching?.time,
          );
        }
      }
      if (merged.isEmpty) return const [];

      // Legacy single-group field as scope when the new
      // multi-group scope is unset (randomFavorites only).
      var selectConfig = effectiveConfig;
      if (heroSource == LauncherHeroSource.randomFavorites &&
          selectConfig.heroRandomFavoriteGroups.isEmpty &&
          favoriteGroup != null) {
        selectConfig = selectConfig.copyWith(
          heroRandomFavoriteGroups: [favoriteGroup],
        );
      }
      final seed =
          randomSeed ?? (DateTime.now().millisecondsSinceEpoch & 0x7fffffff);
      final picked = selectWeightedBatch<HeroDisplayData>(
        [
          for (final e in merged.entries)
            HeroRandomCandidate<HeroDisplayData>(
              key: e.key,
              sourceKey: e.value.data.sourceKey,
              groupName: e.value.data.groupName,
              hasProgress: e.value.hasProgress,
              lastReadAt: e.value.lastReadAt,
              totalReadSeconds: readingSeconds[e.key] ?? 0,
              recentShownCount: recentShownCounts[e.key] ?? 0,
              payload: e.value.data,
            ),
        ],
        config: selectConfig,
        count: effectiveCount,
        seed: seed,
        now: now,
      );
      return [for (final c in picked) c.payload];
    }

    // Topic-random (Stage 7B-3B): pick one album (locked id
    // or seeded), map its works, weighted-batch within it.
    List<HeroDisplayData> topicRandom() {
      final snapshot = topicSnapshot;
      if (snapshot == null) return const [];
      final allAlbums = [
        ...snapshot.customAlbums,
        ...snapshot.autoAlbums,
        ...snapshot.smartAlbums,
      ].where((a) => a.works.isNotEmpty).toList();
      if (allAlbums.isEmpty) return const [];
      final seed =
          randomSeed ?? (DateTime.now().millisecondsSinceEpoch & 0x7fffffff);
      final lockedId = effectiveConfig.heroRandomTopicId;
      final album =
          allAlbums.where((a) => a.id == lockedId).firstOrNull ??
          allAlbums[math.Random(seed).nextInt(allAlbums.length)];
      final scope0 = topicScope ?? const TopicScopeConfig();
      final previewCovers =
          topicAlbumPreviewCovers([album], max: 6)[album.id] ?? const [];
      final sliceWeights = computeTopicCoverSliceWeights(
        album,
        previewCovers,
        enabled: scope0.hubWeightedCoverSlices,
      );
      // Favorite lookup for primary-member preference.
      final favByKey = <String, FavoriteItem>{
        for (final f in allFavorites) '${f.sourceKey}@${f.id}': f,
      };
      final candidates = <HeroRandomCandidate<HeroDisplayData>>[];
      for (final work in album.works) {
        // Primary member: a favorited member if any, else first.
        var primaryKey = work.memberKeys.isEmpty
            ? work.workKey
            : work.memberKeys.first;
        for (final k in work.memberKeys) {
          if (favByKey.containsKey(k)) {
            primaryKey = k;
            break;
          }
        }
        final sep = primaryKey.indexOf('@');
        if (sep <= 0 || sep >= primaryKey.length - 1) continue;
        final sourceKey = primaryKey.substring(0, sep);
        final comicId = primaryKey.substring(sep + 1);
        final history =
            historyByKey[primaryKey] ??
            work.memberKeys
                .map((k) => historyByKey[k])
                .whereType<History>()
                .firstOrNull;
        final favItem = favByKey[primaryKey];
        final base = history == null ? null : _fromHistory(history);
        final scope = topicScope ?? const TopicScopeConfig();
        final dict =
            tagTranslationOverrides ?? _resolvedLauncherBuiltInTagDictionary();
        final topicTitle = localizedTopicAlbumTitle(
          album,
          translateTag: scope.showTranslatedTags,
          tagDictionary: dict,
        );
        final subtitle = formatTopicAlbumSubtitle(
          album,
          translateTag: scope.showTranslatedTags,
          tagDictionary: dict,
        );
        final stats = formatTopicAlbumStats(album);
        final topTag = subtitle.split(' · ').firstOrNull ?? '';
        final topicStatsSummary = topTag.isEmpty || stats.contains(topTag)
            ? stats
            : '$stats · $topTag';
        final data = HeroDisplayData(
          id: comicId,
          sourceKey: sourceKey,
          title: (work.title != null && work.title!.isNotEmpty)
              ? work.title!
              : (favItem?.name ?? history?.title ?? comicId),
          cover: (work.cover != null && work.cover!.isNotEmpty)
              ? work.cover!
              : (favItem?.coverPath ?? history?.cover ?? ''),
          chapterText: base?.chapterText,
          progressText: base?.progressText,
          hasProgress: work.hasProgress || (base?.hasProgress ?? false),
          ep: base?.ep ?? 0,
          page: base?.page ?? 0,
          historyItem: history,
          favoriteItem: favItem,
          groupName: topicTitle,
          topicAlbumId: album.id,
          topicTitle: topicTitle,
          topicWorkCount: album.workCount,
          topicStatsSummary: topicStatsSummary,
          topicPreviewCovers: previewCovers,
          topicSliceWeights: sliceWeights,
          author: (work.author != null && work.author!.trim().isNotEmpty)
              ? work.author!.trim()
              : (favItem != null && favItem.author.trim().isNotEmpty
                    ? favItem.author.trim()
                    : null),
          tags: work.canonicalTags.isNotEmpty
              ? _cleanHeroTags(work.canonicalTags)
              : (favItem == null ? const [] : _cleanHeroTags(favItem.tags)),
        );
        candidates.add(
          HeroRandomCandidate<HeroDisplayData>(
            key: primaryKey,
            sourceKey: sourceKey,
            // Album title is display-only here; the favorite-
            // group scope must not filter topic works out.
            groupName: null,
            hasProgress: data.hasProgress,
            lastReadAt: work.lastReadAtMs == null
                ? history?.time
                : DateTime.fromMillisecondsSinceEpoch(work.lastReadAtMs!),
            totalReadSeconds: work.totalReadSeconds != 0
                ? work.totalReadSeconds
                : (readingSeconds[primaryKey] ?? 0),
            recentShownCount: recentShownCounts[primaryKey] ?? 0,
            payload: data,
          ),
        );
      }
      if (candidates.isEmpty) return const [];
      final picked = selectWeightedBatch<HeroDisplayData>(
        candidates,
        config: effectiveConfig,
        count: effectiveCount,
        seed: seed,
        now: now,
      );
      return [for (final c in picked) c.payload];
    }

    final resolved = switch (heroSource) {
      LauncherHeroSource.lastRead =>
        lastHistory == null
            ? const <HeroDisplayData>[]
            : [_fromHistory(lastHistory)],
      LauncherHeroSource.favoriteRecommend => () {
        final items = pool()..sort((a, b) => b.$1.time.compareTo(a.$1.time));
        return items.isEmpty
            ? const <HeroDisplayData>[]
            : [fav(items.first.$1, items.first.$2)];
      }(),
      LauncherHeroSource.recentFavoriteGroups => () {
        final items = pool()..sort((a, b) => b.$1.time.compareTo(a.$1.time));
        return take(items);
      }(),
      LauncherHeroSource.randomFavorites ||
      LauncherHeroSource.randomHistory ||
      LauncherHeroSource.randomLocal ||
      LauncherHeroSource.randomMixed => weightedRandom(),
      LauncherHeroSource.randomTopic => topicRandom(),
    };
    if (metaByKey.isEmpty) return resolved;
    return [for (final d in resolved) _withMeta(d, metaByKey)];
  }

  /// All favorites with their folder name, ignoring the
  /// legacy single-group selection.
  static List<(FavoriteItem, String?)> _allFavoritePool(
    List<FavoriteItem> allFavorites,
    Map<String, List<FavoriteItem>> favoriteGroups,
  ) {
    final groupOf = <String, String>{};
    for (final e in favoriteGroups.entries) {
      for (final f in e.value) {
        groupOf.putIfAbsent('${f.type.value}@${f.id}', () => e.key);
      }
    }
    final seen = <String>{};
    return [
      for (final f in allFavorites)
        if (seen.add('${f.type.value}@${f.id}'))
          (f, groupOf['${f.type.value}@${f.id}']),
    ];
  }

  /// Recent Reading shelf contents. [recentHistories] excludes the
  /// last-read comic (it is the hero in lastRead mode); when the
  /// hero shows favorites/carousel (or is hidden) the last-read
  /// comic must reappear here, first, instead of vanishing.
  @visibleForTesting
  static List<History> recentReadingItems({
    required LauncherHeroSource heroSource,
    required bool showHeroCard,
    required History? lastHistory,
    required List<History> recentHistories,
    required int count,
  }) {
    final heroShowsLastRead =
        showHeroCard && heroSource == LauncherHeroSource.lastRead;
    final items = <History>[
      if (!heroShowsLastRead && lastHistory != null) lastHistory,
      ...recentHistories.where(
        (h) =>
            lastHistory == null ||
            h.id != lastHistory.id ||
            h.type != lastHistory.type,
      ),
    ];
    return items.take(count < 1 ? 1 : count).toList();
  }

  @visibleForTesting
  static HeroDisplayData? resolveHeroData({
    required LauncherHeroSource heroSource,
    required History? lastHistory,
    required List<History> recentHistories,
    required List<FavoriteItem> allFavorites,
  }) {
    final list = resolveHeroList(
      heroSource: heroSource,
      lastHistory: lastHistory,
      recentHistories: recentHistories,
      allFavorites: allFavorites,
    );
    return list.isEmpty ? null : list.first;
  }

  Future<void> _openTopicHub([
    String? albumId,
    bool initialOpenFollowCenter = false,
    bool initialPrioritizeFollowUpdates = false,
    int initialFollowTab = 0,
  ]) async {
    await _openSecondaryPage(
      context,
      TopicHubPage(
        initialAlbumId: albumId,
        initialOpenFollowCenter: initialOpenFollowCenter,
        initialPrioritizeFollowUpdates: initialPrioritizeFollowUpdates,
        initialFollowTab: initialFollowTab,
        repository: widget.topicRepository,
        // Only inject the snapshot with an injected repository;
        // production loads a fresh bundle (and parent groups).
        initialSnapshot: widget.topicRepository != null
            ? widget.topicSnapshot
            : null,
        followUpdateStore: widget.followUpdateStore,
        followUpdateScheduler: widget.followUpdateScheduler,
        readEpisodesLoader: widget.readEpisodesLoader,
        tagTranslationOverrides: widget.tagTranslationOverrides,
      ),
    );
    widget.onTopicsChanged?.call();
  }

  static int _topicsShelfCoverLimit(TopicsShelfStyle style) => switch (style) {
    TopicsShelfStyle.compactGrid => 3,
    TopicsShelfStyle.compactStrip => 3,
    TopicsShelfStyle.classic => 2,
    TopicsShelfStyle.slanted => 3,
    TopicsShelfStyle.verticalSlice => 4,
    TopicsShelfStyle.immersive => 5,
  };

  Widget _topicsShelfVisualCard(
    BuildContext context,
    TopicAlbum album,
    List<({String cover, String memberKey})> covers,
    double height,
  ) {
    final style = config.topicsShelfStyle;
    final title = _albumTitle(album);
    final subtitle = formatTopicAlbumSubtitle(
      album,
      translateTag: _topicScope.showTranslatedTags,
      tagDictionary: _tagDictionary,
    );
    Widget thumb(int i, double decodeWidth) => TopicCoverThumb(
      cover: covers[i].cover,
      memberKey: covers[i].memberKey,
      decodeWidth: decodeWidth,
    );
    final placeholder = Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Icon(topicKindIcon(album.kind), size: 36),
    );
    Widget body;
    if (covers.isEmpty) {
      body = placeholder;
    } else if (covers.length == 1) {
      body = TopicEditorialSingleCover(
        height: height,
        cover: thumb(0, height * 0.82),
        title: title,
        subtitle: subtitle,
      );
      return ClipRRect(borderRadius: BorderRadius.circular(12), child: body);
    } else {
      body = switch (style) {
        TopicsShelfStyle.slanted => MagazineSlantedCoverStrip(
          height: height,
          itemCount: covers.length,
          emptyPlaceholder: placeholder,
          sliceWeights: computeTopicCoverSliceWeights(
            album,
            covers,
            enabled: _topicScope.hubWeightedCoverSlices,
          ),
          itemBuilder: (_, i, w) => thumb(i, w),
        ),
        TopicsShelfStyle.verticalSlice => TopicVerticalSliceStrip(
          height: height,
          itemCount: covers.length,
          emptyPlaceholder: placeholder,
          sliceWeights: computeTopicCoverSliceWeights(
            album,
            covers,
            enabled: _topicScope.hubWeightedCoverSlices,
          ),
          itemBuilder: (_, i, w) => thumb(i, w),
        ),
        _ => TopicAsymmetricMosaic(
          height: height,
          itemCount: covers.length,
          emptyPlaceholder: placeholder,
          itemBuilder: (_, i, w) => thumb(i, w),
        ),
      };
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        fit: StackFit.expand,
        children: [
          body,
          TopicGradientTitleOverlay(title: title, subtitle: subtitle),
          if (album.isPinned)
            const Positioned(
              top: 8,
              left: 8,
              child: Icon(Icons.push_pin, size: 16, color: Colors.white),
            ),
        ],
      ),
    );
  }

  Widget _compactShelfCard(
    BuildContext context,
    TopicAlbum album,
    List<({String cover, String memberKey})> covers, {
    required double coverHeight,
    bool expandCover = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final followBadge = _followBadgeCountsCache.perAlbum[album.id];
    Widget thumb(int i, double w) => TopicCoverThumb(
      cover: covers[i].cover,
      memberKey: covers[i].memberKey,
      decodeWidth: w,
    );
    final placeholder = Container(
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(topicKindIcon(album.kind), size: 32),
    );
    Widget coverArea;
    if (covers.isEmpty) {
      coverArea = placeholder;
    } else if (covers.length == 1) {
      coverArea = SizedBox.expand(child: thumb(0, 320));
    } else {
      coverArea = MagazineSlantedCoverStrip(
        height: coverHeight,
        itemCount: covers.length.clamp(0, 3),
        emptyPlaceholder: placeholder,
        sliceWeights: computeTopicCoverSliceWeights(
          album,
          covers.take(3).toList(),
          enabled: _topicScope.hubWeightedCoverSlices,
        ),
        itemBuilder: (_, i, w) => thumb(i, w),
      );
    }
    final coverStack = Stack(
      fit: StackFit.expand,
      children: [
        coverArea,
        if (album.isPinned)
          Positioned(
            top: 6,
            left: 6,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Icon(Icons.push_pin, size: 13, color: Colors.white),
            ),
          ),
      ],
    );
    final stats = topicAlbumStatLines(album).take(2).join(' · ');
    return Stack(
      children: [
        Positioned.fill(
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: scheme.surfaceContainer,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: ValueKey('topics_shelf_${album.id}'),
                onTap: () => _openTopicHub(album.id),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (expandCover)
                      Expanded(child: coverStack)
                    else
                      SizedBox(height: coverHeight, child: coverStack),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(9, 7, 9, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _albumTitle(album),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (stats.isNotEmpty)
                            Text(
                              stats,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (followBadge != null && followBadge > 0)
          Positioned(
            top: 4,
            right: 4,
            child: Badge(
              key: ValueKey('topics_shelf_follow_badge_${album.id}'),
              label: Text('$followBadge'),
            ),
          ),
      ],
    );
  }

  Widget _topicsShelf(BuildContext context, List<HeroDisplayData> heroList) {
    final snapshot = widget.topicSnapshot;
    final albums = <TopicAlbum>[
      if (snapshot != null) ...[
        ...snapshot.customAlbums,
        ...snapshot.autoAlbums,
        ...snapshot.smartAlbums,
      ],
    ];
    final scope = _topicScope;
    final seed = _effectiveTopicShelfSeed;
    final heroCovers = <String>{
      for (final d in heroList)
        if (d.cover.trim().isNotEmpty) d.cover.trim(),
    };
    final scopeSig =
        '${identityHashCode(snapshot)}|${scope.pinnedTopicIds.join(',')}'
        '|${scope.pinnedSourceKeys.join(',')}'
        '|${scope.pinnedCoverByAlbumId.entries.map((e) => '${e.key}=${e.value}').join(',')}'
        '|${(heroCovers.toList()..sort()).join(',')}'
        '|${scope.previewPriority.name}'
        '|${scope.deduplicateTopicCovers}'
        '|${scope.showTranslatedTags}'
        '|${resolveHomeShelfWeights(scope).signature}'
        '|${identityHashCode(widget.tagTranslationOverrides)}'
        '|${config.topicsShelfStyle.name}'
        '|${_topicsShelfCoverLimit(config.topicsShelfStyle)}';
    var plan = _topicShelfPlan;
    if (plan == null || plan.seed != seed || plan.scopeSig != scopeSig) {
      final selected = selectHomeShelfTopics(
        albums,
        scope: scope,
        seed: seed,
        limit: 10,
        weights: resolveHomeShelfWeights(scope),
      );
      plan = (
        seed: seed,
        scopeSig: scopeSig,
        albumIds: [for (final a in selected) a.id],
        previews: topicAlbumPreviewCovers(
          selected,
          max: _topicsShelfCoverLimit(config.topicsShelfStyle),
          reservedCovers: heroCovers,
          seed: seed,
          pinnedCoverByAlbumId: scope.pinnedCoverByAlbumId,
          preferredSourceKeys: scope.pinnedSourceKeys.toSet(),
          priority: scope.previewPriority,
          dedupMode: scope.deduplicateTopicCovers
              ? TopicCoverDedupMode.distinctPrimary
              : TopicCoverDedupMode.none,
        ),
      );
      _topicShelfPlan = plan;
    }
    final byId = {for (final a in albums) a.id: a};
    final shown = [
      for (final id in plan.albumIds)
        if (byId[id] != null) byId[id]!,
    ];
    final previewMap = plan.previews;
    if (shown.isEmpty) {
      return InkWell(
        key: const ValueKey('topics_shelf_empty'),
        borderRadius: BorderRadius.circular(12),
        onTap: () => _openTopicHub(),
        child: _EmptyShelf(label: 'No topics yet'.tl),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final scaler = MediaQuery.textScalerOf(context).scale(1.0);
    final style = config.topicsShelfStyle;
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth;
        if (style == TopicsShelfStyle.compactGrid) {
          final cols = available < 260
              ? 1
              : available < 680
              ? 2
              : available < 1040
              ? 3
              : 4;
          final capped = shown.take(cols * 2).toList();
          final cardW = (available - (cols - 1) * 8) / cols;
          final coverH = (cardW * 10 / 16).clamp(78.0, 112.0);
          final footerH = 15.0 + 42.0 * scaler;
          final rows = <Widget>[];
          for (var r = 0; r < capped.length; r += cols) {
            final rowAlbums = capped.skip(r).take(cols).toList();
            rows.add(
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < cols; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: i < rowAlbums.length
                          ? SizedBox(
                              height: coverH + footerH,
                              child: _compactShelfCard(
                                context,
                                rowAlbums[i],
                                previewMap[rowAlbums[i].id] ?? const [],
                                coverHeight: coverH,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            );
            if (r + cols < capped.length) rows.add(const SizedBox(height: 8));
          }
          return Container(
            key: const ValueKey('topics_shelf_list'),
            child: Column(
              key: const ValueKey('topics_shelf_compact_grid'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: rows,
            ),
          );
        }
        if (style == TopicsShelfStyle.compactStrip) {
          final cardWidth = (available * 0.44).clamp(142.0, 196.0);
          final shelfHeight = math.max(146.0, 96.0 + 48.0 * scaler);
          final totalWidth =
              shown.length * cardWidth + (shown.length - 1) * 8 + 12;
          return SizedBox(
            height: shelfHeight,
            child: Stack(
              children: [
                ScrollConfiguration(
                  behavior: ScrollConfiguration.of(context).copyWith(
                    dragDevices: const {
                      PointerDeviceKind.mouse,
                      PointerDeviceKind.trackpad,
                      PointerDeviceKind.touch,
                    },
                  ),
                  child: ListView.separated(
                    key: const ValueKey('topics_shelf_list'),
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(right: 12),
                    itemCount: shown.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final album = shown[index];
                      return SizedBox(
                        width: cardWidth,
                        child: _compactShelfCard(
                          context,
                          album,
                          previewMap[album.id] ?? const [],
                          coverHeight: shelfHeight - 49,
                          expandCover: true,
                        ),
                      );
                    },
                  ),
                ),
                if (totalWidth > available)
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    width: 28,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                            colors: [
                              scheme.surface.withValues(alpha: 0),
                              scheme.surface.withValues(alpha: 0.55),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        }
        final (cardWidth, shelfHeight) = switch (style) {
          TopicsShelfStyle.compactGrid => (0.0, 0.0),
          TopicsShelfStyle.compactStrip => (0.0, 0.0),
          TopicsShelfStyle.classic => (
            topicsShelfClassicCardWidth(available),
            math.max(118.0, 22.0 + 80.0 * scaler),
          ),
          TopicsShelfStyle.slanted => (
            (available * 0.72).clamp(268.0, 340.0),
            math.max(140.0, 100.0 + 40.0 * scaler),
          ),
          TopicsShelfStyle.verticalSlice => (
            (available * 0.62).clamp(220.0, 300.0),
            math.max(156.0, 112.0 + 44.0 * scaler),
          ),
          TopicsShelfStyle.immersive => (
            (available * 0.80).clamp(280.0, 460.0),
            math.max(180.0, 136.0 + 44.0 * scaler),
          ),
        };
        final totalWidth =
            shown.length * cardWidth + (shown.length - 1) * 8 + 12;
        final canScroll = totalWidth > available;
        return SizedBox(
          height: shelfHeight,
          child: Stack(
            children: [
              ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(
                  dragDevices: const {
                    PointerDeviceKind.mouse,
                    PointerDeviceKind.trackpad,
                    PointerDeviceKind.touch,
                  },
                ),
                child: ListView.separated(
                  key: const ValueKey('topics_shelf_list'),
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(right: 12),
                  itemCount: shown.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final album = shown[index];
                    final followBadge =
                        _followBadgeCountsCache.perAlbum[album.id];
                    return SizedBox(
                      width: cardWidth,
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: InkWell(
                              key: ValueKey('topics_shelf_${album.id}'),
                              borderRadius: BorderRadius.circular(12),
                              onTap: () => _openTopicHub(album.id),
                              child: style == TopicsShelfStyle.classic
                                  ? Container(
                                      padding: const EdgeInsets.all(7),
                                      decoration: BoxDecoration(
                                        color: scheme.surfaceContainer,
                                        borderRadius: BorderRadius.circular(12),
                                        border: Border.all(
                                          color: scheme.outlineVariant,
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          TopicAlbumCoverPreview(
                                            album: album,
                                            compact: true,
                                            coversOverride:
                                                previewMap[album.id],
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                Row(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    if (album.isPinned) ...[
                                                      const Icon(
                                                        Icons.push_pin,
                                                        size: 14,
                                                      ),
                                                      const SizedBox(width: 4),
                                                    ],
                                                    Expanded(
                                                      child: Text(
                                                        _albumTitle(album),
                                                        maxLines: 2,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          fontSize: 14,
                                                          height: 1.25,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                                const SizedBox(height: 4),
                                                for (final line
                                                    in topicAlbumStatLines(
                                                      album,
                                                    )) ...[
                                                  FittedBox(
                                                    fit: BoxFit.scaleDown,
                                                    alignment:
                                                        Alignment.centerLeft,
                                                    child: Text(
                                                      line,
                                                      softWrap: false,
                                                      maxLines: 1,
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        height: 1.25,
                                                        color: scheme
                                                            .onSurfaceVariant,
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(height: 2),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    )
                                  : _topicsShelfVisualCard(
                                      context,
                                      album,
                                      previewMap[album.id] ?? const [],
                                      shelfHeight,
                                    ),
                            ),
                          ),
                          if (followBadge != null && followBadge > 0)
                            Positioned(
                              top: 4,
                              right: 4,
                              child: Badge(
                                key: ValueKey(
                                  'topics_shelf_follow_badge_${album.id}',
                                ),
                                label: Text('$followBadge'),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              if (canScroll)
                Positioned(
                  right: 0,
                  top: 0,
                  bottom: 0,
                  width: 28,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          colors: [
                            scheme.surface.withValues(alpha: 0),
                            scheme.surface.withValues(alpha: 0.55),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    _followBadgeCountsCache = _followBadgeCounts();
    final heroList = config.showHeroCard
        ? _resolveHeroList()
        : const <HeroDisplayData>[];
    final historyItems = recentReadingItems(
      heroSource: config.heroSource,
      showHeroCard: config.showHeroCard,
      lastHistory: lastHistory,
      recentHistories: recentHistories,
      count: config.recentReadingCount,
    );
    final localItems = recentLocals.take(config.localComicsCount).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        // Panel viewport height for the large tier floor: the
        // measured constraint when finite, else the window
        // height (region sits in a scroll view in production).
        final viewportHeight = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : MediaQuery.sizeOf(context).height;
        final isModeC = availableWidth < 200;
        final isModeB = availableWidth >= 200 && availableWidth < 340;
        final isVerticalLayout = isModeB || isModeC;

        return _RegionCard(
          // Launcher home: no Core Reading / source titles in
          // any theme, so the cover gets the full space.
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. Top Hero Comic Card (Safely hidden if no comics or disabled)
              if (config.showHeroCard && heroList.isEmpty) ...[
                _EmptyShelf(
                  key: const ValueKey('core_reading_empty'),
                  label: switch (config.heroSource) {
                    LauncherHeroSource.lastRead ||
                    LauncherHeroSource.randomHistory => 'No history yet'.tl,
                    LauncherHeroSource.randomLocal => 'No local comics'.tl,
                    LauncherHeroSource.randomMixed => 'No comics yet'.tl,
                    LauncherHeroSource.randomTopic => 'No topics yet'.tl,
                    _ =>
                      config.heroFavoriteGroup != null
                          ? 'This favorite group is empty'.tl
                          : 'No favorites yet'.tl,
                  },
                ),
                SizedBox(height: isVerticalLayout ? 14 : 18),
              ],
              if (heroList.isNotEmpty) ...[
                _HeroCarousel(
                  items: heroList,
                  availableWidth: availableWidth,
                  viewportHeight: viewportHeight,
                  shallowDenoiseKeys: _shallowDenoiseKeys,
                  autoAdvance: config.heroCarouselAuto,
                  kenBurns: config.heroKenBurns,
                  kenBurnsStyle: config.heroKenBurnsStyle,
                  kenBurnsSpeed: config.heroKenBurnsSpeed,
                  kenBurnsBreathing: config.heroKenBurnsBreathing,
                  highResCover: config.heroHighResCover,
                  firstChapterImage: config.heroFirstChapterImage,
                  multiCover: config.heroMultiCover,
                  multiCoverCount: config.heroMultiCoverCount,
                  multiCoverRhythm: config.heroMultiCoverRhythm,
                  multiCoverLayout: config.heroMultiCoverLayout,
                  multiCoverBreathingIntensity:
                      config.heroMultiCoverBreathingIntensity,
                  multiCoverSideDim: config.heroMultiCoverSideDim,
                  metaPlacement: config.heroMetaPlacement,
                  singleCoverLayout: config.heroSingleCoverLayout,
                  heightTier: config.heroHeightTier,
                  showTopicActionCapsule: config.heroShowTopicActionCapsule,
                  topicCardStyle: config.heroTopicCardStyle,
                  metaShowAuthor: config.heroMetaShowAuthor,
                  metaShowTags: config.heroMetaShowTags,
                  metaShowDescription: config.heroMetaShowDescription,
                  intervalSec: config.heroCarouselIntervalSec,
                  syncToKenBurns: config.heroCarouselSyncToKenBurns,
                  onRefreshRandom: config.heroSource.isRandom
                      ? _shuffleRandom
                      : null,
                  onOpenRandomHistory: config.heroSource.isRandom
                      ? _openRandomHistory
                      : null,
                  followHeroMode: _topicScope.followConfig.effectiveHeroMode,
                  onFollowItemDisplayed: _recordFollowShown,
                  onManualNavigateFrom: (d) =>
                      _recordFollowInteraction(d, manual: true),
                  onCoverTap: (d) {
                    _recordFollowInteraction(d);
                    if (!d.isCatchUpReminder &&
                        d.followBadgeText != null &&
                        d.topicAlbumId == null) {
                      try {
                        _followStore.markWorkEventsSeen(d.sourceKey, d.id);
                      } catch (_) {}
                    }
                    if (d.topicAlbumId != null) {
                      _openTopicHub(
                        d.topicAlbumId,
                        false,
                        d.followBadgeText != null,
                      );
                    } else {
                      _openComicDetails(
                        context,
                        id: d.id,
                        sourceKey: d.sourceKey,
                        cover: d.cover,
                        title: d.title,
                      );
                    }
                  },
                  onReadTap: (d) {
                    _recordFollowInteraction(d);
                    if (!d.isCatchUpReminder && d.followBadgeText != null) {
                      try {
                        _followStore.markWorkEventsSeen(d.sourceKey, d.id);
                      } catch (_) {}
                    }
                    _openComicReader(context, d);
                  },
                ),
                SizedBox(height: isVerticalLayout ? 14 : 18),
              ],

              // Topics shelf entry row (Stage 7B-3B).
              if (config.showTopicsShelf) ...[
                Builder(
                  builder: (context) {
                    final unseen = _followBadgeCountsCache.unseen;
                    final catchUp = _followBadgeCountsCache.catchUp;
                    final staleItems = _followStaleItemsCache;
                    final singleUnseenEvent = _followSingleUnseenEventCache;
                    final badgeAllowed =
                        _topicScope.followConfig.homeBadgeIndicator;
                    final showEntry =
                        badgeAllowed &&
                        config.followEntryStyle !=
                            LauncherFollowEntryStyle.hidden &&
                        (config.followEntryPersistent ||
                            unseen > 0 ||
                            catchUp > 0 ||
                            staleItems.isNotEmpty);
                    final showBadge =
                        showEntry &&
                        config.followEntryStyle ==
                            LauncherFollowEntryStyle.badge;
                    final showBar =
                        showEntry &&
                        config.followEntryStyle == LauncherFollowEntryStyle.bar;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _SectionHeader(
                          title: 'Topics'.tl,
                          trailing: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (showBadge) ...[
                                  _buildTopicsFollowBadge(
                                    context,
                                    unseen: unseen,
                                    catchUp: catchUp,
                                    staleCount: staleItems.length,
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                IconButton(
                                  key: const ValueKey('topics_shelf_shuffle'),
                                  icon: const Icon(Icons.shuffle, size: 18),
                                  tooltip: 'Shuffle topics'.tl,
                                  visualDensity: VisualDensity.compact,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                    minWidth: 36,
                                    minHeight: 36,
                                  ),
                                  onPressed: _shuffleTopicShelf,
                                ),
                                _buildViewAllButton(
                                  context,
                                  () => _openTopicHub(),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (showBar) ...[
                          const SizedBox(height: 6),
                          _buildTopicsFollowBar(
                            context,
                            unseen: unseen,
                            catchUp: catchUp,
                            staleItems: staleItems,
                            singleUnseenEvent: singleUnseenEvent,
                          ),
                        ],
                      ],
                    );
                  },
                ),
                const SizedBox(height: 10),
                _topicsShelf(context, heroList),
                SizedBox(height: isVerticalLayout ? 14 : 18),
              ],

              // 2. Middle Recent Reading (Horizontal wide cards with chapter progress bar)
              _SectionHeader(
                title: 'Recent Reading'.tl,
                trailing: _buildViewAllButton(
                  context,
                  () => _openSecondaryPage(context, const HistoryPage()),
                ),
              ),
              const SizedBox(height: 10),
              if (historyItems.isNotEmpty)
                _RecentReadingShelf(
                  items: historyItems,
                  titleOverrides: {
                    for (final h in historyItems)
                      if (isPlaceholderComicTitle(
                            h.title,
                            comicId: h.id,
                            sourceKey: h.sourceKey,
                          ) &&
                          !isPlaceholderComicTitle(
                            widget.metaByKey['${h.sourceKey}@${h.id}']?.title,
                            comicId: h.id,
                            sourceKey: h.sourceKey,
                          ))
                        '${h.sourceKey}@${h.id}': widget
                            .metaByKey['${h.sourceKey}@${h.id}']!
                            .title!
                            .trim(),
                  },
                  scrollable: config.recentReadingScrollable,
                  topicLookup: _topicLookup(),
                  denoiseShallow: _topicScope.albumDenoiseShallowProgress,
                  shallowDenoiseKeys: _shallowDenoiseKeys,
                  topicTitleOf: _albumTitle,
                  onTopicTap: (albumId) => _openTopicHub(albumId),
                  onComicTap: (history) => _openComicDetails(
                    context,
                    id: history.id,
                    sourceKey: history.sourceKey,
                    cover: history.cover,
                    title:
                        isPlaceholderComicTitle(
                              history.title,
                              comicId: history.id,
                              sourceKey: history.sourceKey,
                            ) &&
                            !isPlaceholderComicTitle(
                              widget
                                  .metaByKey['${history.sourceKey}@${history.id}']
                                  ?.title,
                              comicId: history.id,
                              sourceKey: history.sourceKey,
                            )
                        ? widget
                              .metaByKey['${history.sourceKey}@${history.id}']!
                              .title!
                              .trim()
                        : history.title,
                    heroID:
                        'recent_${history.id}_${history.sourceKey}'.hashCode,
                  ),
                )
              else
                _EmptyShelf(label: 'No history yet'.tl),

              SizedBox(height: isVerticalLayout ? 14 : 18),

              // 3. Bottom Local Comics (Standard 3:4 vertical covers)
              _SectionHeader(
                title: 'Local Comics'.tl,
                trailing: _buildViewAllButton(
                  context,
                  () => _openSecondaryPage(context, const LocalComicsPage()),
                ),
              ),
              const SizedBox(height: 10),
              if (localItems.isNotEmpty)
                _LocalComicShelf(
                  items: localItems,
                  density: config.localComicsDensity,
                  onComicTap: (local) => _openComicDetails(
                    context,
                    id: local.id,
                    sourceKey: local.sourceKey,
                    cover: local.cover,
                    title: local.title,
                    heroID: 'local_${local.id}_${local.sourceKey}'.hashCode,
                  ),
                )
              else
                _EmptyShelf(label: 'No local comics'.tl),
            ],
          ),
        );
      },
    );
  }
}

/// Swipeable Core Reading hero carousel (recent favorite groups /
/// random favorites); single item renders as a plain hero card.
/// Auto-advance is opt-in (e-ink friendly default off).
class _HeroCarousel extends StatefulWidget {
  const _HeroCarousel({
    required this.items,
    required this.availableWidth,
    this.viewportHeight,
    this.shallowDenoiseKeys = const {},
    required this.autoAdvance,
    required this.intervalSec,
    this.syncToKenBurns = false,
    this.kenBurns = false,
    this.kenBurnsStyle = LauncherKenBurnsStyle.auto,
    this.kenBurnsSpeed = LauncherKenBurnsSpeed.standard,
    this.kenBurnsBreathing = true,
    this.highResCover = true,
    this.firstChapterImage = false,
    this.multiCover = false,
    this.multiCoverCount = 2,
    this.multiCoverRhythm = MultiCoverRhythmPreset.classic7b,
    this.multiCoverLayout = MultiCoverLayoutMode.leftAligned,
    this.multiCoverBreathingIntensity = MultiCoverBreathingIntensity.standard,
    this.multiCoverSideDim = MultiCoverSideDim.off,
    this.metaPlacement = HeroMetaPlacement.off,
    this.metaShowAuthor = true,
    this.metaShowTags = true,
    this.metaShowDescription = false,
    this.singleCoverLayout = HeroSingleCoverLayout.classicBanner,
    this.heightTier = HeroHeightTier.standard,
    this.showTopicActionCapsule = false,
    this.topicCardStyle = HeroTopicCardStyle.auto,
    this.onRefreshRandom,
    this.onOpenRandomHistory,
    this.followHeroMode = TopicFollowHeroMode.takeover,
    this.onManualNavigateFrom,
    this.onFollowItemDisplayed,
    required this.onCoverTap,
    required this.onReadTap,
  });
  final List<HeroDisplayData> items;
  final double availableWidth;
  final double? viewportHeight;
  final Set<String> shallowDenoiseKeys;
  final bool autoAdvance;
  final int intervalSec;

  /// Wait for the full Ken Burns sweep before switching
  /// (no interval timer; sweep completion drives advance).
  final bool syncToKenBurns;
  final bool kenBurns;
  final LauncherKenBurnsStyle kenBurnsStyle;
  final LauncherKenBurnsSpeed kenBurnsSpeed;
  final bool kenBurnsBreathing;
  final bool highResCover;
  final bool firstChapterImage;
  final bool multiCover;
  final int multiCoverCount;
  final MultiCoverRhythmPreset multiCoverRhythm;
  final MultiCoverLayoutMode multiCoverLayout;
  final MultiCoverBreathingIntensity multiCoverBreathingIntensity;
  final MultiCoverSideDim multiCoverSideDim;
  final HeroMetaPlacement metaPlacement;
  final bool metaShowAuthor;
  final bool metaShowTags;
  final bool metaShowDescription;
  final HeroSingleCoverLayout singleCoverLayout;
  final HeroHeightTier heightTier;
  final bool showTopicActionCapsule;
  final HeroTopicCardStyle topicCardStyle;
  final VoidCallback? onRefreshRandom;
  final VoidCallback? onOpenRandomHistory;
  final void Function(HeroDisplayData) onCoverTap;
  final void Function(HeroDisplayData) onReadTap;
  final TopicFollowHeroMode followHeroMode;
  final void Function(HeroDisplayData)? onManualNavigateFrom;
  final void Function(HeroDisplayData)? onFollowItemDisplayed;
  @override
  State<_HeroCarousel> createState() => _HeroCarouselState();
}

class _HeroCarouselState extends State<_HeroCarousel>
    with WidgetsBindingObserver {
  PageController _controller = PageController();
  late bool _effectiveMultiCover;
  Timer? _timer;
  int _index = 0;
  bool _resumed = true;
  bool _seekingReady = false;
  bool _pendingAdvance = false;
  bool _waitingAdvance = false;
  int _seekGen = 0;
  int? _programmaticPage;
  Timer? _readyRetryTimer;
  final _readyItems = <String>{};
  final _probingItems = <String, Future<bool>>{};
  bool? _tickerEnabled;
  // Two independent clocks, by timing mode:
  // - auto (syncToKenBurns): coverage-complete drives advance;
  //   no interval timer exists.
  // - manual: a FIXED interval clock has priority and fires
  //   exactly on schedule regardless of Ken Burns speed or
  //   whether coverage finished. Speed only moves the camera
  //   along its path (partial coverage at the tick is a real,
  //   quantified outcome, never faked complete); the tick
  //   starts a smooth handoff/advance from the current camera
  //   instead of resetting it.
  int _handoffSignal = 0;
  bool _handoffInProgress = false;
  // Parked at u=1 waiting for the next cover to become
  // ready: handoff flag (title = incoming cover, which is
  // the settled left tile at u=1) must NOT be cleared and
  // the controller must NOT wrap/replay old providers
  // until the seek hits and index/providers/phase reset
  // atomically. Clearing early was the title-lags-one-tile
  // misalignment (title items[0], screen [items[1], items[2]]).
  bool _parkedSeek = false;
  int _cycleResetSignal = 0;
  int _handoffGen = 0;
  Timer? _handoffWatchdog;
  DateTime? _nextTickAt;
  Duration? _pausedTickRemaining;

  int get _displayIndex => _handoffInProgress && widget.items.length > 1
      ? (_index + 1) % widget.items.length
      : _index;

  void _clearHandoff() {
    _handoffGen++;
    _handoffInProgress = false;
    _handoffWatchdog?.cancel();
    _handoffWatchdog = null;
  }

  void _resetCoverage() => _clearHandoff();

  /// Flag ownership: every handoff gets a generation and a
  /// watchdog. Manual nav / timing switch / advance clear it;
  /// if completion never arrives (cover never decoded, widget
  /// disabled mid-handoff) the watchdog forces an advance
  /// instead of the carousel stopping forever.
  Duration get _watchdogDuration {
    final tile = widget.multiCoverCount >= 3 ? 0.60 : 0.72;
    return widget.syncToKenBurns
        ? MultiCoverKenBurns.timelineDuration(
                widget.kenBurnsStyle,
                widget.kenBurnsSpeed,
                tile,
                fullScan: true,
              ) +
              MultiCoverKenBurns.coverageDuration(
                widget.kenBurnsStyle,
                widget.kenBurnsSpeed,
                fullScan: true,
              ) +
              const Duration(seconds: 5)
        : Duration(milliseconds: widget.intervalSec * 800 + 2000);
  }

  /// Same pause gates as the MultiCover controller _sync():
  /// enabled (parent-side), app foreground (_resumed mirrors
  /// resumed/inactive), and TickerMode. The watchdog must
  /// never advance the index while the phase is frozen by
  /// any of them.
  bool get _watchdogEligible =>
      _resumed && (!mounted || TickerMode.valuesOf(context).enabled);

  void _armHandoffWatchdog(int gen) {
    _handoffWatchdog?.cancel();
    _handoffWatchdog = Timer(_watchdogDuration, () {
      if (!mounted || gen != _handoffGen || !_handoffInProgress) return;
      if (_parkedSeek || !_watchdogEligible) {
        // Parked seek: keep title/phase parked, retry the
        // seek instead of clearing the flag into a
        // half-reverted state. Hidden: phase is frozen, so
        // re-arm and wait for visibility (resume also
        // re-arms a fresh window).
        _armHandoffWatchdog(gen);
        if (_parkedSeek && _watchdogEligible && !_seekingReady) {
          _seekReady(includeCurrent: false);
        }
        return;
      }
      _clearHandoff();
      _advance();
    });
  }

  void _beginHandoffFlag() {
    final gen = ++_handoffGen;
    _handoffInProgress = true;
    _armHandoffWatchdog(gen);
  }

  void _rearmWatchdogOnResume() {
    if (_handoffInProgress && _watchdogEligible) {
      _armHandoffWatchdog(_handoffGen);
    }
  }

  /// Multi-cover title switch at handoff start: point the
  /// title/read target at the incoming cover as the band
  /// begins its smooth left slide (7b tick semantics).
  /// The index itself advances when the handoff
  /// completes, clearing this flag.
  bool _onMultiCoverageComplete() {
    if (_holdCurrentForFollowTakeover) return false;
    if (!_effectiveMultiCover) return false;
    if (mounted) {
      setState(_beginHandoffFlag);
    } else {
      _beginHandoffFlag();
    }
    return true;
  }

  void _animateTo(
    int page, {
    bool preserveFixedClock = false,
    bool markReady = false,
    bool resetCycle = false,
  }) {
    if (!mounted) return;
    _resetCoverage();
    _parkedSeek = false;
    if (resetCycle) _cycleResetSignal++;
    if (_effectiveMultiCover && widget.items.length > 1) {
      // Handoff target was already rendered as an aux tile:
      // it is display-ready even if never probed as main.
      // Without this the next fixed tick mistook it for a
      // slow cover and stalled in a ready-seek.
      if (markReady) _readyItems.add(_itemKey(widget.items[page]));
      setState(() => _index = page);
      _notifyFollowDisplayed();
      // A fixed-clock advance must not re-anchor the periodic
      // timer (that would make the period interval+handoff);
      // only manual navigation / initial seek restart it.
      _startTimer(force: !preserveFixedClock);
      _preprobeNeighbors();
      return;
    }
    if (!_controller.hasClients) return;
    _programmaticPage = page;
    final isFallback = widget.multiCover && !_effectiveMultiCover;
    _controller.animateToPage(
      page,
      duration: isFallback
          ? const Duration(milliseconds: 1150)
          : const Duration(milliseconds: 350),
      curve: isFallback ? Curves.easeInOutCubic : Curves.easeOut,
    );
  }

  String _itemKey(HeroDisplayData d) =>
      '${d.sourceKey}@${d.id}|${d.followTargetKey ?? ''}|${d.cover}';

  ImageProvider _sized(ImageProvider provider) {
    return ResizeImage.resizeIfNeeded(
      CoreReadingKenBurns.decodeWidthFor(
        coreReadingHeroCoverSize(
          widget.availableWidth,
          tier: widget.heightTier,
          viewportHeight: widget.viewportHeight,
        ),
        MediaQuery.devicePixelRatioOf(context),
      ),
      null,
      provider,
    );
  }

  /// A comic is presentable only once its cover (or, failing
  /// that, its first-page image) has actually decoded with the
  /// exact spec the card renders. Blank/unloaded never animates.
  Future<bool> _probeItem(int i) {
    if (i < 0 || i >= widget.items.length) return Future.value(false);
    final item = widget.items[i];
    final key = _itemKey(item);
    if (_readyItems.contains(key)) return Future.value(true);
    return _probingItems.putIfAbsent(key, () async {
      try {
        final cover = item.imageProviderFor(highRes: widget.highResCover);
        if (cover != null && mounted) {
          try {
            await precacheImage(_sized(cover), context);
            _readyItems.add(key);
            return true;
          } catch (_) {
            // Fall through to first-page image below.
          }
        }
        if (widget.firstChapterImage) {
          final first = await item.firstChapterImage();
          if (first != null && mounted) {
            await precacheImage(_sized(first), context);
            _readyItems.add(key);
            return true;
          }
        }
        return false;
      } catch (_) {
        return false;
      } finally {
        _probingItems.remove(key);
      }
    });
  }

  /// First ready candidate wins (probed in small concurrent
  /// windows so a slow cover does not hide a ready next comic,
  /// without decoding the whole collection at once).
  Future<int?> _findReady(List<int> candidates) async {
    for (var start = 0; start < candidates.length; start += 2) {
      final window = candidates.sublist(
        start,
        start + 2 > candidates.length ? candidates.length : start + 2,
      );
      final completer = Completer<int?>();
      // Candidate ORDER wins: a later cover decoding first must
      // not skip an earlier one that is also ready (race made
      // the carousel jump 1/3 -> 3/3). A candidate still
      // pending after a grace period stops blocking later ones.
      final results = List<bool?>.filled(window.length, null);
      final graceTimers = <Timer>[];
      void check() {
        if (completer.isCompleted) return;
        for (var i = 0; i < window.length; i++) {
          if (results[i] == null) return;
          if (results[i]!) {
            for (final t in graceTimers) {
              t.cancel();
            }
            completer.complete(window[i]);
            return;
          }
        }
        for (final t in graceTimers) {
          t.cancel();
        }
        completer.complete(null);
      }

      for (var i = 0; i < window.length; i++) {
        final idx = i;
        _probeItem(window[idx]).then((ready) {
          results[idx] ??= ready;
          check();
        });
        graceTimers.add(
          Timer(const Duration(seconds: 10), () {
            results[idx] ??= false;
            check();
          }),
        );
      }
      final found = await completer.future;
      if (found != null) return found;
    }
    return null;
  }

  /// Move to the next comic whose cover/first page is ready.
  /// If none is ready, stay put blank-loading (no Ken Burns)
  /// and retry probing later instead of advancing to blanks.
  Future<void> _seekReady({required bool includeCurrent}) async {
    if (_holdCurrentForFollowTakeover) {
      _notifyFollowDisplayed();
      return;
    }
    if (_seekingReady || widget.items.length <= 1) return;
    if (!widget.kenBurns && !widget.autoAdvance) return;
    // A retry/advance seek (not the initial include-current
    // probe) must not run once auto-advance is off, even
    // while Ken Burns stays on: the 15s retry would
    // otherwise advance the index after the user disabled it.
    if (!includeCurrent && !widget.autoAdvance) return;
    _seekingReady = true;
    final gen = ++_seekGen;
    final from = _index;
    final n = widget.items.length;
    final candidates = [
      for (var k = includeCurrent ? 0 : 1; k < n; k++) (from + k) % n,
    ];
    try {
      final found = await _findReady(candidates);
      if (!mounted || gen != _seekGen || _index != from) return;
      if (found != null && !(_parkedSeek && found == _index)) {
        _waitingAdvance = false;
        _pendingAdvance = false;
        _readyRetryTimer?.cancel();
        if (found != _index) {
          // Atomic release: index + providers shift and the
          // parked phase resets in the same frame; handoff
          // flag clears inside _animateTo. Never clear the
          // flag before this point while parked.
          _animateTo(found, resetCycle: _effectiveMultiCover);
        } else {
          _clearHandoff();
        }
      } else {
        // None ready (or only the current cover while
        // parked): stay parked at u=1 with the title on the
        // incoming/left tile and keep probing periodically.
        // This is the no-result closeout: no half-reverted
        // flag-clear, title always matches the left slot.
        _waitingAdvance = !includeCurrent;
        _readyRetryTimer?.cancel();
        _readyRetryTimer = Timer(const Duration(seconds: 15), () {
          // Stale retry (manual nav / toggle / items change
          // bumped the generation) must never fire into the
          // new state; hidden/background defers to the
          // resume watchdog instead of probing unseen.
          if (!mounted || gen != _seekGen || !_watchdogEligible) return;
          _seekReady(includeCurrent: !_waitingAdvance);
        });
      }
    } finally {
      _seekingReady = false;
      // Scheduler independence: an advance that arrived while
      // probing (sweep completed / interval fired) must not be
      // dropped. In auto timing there is no periodic timer to
      // retry, so dropping it stopped the carousel after one
      // sweep. Run the queued advance now.
      if (_pendingAdvance && mounted) {
        _pendingAdvance = false;
        // Queued advance only when this seek is still the
        // current generation, not parked (seek result/retry
        // owns the next step there), and auto-advance is
        // still on. A toggle/manual nav during the probe
        // invalidates it.
        if (gen == _seekGen && !_parkedSeek && widget.autoAdvance) {
          _advance();
        }
      }
    }
  }

  static String _signature(List<HeroDisplayData> items) => items
      .map(
        (e) =>
            '${e.sourceKey}@${e.id}|${e.isFollowTakeover}|${e.followTargetKey ?? ''}|${e.topicAlbumId ?? ''}|${e.cover}|${e.isCatchUpReminder}|${e.followEffectiveMode?.name ?? ''}',
      )
      .join('|');

  bool get _currentIsFollowStatic =>
      widget.items.isNotEmpty &&
      widget.items[_index.clamp(0, widget.items.length - 1)].isFollowTakeover;

  // HeroFollowFix-1 P1-1: takeover holds until interaction.
  TopicFollowHeroMode get _currentFollowMode => widget.items.isEmpty
      ? widget.followHeroMode
      : (widget
                .items[_index.clamp(0, widget.items.length - 1)]
                .followEffectiveMode ??
            widget.followHeroMode);

  bool get _holdCurrentForFollowTakeover =>
      _currentIsFollowStatic &&
      _currentFollowMode == TopicFollowHeroMode.takeover;

  String? _lastNotifiedFollowKey;

  void _notifyFollowDisplayed() {
    if (widget.items.isEmpty) return;
    final d = widget.items[_index.clamp(0, widget.items.length - 1)];
    if (!d.isFollowTakeover) {
      _lastNotifiedFollowKey = null;
      return;
    }
    final key = '${d.followTargetKey}|${d.followUpdateFingerprint}';
    if (_lastNotifiedFollowKey == key) return;
    _lastNotifiedFollowKey = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.items.isEmpty) return;
      final current = widget.items[_index.clamp(0, widget.items.length - 1)];
      if ('${current.followTargetKey}|${current.followUpdateFingerprint}' ==
          key) {
        widget.onFollowItemDisplayed?.call(current);
      }
    });
  }

  bool _computeEffectiveMultiCover({bool? currentlyActive}) =>
      resolveEffectiveMultiCover(
        configuredMultiCover: widget.multiCover,
        itemCount: widget.items.length,
        availableWidth: widget.availableWidth,
        layoutMode: widget.multiCoverLayout,
        multiCoverCount: widget.multiCoverCount,
        currentlyActive: currentlyActive,
      );

  @override
  void initState() {
    super.initState();
    _effectiveMultiCover = _computeEffectiveMultiCover();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _notifyFollowDisplayed();
      if (mounted) _startTimer();
      if (mounted) {
        // Preprobe only after the current comic is settled:
        // racing neighbor probes against the initial seek can
        // make a later cover "win" and skip the current comic.
        _seekReady(includeCurrent: true).then((_) {
          if (mounted) _preprobeNeighbors();
        });
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (enabled != _tickerEnabled) {
      _tickerEnabled = enabled;
      _startTimer();
      _rearmWatchdogOnResume();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // inactive is still visible (desktop unfocused): pausing
    // there re-anchored and postponed the tick a full interval.
    _resumed =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    _startTimer();
    _rearmWatchdogOnResume();
  }

  bool get _clockEligible {
    if (!_resumed ||
        !widget.autoAdvance ||
        widget.items.length <= 1 ||
        (mounted && !TickerMode.valuesOf(context).enabled)) {
      return false;
    }
    if (_holdCurrentForFollowTakeover) return false;
    if (_currentIsFollowStatic) {
      // Integrate
      // static cards use the fallback fixed clock so auto
      // timing never starves waiting for a sweep callback
      // from an unmounted multi-cover canvas.
      return _currentFollowMode == TopicFollowHeroMode.integrate;
    }
    if (widget.multiCover && !_effectiveMultiCover) {
      // Ultra-narrow fallback renders a static full cover without
      // CoreReadingKenBurns: use the fallback fixed clock so auto
      // timing never stalls waiting for a sweep callback.
      return true;
    }
    if (widget.syncToKenBurns) return false;
    return !(_effectiveMultiCover && widget.kenBurns);
  }

  void _scheduleTick(Duration delay) {
    _timer?.cancel();
    _nextTickAt = DateTime.now().add(delay);
    _timer = Timer(delay, _onFixedTick);
  }

  void _onFixedTick() {
    _timer = null;
    if (!_clockEligible) return;
    // Anchor to the previous deadline: ticks stay exactly
    // intervalSec apart regardless of handoff duration or
    // speed changes (handoff is capped to land before this).
    // Schedule exactly one interval from this tick. (Deadline
    // arithmetic on DateTime.now() breaks under fake clocks
    // and after system-clock changes; processing drift here
    // is sub-frame.)
    _scheduleTick(Duration(seconds: widget.intervalSec));
    if (_handoffInProgress) {
      // Capped handoff should have landed; watchdog owns a
      // stuck flag. Never silently drop ticks forever.
      if (_handoffWatchdog == null) {
        _clearHandoff();
        _advance();
      }
      return;
    }
    if (_currentIsFollowStatic &&
        _currentFollowMode == TopicFollowHeroMode.integrate) {
      // Leave the static card directly: ready-seek would
      // starve on an undecoded follow cover and never move.
      _clearHandoff();
      _seekGen++;
      _pendingAdvance = false;
      _waitingAdvance = false;
      _readyRetryTimer?.cancel();
      _parkedSeek = false;
      _cycleResetSignal++;
      setState(() => _index = (_index + 1) % widget.items.length);
      _notifyFollowDisplayed();
      _startTimer(force: true);
      _preprobeNeighbors();
      return;
    }
    if (_effectiveMultiCover && widget.items.length > 1 && widget.kenBurns) {
      final currentReady = _readyItems.contains(_itemKey(widget.items[_index]));
      if (!currentReady) {
        // Slow network: signalling a disabled canvas would
        // strand the flag. Seek a ready comic instead.
        _advance();
        return;
      }
      _beginHandoffFlag();
      setState(() => _handoffSignal++);
    } else {
      _advance();
    }
  }

  void _startTimer({bool force = false}) {
    // Timing ownership is exclusive (auto: coverage clock,
    // manual: fixed interval clock). Pause (hidden/background)
    // preserves the remaining time; resume does not re-anchor.
    if (!_clockEligible) {
      if (_timer != null && _nextTickAt != null) {
        final remaining = _nextTickAt!.difference(DateTime.now());
        _pausedTickRemaining = remaining.isNegative ? Duration.zero : remaining;
      }
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (force) {
      _pausedTickRemaining = null;
      _scheduleTick(Duration(seconds: widget.intervalSec));
    } else if (_timer == null) {
      final remaining = _pausedTickRemaining;
      _pausedTickRemaining = null;
      _scheduleTick(remaining ?? Duration(seconds: widget.intervalSec));
    }
  }

  /// Decode next/following covers during the current sweep so
  /// handoff never waits on probing at sweep end (that async
  /// gap was the visible pause before switching).
  Timer? _preprobeTimer;

  void _preprobeNeighbors() {
    if (widget.items.length <= 1) return;
    _preprobeTimer?.cancel();
    _probeItem((_index + 1) % widget.items.length);
    // Centered peek also shows the previous cover on the
    // left wing: decode it during this sweep. Probe only;
    // prev never enters _seekReady candidates, so it cannot
    // disturb first-frame or advance selection.
    if (_effectiveMultiCover &&
        widget.multiCoverLayout == MultiCoverLayoutMode.centeredPeek) {
      _probeItem((_index - 1 + widget.items.length) % widget.items.length);
    }
    // Multi-cover canvas also shows the following cover(s):
    // they enter the viewport at the handoff edge, so decode
    // them during this sweep (staggered, not at startup and
    // not at the edge, where first decode/texture upload was
    // the visible stall; second run was cache-warm).
    if (_effectiveMultiCover) {
      final from = _index;
      final extra = [
        for (
          var k = 2;
          k <= widget.multiCoverCount && k < widget.items.length;
          k++
        )
          (_index + k) % widget.items.length,
      ];
      if (extra.isNotEmpty) {
        _preprobeTimer = Timer(const Duration(milliseconds: 1200), () {
          if (!mounted ||
              _index != from ||
              !TickerMode.valuesOf(context).enabled) {
            return;
          }
          for (final i in extra) {
            _probeItem(i);
          }
        });
      }
    }
  }

  /// Returns whether the MultiCover controller may wrap its
  /// phase to 0. False only at cycle end (u=1) when the
  /// next cover is not ready: park there (flag kept, title
  /// stays on the incoming cover) until the seek hits.
  bool _advance({bool atCycleEnd = false}) {
    if (_holdCurrentForFollowTakeover) return true;
    if (!mounted) return true;
    // Next already decoded: advance synchronously in the same
    // frame the sweep completes; no async seek, no static gap.
    if (widget.items.length > 1 && !_seekingReady) {
      final next = (_index + 1) % widget.items.length;
      if (_readyItems.contains(_itemKey(widget.items[next]))) {
        _clearHandoff();
        _parkedSeek = false;
        _animateTo(
          next,
          preserveFixedClock: true,
          markReady: _effectiveMultiCover,
        );
        _preprobeNeighbors();
        return true;
      }
    }
    // Multi-cover has no PageView clients: the canvas pan is
    // the transition, index advance is a plain state change.
    if (!_effectiveMultiCover && !_controller.hasClients) {
      _clearHandoff();
      return true;
    }
    if (atCycleEnd && _effectiveMultiCover && widget.kenBurns) {
      // Park: do NOT clear the handoff flag (title would
      // revert to items[_index] while the screen shows
      // [items[_index+1], items[_index+2]]) and do NOT let
      // the controller wrap/replay old providers.
      _parkedSeek = true;
      if (!_handoffInProgress) {
        _beginHandoffFlag();
      } else {
        _armHandoffWatchdog(_handoffGen);
      }
      if (_seekingReady) {
        _pendingAdvance = true;
      } else {
        _seekReady(includeCurrent: false);
      }
      return false;
    }
    _clearHandoff();
    // Advance only to a comic with a ready cover/first page;
    // unloaded/blank comics are skipped, and if none is ready
    // the carousel waits instead of showing blanks.
    if (_seekingReady) {
      _pendingAdvance = true;
      return true;
    }
    _seekReady(includeCurrent: false);
    return true;
  }

  @override
  void didUpdateWidget(_HeroCarousel old) {
    super.didUpdateWidget(old);
    final itemsChanged = _signature(old.items) != _signature(widget.items);
    if (_handoffInProgress &&
        widget.items.isNotEmpty &&
        widget
            .items[_index.clamp(0, widget.items.length - 1)]
            .isFollowTakeover) {
      _index = _displayIndex.clamp(0, widget.items.length - 1);
      _clearHandoff();
      _parkedSeek = false;
    }
    // Narrow-pane fallback (Stage 8-Fix-2): single source
    // of truth for every multi-cover gate below. Config
    // changes re-evaluate without hysteresis; width-only
    // changes keep hysteresis against the current state.
    final multiConfigChanged =
        old.multiCover != widget.multiCover ||
        old.multiCoverLayout != widget.multiCoverLayout ||
        old.multiCoverCount != widget.multiCoverCount;
    final wasEffectiveMultiCover = _effectiveMultiCover;
    _effectiveMultiCover = _computeEffectiveMultiCover(
      currentlyActive: multiConfigChanged ? null : wasEffectiveMultiCover,
    );
    final effectiveMultiCoverChanged =
        wasEffectiveMultiCover != _effectiveMultiCover;
    if (effectiveMultiCoverChanged) {
      // Atomic hot switch: align index to what is displayed
      // (mid-handoff title target) BEFORE clearing the flag,
      // then reuse the toggle cleanup chain so no parked /
      // pending / retry state leaks across modes.
      if (widget.items.isNotEmpty) {
        _index = itemsChanged
            ? 0
            : _displayIndex.clamp(0, widget.items.length - 1);
      }
      _clearHandoff();
      _parkedSeek = false;
      _cycleResetSignal++;
      _seekGen++;
      _pendingAdvance = false;
      _waitingAdvance = false;
      _readyRetryTimer?.cancel();
      _programmaticPage = null;
      if (wasEffectiveMultiCover && !_effectiveMultiCover) {
        // PageView remounts: it must open on _index, never
        // flash back to page 0.
        if (_controller.hasClients) {
          final target = _index;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _controller.hasClients) {
              _controller.jumpToPage(target);
            }
          });
        } else {
          _controller.dispose();
          _controller = PageController(initialPage: _index);
        }
      }
    }
    if (itemsChanged || old.highResCover != widget.highResCover) {
      _readyItems.clear();
      _probingItems.clear();
    }
    if (itemsChanged) {
      // Source/count changed: index and PageController must agree,
      // otherwise dots/position show a stale page. Clear the
      // old handoff/park and reset the cycle phase so the
      // old list's phase never drives the new list; seekGen
      // invalidates any in-flight seek from the old list.
      _index = 0;
      _seekGen++;
      _clearHandoff();
      _parkedSeek = false;
      _cycleResetSignal++;
      _pendingAdvance = false;
      _waitingAdvance = false;
      _readyRetryTimer?.cancel();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_controller.hasClients) _controller.jumpToPage(0);
        _seekReady(includeCurrent: true);
      });
    } else if ((old.kenBurns != widget.kenBurns && widget.kenBurns) ||
        (old.autoAdvance != widget.autoAdvance && widget.autoAdvance) ||
        old.firstChapterImage != widget.firstChapterImage ||
        old.highResCover != widget.highResCover) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _seekReady(includeCurrent: true);
      });
    }
    if (old.syncToKenBurns != widget.syncToKenBurns ||
        old.multiCover != widget.multiCover ||
        old.kenBurns != widget.kenBurns ||
        old.autoAdvance != widget.autoAdvance) {
      // Motion/timing toggled mid lead/slide: flag, park and
      // phase must reset together, otherwise re-enabling
      // resumes mid-slide under a reverted title.
      _clearHandoff();
      _parkedSeek = false;
      _cycleResetSignal++;
      _seekGen++;
      _pendingAdvance = false;
      _waitingAdvance = false;
      _readyRetryTimer?.cancel();
    }
    // Period hot-switch (manual intervalSec / auto speed):
    // keeping the phase under a new period moves hStart
    // across the current phase, so the title lead is either
    // skipped (band slides, title stale) or already fired
    // while the band falls back into coverage. Reset the
    // whole cycle atomically instead. Parked is exempt:
    // releasing the park or clearing the flag would break
    // title/end-frame consistency; the new period applies
    // from the release frame. syncToKenBurns toggles are
    // already reset by the branch above. A rhythm preset
    // switch moves hStart the same way, so it resets too
    // (parked exempt, same guard).
    final periodChanged =
        (_effectiveMultiCover &&
            (old.multiCoverRhythm != widget.multiCoverRhythm ||
                old.multiCoverLayout != widget.multiCoverLayout ||
                old.multiCoverBreathingIntensity !=
                    widget.multiCoverBreathingIntensity)) ||
        (old.syncToKenBurns == widget.syncToKenBurns &&
            (widget.syncToKenBurns
                ? old.kenBurnsSpeed != widget.kenBurnsSpeed
                : old.intervalSec != widget.intervalSec));
    if (periodChanged && !_parkedSeek) {
      // _clearHandoff cancels the old watchdog, which was
      // armed on the old period and could advance early
      // under the new one. Pending/waiting/retry state
      // belongs to the old cycle's seek: a queued advance
      // or the 15s retry firing into the new cycle would
      // move the index mid-coverage, so clear/cancel and
      // invalidate any in-flight seek, mirroring the
      // toggle branch above. The next cycle-end advance
      // seeks again if covers are still not ready.
      _clearHandoff();
      _cycleResetSignal++;
      _seekGen++;
      _pendingAdvance = false;
      _waitingAdvance = false;
      _readyRetryTimer?.cancel();
    }
    if (itemsChanged ||
        old.followHeroMode != widget.followHeroMode ||
        effectiveMultiCoverChanged ||
        old.autoAdvance != widget.autoAdvance ||
        old.intervalSec != widget.intervalSec ||
        old.syncToKenBurns != widget.syncToKenBurns ||
        old.items.length != widget.items.length) {
      // Only clock-relevant changes re-anchor the fixed timer.
      // Speed/style/breathing/multi-cover changes must NOT move
      // the next fixed tick: speed governs path progress only.
      _startTimer(force: true);
    } else if (old.kenBurns != widget.kenBurns ||
        old.multiCover != widget.multiCover) {
      _startTimer(); // eligibility only; anchor preserved
    }
    _notifyFollowDisplayed();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _handoffWatchdog?.cancel();
    _preprobeTimer?.cancel();
    _readyRetryTimer?.cancel();
    _seekGen++;
    _parkedSeek = false;
    _controller.dispose();
    super.dispose();
  }

  void _go(int delta) {
    // Capture the displayed index BEFORE clearing the
    // handoff flag: during lead/slide/parked the title
    // already points at the incoming cover, so arrows must
    // step from what the user sees, not the stale _index.
    final base = _displayIndex;
    if (widget.items.isNotEmpty) {
      widget.onManualNavigateFrom?.call(widget.items[base]);
    }
    _clearHandoff();
    // Manual navigation invalidates any in-flight seek so a
    // late result cannot overwrite the user's choice, and
    // resets the cycle phase atomically with the content
    // swap (title/providers/phase agree from dwell).
    _seekGen++;
    _pendingAdvance = false;
    _waitingAdvance = false;
    _readyRetryTimer?.cancel();
    _parkedSeek = false;
    _cycleResetSignal++;
    final next = (base + delta) % widget.items.length;
    if (_effectiveMultiCover && widget.items.length > 1) {
      setState(() => _index = next < 0 ? next + widget.items.length : next);
      _notifyFollowDisplayed();
      _startTimer(force: true); // manual navigation re-anchors
      // New left/right wings after manual step: probe them
      // now instead of waiting for the next sweep.
      _preprobeNeighbors();
      return;
    }
    final isFallback = widget.multiCover && !_effectiveMultiCover;
    _controller.animateToPage(
      next < 0 ? next + widget.items.length : next,
      duration: isFallback
          ? const Duration(milliseconds: 460)
          : const Duration(milliseconds: 300),
      curve: isFallback ? Curves.easeInOutCubic : Curves.easeOut,
    );
  }

  List<int> _dotWindow() {
    final n = widget.items.length;
    // Narrow panes get fewer dots (position text stays exact);
    // 9 dots + buttons overflowed ~240px panes on the right,
    // and below ~220px even 5 dots + 3 buttons overflow, so
    // dots (not the exact position text) are dropped there.
    if (widget.availableWidth < 220) return const [];
    final maxDots = widget.availableWidth < 340 ? 5 : 9;
    if (n <= maxDots) return [for (var i = 0; i < n; i++) i];
    var start = _displayIndex - maxDots ~/ 2;
    if (start < 0) start = 0;
    if (start > n - maxDots) start = n - maxDots;
    return [for (var i = start; i < start + maxDots; i++) i];
  }

  @override
  Widget build(BuildContext context) {
    Widget card(HeroDisplayData d, [int i = 0]) {
      // During handoff the incoming comic is already the
      // visual target: title/tap/read must point at it, not
      // the outgoing comic, for the whole blend.
      final overlay = i == _index && _handoffInProgress
          ? widget.items[_displayIndex]
          : d;
      return _HeroComicCard(
        // Single-cover: stable identity per comic. Multi-cover:
        // ONE stable card across handoffs so the camera controller
        // is never recreated/reset at switch time (stutter).
        key: _effectiveMultiCover && widget.items.length > 1
            ? const ValueKey('hero_card_multi')
            : ValueKey('hero_card_${d.sourceKey}@${d.id}'),
        heroData: d,
        // Only the visible card animates (neighbors stay static).
        kenBurns: widget.kenBurns && i == _index,
        active: i == _index,
        kenBurnsStyle: widget.kenBurnsStyle,
        kenBurnsSpeed: widget.kenBurnsSpeed,
        kenBurnsBreathing: widget.kenBurnsBreathing,
        kenBurnsVariant: i,
        kenBurnsNextVariant: widget.items.length > 1
            ? (i + 1) % widget.items.length
            : i,
        // Auto timing: sweep/handoff completion drives advance.
        // Manual timing: the fixed interval drives; single-cover
        // advances at the tick, multi-cover handoff completion
        // (started exactly at the tick) drives the index.
        // Follow cards: takeover holds; integrate is driven
        // solely by the fixed clock (single driver), even if
        // a classic-style follow card mounts Ken Burns.
        onKenBurnsSweepComplete:
            i == _index &&
                !d.isFollowTakeover &&
                (widget.syncToKenBurns ||
                    (_effectiveMultiCover &&
                        widget.items.length > 1 &&
                        widget.autoAdvance &&
                        widget.kenBurns))
            ? () => _advance(atCycleEnd: true)
            : null,
        cycleResetSignal: _cycleResetSignal,
        // Single-cover coverage completion never advances: auto
        // uses sweep completion, manual uses the fixed tick.
        onCoverageComplete: null,
        onMultiCoverageComplete:
            i == _index && _effectiveMultiCover && !d.isFollowTakeover
            ? _onMultiCoverageComplete
            : null,
        multiAutoHandoff:
            _effectiveMultiCover &&
            widget.syncToKenBurns &&
            !d.isFollowTakeover,
        multiHandoffSignal: _handoffSignal,
        failedSweepAdvance: widget.syncToKenBurns,
        multiCover: _effectiveMultiCover && widget.items.length > 1,
        isMultiCoverFallback:
            widget.multiCover &&
            !_effectiveMultiCover &&
            widget.items.length > 1,
        multiCoverCount: widget.multiCoverCount,
        multiCoverRhythm: widget.multiCoverRhythm,
        multiCoverLayout: widget.multiCoverLayout,
        multiCoverBreathingIntensity: widget.multiCoverBreathingIntensity,
        multiCoverSideDim: widget.multiCoverSideDim,
        prevCoverProvider:
            _effectiveMultiCover &&
                widget.items.length > 1 &&
                widget.multiCoverLayout == MultiCoverLayoutMode.centeredPeek
            ? widget.items[(i - 1 + widget.items.length) % widget.items.length]
                  .imageProviderFor(highRes: widget.highResCover)
            : null,
        auxCoverProviders: _effectiveMultiCover && widget.items.length > 1
            ? [
                for (var k = 1; k <= widget.multiCoverCount; k++)
                  widget.items[(i + k) % widget.items.length].imageProviderFor(
                    highRes: widget.highResCover,
                  ),
              ]
            : const [],
        highResCover: widget.highResCover,
        firstChapterImage: widget.firstChapterImage,
        availableWidth: widget.availableWidth,
        metaPlacement: i == _index
            ? widget.metaPlacement
            : HeroMetaPlacement.off,
        metaShowAuthor: widget.metaShowAuthor,
        metaShowTags: widget.metaShowTags,
        metaShowDescription: widget.metaShowDescription,
        singleCoverLayout: widget.singleCoverLayout,
        heightTier: widget.heightTier,
        showTopicActionCapsule: widget.showTopicActionCapsule,
        topicCardStyle: widget.topicCardStyle,
        viewportHeight: widget.viewportHeight,
        shallowDenoiseKeys: widget.shallowDenoiseKeys,
        overlayData: overlay,
        kenBurnsFullScan: widget.syncToKenBurns,
        multiHandoffCap: !_effectiveMultiCover || widget.syncToKenBurns
            ? null
            : Duration(seconds: widget.intervalSec),
        onCoverTap: () => widget.onCoverTap(overlay),
        onReadTap: () => widget.onReadTap(overlay),
      );
    }

    if (_index >= widget.items.length) _index = widget.items.length - 1;
    final activeData = widget.items[_displayIndex];
    Widget? externalSlot(HeroMetaPlacement placement) {
      if (widget.metaPlacement != placement || widget.availableWidth < 200) {
        return null;
      }
      final slot = _HeroMetaSlot(
        data: activeData,
        placement: placement,
        showAuthor: widget.metaShowAuthor,
        showTags: widget.metaShowTags,
        showDescription: widget.metaShowDescription,
        availableWidth: widget.availableWidth,
        external: true,
      );
      return slot.hasContent ? slot : null;
    }

    final aboveSlot = externalSlot(HeroMetaPlacement.aboveCard);
    final belowSlot = externalSlot(HeroMetaPlacement.belowCard);
    if (widget.items.length == 1) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (aboveSlot != null) ...[aboveSlot, const SizedBox(height: 8)],
          card(widget.items.first),
          if (belowSlot != null) ...[const SizedBox(height: 8), belowSlot],
          if (widget.onRefreshRandom != null ||
              widget.onOpenRandomHistory != null)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.onRefreshRandom != null)
                  IconButton(
                    key: const ValueKey('core_reading_random_refresh'),
                    icon: const Icon(Icons.shuffle),
                    onPressed: widget.onRefreshRandom,
                  ),
                if (widget.onOpenRandomHistory != null)
                  IconButton(
                    key: const ValueKey('core_reading_random_history_button'),
                    tooltip: 'Random Display History'.tl,
                    icon: const Icon(Icons.history),
                    onPressed: widget.onOpenRandomHistory,
                  ),
              ],
            ),
        ],
      );
    }
    // Read button is on the cover now: no extra row height.
    final height = coreReadingHeroCoverHeight(
      widget.availableWidth,
      tier: widget.heightTier,
      viewportHeight: widget.viewportHeight,
    );
    if (_effectiveMultiCover) {
      // Continuous canvas replaces PageView: the camera pan
      // itself is the transition into the next comic.
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (aboveSlot != null) ...[aboveSlot, const SizedBox(height: 8)],
          SizedBox(height: height, child: card(widget.items[_index], _index)),
          if (belowSlot != null) ...[const SizedBox(height: 8), belowSlot],
          _controlsRow(),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (aboveSlot != null) ...[aboveSlot, const SizedBox(height: 8)],
        SizedBox(
          height: height,
          child: PageView.builder(
            controller: _controller,
            itemCount: widget.items.length,
            onPageChanged: (i) {
              final previous = _index;
              _resetCoverage();
              setState(() => _index = i);
              _notifyFollowDisplayed();
              if (_programmaticPage != i &&
                  previous >= 0 &&
                  previous < widget.items.length) {
                widget.onManualNavigateFrom?.call(widget.items[previous]);
              }
              final programmatic = _programmaticPage == i;
              _programmaticPage = null;
              if (!programmatic) {
                // Manual swipe: stay where the user went, even
                // if that cover is still loading (blank, no
                // Ken Burns until ready); do not jump away.
                _seekGen++;
                _pendingAdvance = false;
                _waitingAdvance = false;
                _readyRetryTimer?.cancel();
              }
              // Fixed-clock advance keeps its anchor; a manual
              // swipe re-anchors the interval from here.
              _startTimer(force: !programmatic);
            },
            itemBuilder: (_, i) => card(widget.items[i], i),
          ),
        ),
        if (belowSlot != null) ...[const SizedBox(height: 8), belowSlot],
        _controlsRow(),
      ],
    );
  }

  Widget _controlsRow() {
    final scheme = Theme.of(context).colorScheme;
    // Compact, shrinkable row: default 48px IconButtons + 9 dots
    // + position + shuffle overflowed narrow panes by ~15px.
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (widget.availableWidth >= 110)
          IconButton(
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            icon: const Icon(Icons.chevron_left),
            onPressed: () => _go(-1),
          ),
        // Bounded dot window (max 9) so count=All cannot
        // overflow; position text carries the exact index.
        for (final i in _dotWindow())
          Container(
            key: ValueKey('core_reading_dot_$i'),
            width: i == _displayIndex ? 16 : 6,
            height: 6,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: i == _displayIndex
                  ? scheme.primary
                  : scheme.outlineVariant,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        if (widget.availableWidth >= 110)
          IconButton(
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            icon: const Icon(Icons.chevron_right),
            onPressed: () => _go(1),
          ),
        Flexible(
          child: Text(
            '${_displayIndex + 1}/${widget.items.length}',
            key: const ValueKey('core_reading_position'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (widget.onRefreshRandom != null && widget.availableWidth >= 170)
          IconButton(
            key: const ValueKey('core_reading_random_refresh'),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            icon: const Icon(Icons.shuffle),
            onPressed: widget.onRefreshRandom,
          ),
        // Extra 36px button needs a wider pane than shuffle
        // alone (>=170; 240px panes overflow) to keep the row overflow-free.
        if (widget.onOpenRandomHistory != null && widget.availableWidth >= 260)
          IconButton(
            key: const ValueKey('core_reading_random_history_button'),
            tooltip: 'Random Display History'.tl,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            icon: const Icon(Icons.history),
            onPressed: widget.onOpenRandomHistory,
          ),
      ],
    );
  }
}

class _HeroComicCard extends StatefulWidget {
  const _HeroComicCard({
    super.key,
    required this.heroData,
    required this.availableWidth,
    this.active = true,
    this.kenBurns = false,
    this.kenBurnsStyle = LauncherKenBurnsStyle.auto,
    this.kenBurnsSpeed = LauncherKenBurnsSpeed.standard,
    this.kenBurnsBreathing = true,
    this.kenBurnsVariant = 0,
    this.kenBurnsNextVariant = 1,
    this.onKenBurnsSweepComplete,
    this.cycleResetSignal = 0,
    this.onCoverageComplete,
    this.onMultiCoverageComplete,
    this.multiAutoHandoff = true,
    this.multiHandoffSignal = 0,
    this.failedSweepAdvance = true,
    this.highResCover = true,
    this.firstChapterImage = false,
    this.multiCover = false,
    this.isMultiCoverFallback = false,
    this.multiCoverCount = 2,
    this.multiCoverRhythm = MultiCoverRhythmPreset.classic7b,
    this.multiCoverLayout = MultiCoverLayoutMode.leftAligned,
    this.multiCoverBreathingIntensity = MultiCoverBreathingIntensity.standard,
    this.multiCoverSideDim = MultiCoverSideDim.off,
    this.metaPlacement = HeroMetaPlacement.off,
    this.metaShowAuthor = true,
    this.metaShowTags = true,
    this.metaShowDescription = false,
    this.singleCoverLayout = HeroSingleCoverLayout.classicBanner,
    this.heightTier = HeroHeightTier.standard,
    this.showTopicActionCapsule = false,
    this.topicCardStyle = HeroTopicCardStyle.auto,
    this.viewportHeight,
    this.shallowDenoiseKeys = const {},
    this.prevCoverProvider,
    this.auxCoverProviders = const [],
    this.overlayData,
    this.kenBurnsFullScan = false,
    this.multiHandoffCap,
    required this.onCoverTap,
    required this.onReadTap,
  });

  final HeroDisplayData heroData;
  final double availableWidth;

  /// Only the visible card loads its first-page image /
  /// precaches; PageView neighbors must not start network
  /// first-page requests + high-res decodes at startup.
  final bool active;
  final bool kenBurns;
  final LauncherKenBurnsStyle kenBurnsStyle;
  final LauncherKenBurnsSpeed kenBurnsSpeed;
  final bool kenBurnsBreathing;
  final int kenBurnsVariant;
  final int kenBurnsNextVariant;
  final bool Function()? onKenBurnsSweepComplete;
  final int cycleResetSignal;
  final VoidCallback? onCoverageComplete;
  final bool Function()? onMultiCoverageComplete;
  final bool multiAutoHandoff;
  final int multiHandoffSignal;
  final bool failedSweepAdvance;
  final bool highResCover;
  final bool firstChapterImage;
  final bool multiCover;
  final bool isMultiCoverFallback;
  final int multiCoverCount;
  final MultiCoverRhythmPreset multiCoverRhythm;
  final MultiCoverLayoutMode multiCoverLayout;
  final MultiCoverBreathingIntensity multiCoverBreathingIntensity;
  final MultiCoverSideDim multiCoverSideDim;
  final HeroMetaPlacement metaPlacement;
  final bool metaShowAuthor;
  final bool metaShowTags;
  final bool metaShowDescription;
  final HeroSingleCoverLayout singleCoverLayout;
  final HeroHeightTier heightTier;
  final bool showTopicActionCapsule;
  final HeroTopicCardStyle topicCardStyle;
  final double? viewportHeight;
  final Set<String> shallowDenoiseKeys;

  /// Centered peek only: previous cover for the left wing
  /// slot. Kept out of [auxCoverProviders] so its forward
  /// (+1..+count) semantics stay untouched.
  final ImageProvider? prevCoverProvider;
  final List<ImageProvider?> auxCoverProviders;
  final HeroDisplayData? overlayData;
  final bool kenBurnsFullScan;
  final Duration? multiHandoffCap;
  final VoidCallback onCoverTap;
  final VoidCallback onReadTap;

  @override
  State<_HeroComicCard> createState() => _HeroComicCardState();
}

class _HeroComicCardState extends State<_HeroComicCard> {
  ImageProvider? _firstImage;
  ImageProvider? _pendingFirst;
  String? _readyKey;
  String? _failedKey;
  String? _precachingKey;
  Timer? _failedSweepTimer;
  String? _kickKey;

  String get _comicKey => '${heroData.sourceKey}@${heroData.id}';
  String _keyFor(bool first) =>
      '$_comicKey:${first ? 'first' : 'cover'}:${widget.highResCover}'
      ':${heroData.cover}:${heroData.followTargetKey ?? ''}'
      ':${heroData.topicAlbumId ?? ''}';

  int _cacheWidth(BuildContext context) => CoreReadingKenBurns.decodeWidthFor(
    coreReadingHeroCoverSize(
      availableWidth,
      tier: widget.heightTier,
      viewportHeight: widget.viewportHeight,
    ),
    MediaQuery.devicePixelRatioOf(context),
  );

  /// Precache with the exact ResizeImage spec AnimatedImage
  /// renders, so readiness means the displayed decode is ready.
  Future<void> _precache(ImageProvider provider) => precacheImage(
    ResizeImage.resizeIfNeeded(_cacheWidth(context), null, provider),
    context,
  );

  void _ensureCoverReady(ImageProvider? provider) {
    if (provider == null || _firstImage != null) return;
    final key = _keyFor(false);
    if (_readyKey == key || _failedKey == key || _precachingKey == key) {
      return;
    }
    _precachingKey = key;
    _precache(provider)
        .then((_) {
          if (mounted && _firstImage == null && _keyFor(false) == key) {
            _failedSweepTimer?.cancel();
            setState(() => _readyKey = key);
          }
        })
        .catchError((_) {
          if (mounted && _firstImage == null && _keyFor(false) == key) {
            setState(() => _failedKey = key);
            _armFailedSweepTimer();
          }
        })
        .whenComplete(() {
          if (_precachingKey == key) _precachingKey = null;
        });
  }

  /// Displayed image failed: never animate the blank/error
  /// placeholder, but sync carousel must still advance after
  /// one sweep duration instead of getting stuck.
  void _armFailedSweepTimer() {
    _failedSweepTimer?.cancel();
    if (!widget.failedSweepAdvance ||
        widget.onKenBurnsSweepComplete == null ||
        !widget.kenBurns) {
      return;
    }
    _failedSweepTimer = Timer(
      widget.multiCover
          ? MultiCoverKenBurns.timelineDuration(
              kenBurnsStyle,
              widget.kenBurnsSpeed,
              widget.multiCoverCount >= 3 ? 0.60 : 0.72,
              fullScan: widget.kenBurnsFullScan,
            )
          : CoreReadingKenBurns.sweepDuration(
              kenBurnsStyle,
              widget.kenBurnsSpeed,
              fullScan: widget.kenBurnsFullScan,
            ),
      () {
        if (mounted && TickerMode.valuesOf(context).enabled) {
          widget.onKenBurnsSweepComplete?.call();
        }
      },
    );
  }

  void _trySwapFirst() {
    final provider = _pendingFirst;
    if (provider == null || _firstImage != null) return;
    final key = _keyFor(true);
    if (_precachingKey == key) return;
    _precachingKey = key;
    // While the first-page image loads/decodes, the cover (or
    // low-res cover) stays on screen; swap only on success.
    _precache(provider)
        .then((_) {
          if (mounted && _pendingFirst == provider) {
            setState(() {
              _firstImage = provider;
              _pendingFirst = null;
              _readyKey = key;
              _failedKey = null;
            });
            _failedSweepTimer?.cancel();
          }
        })
        .catchError((_) {
          // First image failed: keep showing the cover.
          if (mounted && _pendingFirst == provider) {
            setState(() => _pendingFirst = null);
          }
        })
        .whenComplete(() {
          if (_precachingKey == key) _precachingKey = null;
        });
  }

  HeroDisplayData get heroData => widget.heroData;
  double get availableWidth => widget.availableWidth;
  bool get kenBurns => widget.kenBurns;
  LauncherKenBurnsStyle get kenBurnsStyle => widget.kenBurnsStyle;
  LauncherKenBurnsSpeed get kenBurnsSpeed => widget.kenBurnsSpeed;
  int get kenBurnsVariant => widget.kenBurnsVariant;
  VoidCallback get onCoverTap => widget.onCoverTap;
  VoidCallback get onReadTap => widget.onReadTap;

  void _maybeLoadFirst() {
    if (!widget.active || !widget.firstChapterImage || _firstImage != null) {
      return;
    }
    final key = '${heroData.sourceKey}@${heroData.id}';
    heroData.firstChapterImage().then((provider) {
      if (mounted &&
          provider != null &&
          key == '${widget.heroData.sourceKey}@${widget.heroData.id}') {
        // Provider obtained != image loaded: precache/decode
        // first, cover stays visible until swap is ready.
        setState(() => _pendingFirst = provider);
        _trySwapFirst();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _maybeLoadFirst();
  }

  @override
  void didUpdateWidget(_HeroComicCard old) {
    super.didUpdateWidget(old);
    final formChanged =
        old.heroData.isFollowTakeover != widget.heroData.isFollowTakeover ||
        old.heroData.followTargetKey != widget.heroData.followTargetKey ||
        old.heroData.topicAlbumId != widget.heroData.topicAlbumId ||
        (old.heroData.id == widget.heroData.id &&
            old.heroData.sourceKey == widget.heroData.sourceKey &&
            old.heroData.cover != widget.heroData.cover);
    if (formChanged &&
        old.heroData.id == widget.heroData.id &&
        old.heroData.sourceKey == widget.heroData.sourceKey &&
        old.firstChapterImage == widget.firstChapterImage) {
      _firstImage = null;
      _pendingFirst = null;
      _readyKey = null;
      _failedKey = null;
      _precachingKey = null;
      _kickKey = null;
      _failedSweepTimer?.cancel();
      _maybeLoadFirst();
    }
    if (old.heroData.id != widget.heroData.id ||
        old.heroData.sourceKey != widget.heroData.sourceKey ||
        old.firstChapterImage != widget.firstChapterImage) {
      _firstImage = null;
      _pendingFirst = null;
      // Multi-cover advance: IF the new main cover was already
      // rendered (and decoded) as an aux tile during handoff,
      // clearing readiness only froze the camera for at least
      // one async precache frame every cycle, so keep it ready
      // under the new key. A manual jump to a non-aux target
      // was never decoded: gate it (null) so the old cover is
      // never animated as the new one and precache runs.
      // Single-cover keeps the gate.
      final comicChanged =
          old.heroData.id != widget.heroData.id ||
          old.heroData.sourceKey != widget.heroData.sourceKey;
      final newProvider = widget.heroData.imageProviderFor(
        highRes: widget.highResCover,
      );
      final wasPreloaded =
          !comicChanged ||
          LauncherHomePage.heroAdvanceWasPreloadedForTesting(
            old.auxCoverProviders,
            newProvider,
          ) ||
          // Centered manual _go(-1): the target was rendered
          // as the prev wing tile, already decoded.
          (old.prevCoverProvider != null &&
              old.prevCoverProvider == newProvider);
      _readyKey = widget.multiCover && wasPreloaded ? _keyFor(false) : null;
      _failedKey = null;
      _precachingKey = null;
      _kickKey = null;
      _failedSweepTimer?.cancel();
      _maybeLoadFirst();
    }
    if (!old.active && widget.active) _maybeLoadFirst();
    if (!widget.failedSweepAdvance ||
        widget.onKenBurnsSweepComplete == null ||
        !widget.kenBurns) {
      // No longer the auto-timing current card: a stale failed
      // timer must not advance the carousel later.
      _failedSweepTimer?.cancel();
    } else if (_failedKey != null &&
        (old.onKenBurnsSweepComplete == null ||
            old.kenBurnsSpeed != widget.kenBurnsSpeed ||
            !old.kenBurns)) {
      // Failed-cover advance uses the CURRENT speed setting.
      _armFailedSweepTimer();
    }
  }

  @override
  void dispose() {
    _failedSweepTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final coverProvider =
        _firstImage ?? heroData.imageProviderFor(highRes: widget.highResCover);
    // Kick readiness checks after frame (precache needs context);
    // Ken Burns stays off until the displayed image is decoded,
    // so a blank/placeholder is never animated.
    if (widget.active && _kickKey != _keyFor(_firstImage != null)) {
      _kickKey = _keyFor(_firstImage != null);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !widget.active ||
            !TickerMode.valuesOf(context).enabled) {
          return;
        }
        _ensureCoverReady(
          heroData.imageProviderFor(highRes: widget.highResCover),
        );
        _trySwapFirst();
      });
    }
    final displayReady = _readyKey == _keyFor(_firstImage != null);
    final displayData = widget.overlayData ?? heroData;
    final buttonLabel = displayData.hasProgress
        ? 'Continue Reading'.tl
        : 'Start Reading'.tl;

    // Meta comes from displayData only (the handoff target
    // during a transition): mixing in heroData fields crashed
    // when the current comic lacked meta the next one has.
    final isTopic = displayData.topicAlbumId != null;
    final hideReadButton = isTopic && (displayData.topicWorkCount ?? 0) > 1;
    final shallowDenoised = widget.shallowDenoiseKeys.contains(
      '${displayData.sourceKey}@${displayData.id}',
    );
    final displayTitle =
        (isTopic &&
            displayData.topicTitle != null &&
            displayData.topicTitle!.isNotEmpty)
        ? displayData.topicTitle!
        : displayData.title;
    final groupName = displayData.groupName;
    final chapterText = displayData.chapterText;
    final progressText = shallowDenoised ? null : displayData.progressText;
    final infoParts = isTopic
        ? <String>[
            if (displayData.followBadgeText != null &&
                displayData.followBadgeText!.isNotEmpty)
              displayData.followBadgeText!,
            if (displayData.topicStatsSummary != null &&
                displayData.topicStatsSummary!.isNotEmpty)
              displayData.topicStatsSummary!,
          ]
        : <String>[
            if (groupName != null && groupName.isNotEmpty) groupName,
            if (chapterText != null && chapterText.isNotEmpty) chapterText,
            if (progressText != null && progressText.isNotEmpty) progressText,
          ];
    final metaString = infoParts.join(' · ');

    Widget topicCapsule() => Container(
      key: const ValueKey('core_reading_topic_capsule'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white24, width: 0.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.auto_stories_outlined,
            size: 16,
            color: Colors.white,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'View topic'.tl,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );

    final sourceName =
        ComicSource.find(displayData.sourceKey)?.name ??
        (displayData.sourceKey == 'local' ? 'Local'.tl : displayData.sourceKey);

    final coverHeight = coreReadingHeroCoverHeight(
      availableWidth,
      tier: widget.heightTier,
      viewportHeight: widget.viewportHeight,
    );
    final coverAspectRatio = availableWidth > 0
        ? availableWidth / coverHeight
        : 16 / 10;
    // Overlay budget: short cover (narrow pane) or large text
    // scaler made source+title+meta+progress taller than the
    // cover (bottom overflow). Drop extras, keep the title.
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final showOverlayExtras = coverHeight >= 110 && textScale <= 1.3;

    final effectiveLayout = resolveEffectiveSingleCoverLayout(
      configured: widget.singleCoverLayout,
      isMultiCoverActive: widget.multiCover,
      availableWidth: availableWidth,
    );
    var isPortrait = effectiveLayout == HeroSingleCoverLayout.portraitSplit;
    var isPoster = effectiveLayout == HeroSingleCoverLayout.centeredPoster;
    final coverWidget =
        (coverProvider != null &&
            widget.multiCover &&
            widget.auxCoverProviders.any((e) => e != null))
        ? MultiCoverKenBurns(
            // Stable across comics AND cover->first-page
            // swap: same controller, continuous camera.
            key: const ValueKey('hero_multi_cover'),
            enabled: kenBurns && displayReady,
            style: kenBurnsStyle,
            variant: kenBurnsVariant,
            nextVariant: widget.kenBurnsNextVariant,
            providers:
                widget.multiCoverLayout == MultiCoverLayoutMode.centeredPeek
                ? [
                    // Fixed 4 slots [prev, curr, next1,
                    // next2] for count 2 and 3 alike;
                    // tileFraction still sets the width.
                    widget.prevCoverProvider ?? coverProvider,
                    coverProvider,
                    (widget.auxCoverProviders.isNotEmpty
                            ? widget.auxCoverProviders[0]
                            : null) ??
                        coverProvider,
                    (widget.auxCoverProviders.length > 1
                            ? widget.auxCoverProviders[1]
                            : null) ??
                        coverProvider,
                  ]
                : [
                    coverProvider,
                    for (final aux in widget.auxCoverProviders)
                      aux ?? coverProvider,
                  ],
            layoutMode: widget.multiCoverLayout,
            breathingIntensity: widget.multiCoverBreathingIntensity,
            sideDim: widget.multiCoverSideDim,
            // Left-aligned 7b band: tile0 main at x=0,
            // tile1 preview right. count>=3 -> tile
            // 60% (main 52.8-57.6% visible), count==2
            // -> 72% (main 63.4-69.1%). Storage count
            // stays aux/buffer count; meaning unchanged.
            tileFraction: widget.multiCoverCount >= 3 ? 0.60 : 0.72,
            rhythmPreset: widget.multiCoverRhythm,
            speed: kenBurnsSpeed,
            breathing: widget.kenBurnsBreathing,
            cacheWidth: CoreReadingKenBurns.decodeWidthFor(
              coreReadingHeroCoverSize(
                availableWidth,
                tier: widget.heightTier,
                viewportHeight: widget.viewportHeight,
              ),
              MediaQuery.devicePixelRatioOf(context),
              // Band max scale is 1.14 (strong); 1.15x decode
              // keeps headroom for cover-crop/DPR
              // bucketing without the old 2.35x cost.
              scale: 1.15,
            ),
            onSweepComplete: widget.onKenBurnsSweepComplete,
            cycleResetSignal: widget.cycleResetSignal,
            onCoverageComplete: widget.onMultiCoverageComplete,
            autoHandoff: widget.multiAutoHandoff,
            handoffSignal: widget.multiHandoffSignal,
            fullScan: widget.kenBurnsFullScan,
            handoffCap: widget.multiHandoffCap,
          )
        : coverProvider != null && widget.isMultiCoverFallback
        ? ColoredBox(
            key: const ValueKey('hero_narrow_fallback_cover'),
            color: scheme.surfaceContainerHigh,
            child: AnimatedImage(
              image: coverProvider,
              cacheWidth: CoreReadingKenBurns.decodeWidthFor(
                coreReadingHeroCoverSize(
                  availableWidth,
                  tier: widget.heightTier,
                  viewportHeight: widget.viewportHeight,
                ),
                MediaQuery.devicePixelRatioOf(context),
                scale: 1.0,
              ),
              fit: BoxFit.contain,
              filterQuality: FilterQuality.low,
              alignment: Alignment.center,
              width: double.infinity,
              height: double.infinity,
            ),
          )
        : coverProvider != null
        ? CoreReadingKenBurns(
            // Fresh sweep state when swapping cover ->
            // first-page image (starts only once loaded).
            key: ValueKey('hero_kb_${_keyFor(_firstImage != null)}'),
            enabled: kenBurns && displayReady,
            style: kenBurnsStyle,
            speed: kenBurnsSpeed,
            breathing: widget.kenBurnsBreathing,
            variant: kenBurnsVariant,
            fullScan: widget.kenBurnsFullScan,
            onSweepComplete: widget.onKenBurnsSweepComplete == null
                ? null
                : () => widget.onKenBurnsSweepComplete?.call(),
            onCoverageComplete: widget.onCoverageComplete,
            // Aspect from the same ResizeImage decode
            // that is precached/rendered, never a
            // separate full-size decode.
            imageProvider: ResizeImage.resizeIfNeeded(
              _cacheWidth(context),
              null,
              coverProvider,
            ),
            child: AnimatedImage(
              image: coverProvider,
              // Decode at viewport x DPR x max Ken Burns
              // scale so the zoomed cover stays sharp;
              // ResizeImage key keeps this apart from
              // small list-thumbnail decodes.
              cacheWidth: CoreReadingKenBurns.decodeWidthFor(
                coreReadingHeroCoverSize(
                  availableWidth,
                  tier: widget.heightTier,
                ),
                MediaQuery.devicePixelRatioOf(context),
              ),
              fit: BoxFit.cover,
              // Bilinear only during Ken Burns: medium
              // (mipmap) sampling pays mipmap generation
              // when a new cover region first reaches
              // the edge.
              filterQuality: FilterQuality.low,
              alignment: Alignment.center,
              width: double.infinity,
              height: double.infinity,
            ),
          )
        : Container(
            color: scheme.surfaceContainerHigh,
            child: Center(
              child: Icon(
                Icons.image_outlined,
                size: 40,
                color: scheme.onSurfaceVariant,
              ),
            ),
          );

    // Topic / follow hero style (HomeWeightsAndHeroStyle-1):
    // only topic or follow-change cards activate it; ordinary
    // single comics keep the existing rendering untouched.
    final hasFollowChange =
        (displayData.followBadgeText?.isNotEmpty ?? false) ||
        displayData.followChangeLines.isNotEmpty ||
        displayData.followNewChapters.isNotEmpty;
    final topicStyleEligible = isTopic || hasFollowChange;
    final resolvedTopicStyle = !topicStyleEligible
        ? HeroTopicCardStyle.classic
        : switch (widget.topicCardStyle) {
            HeroTopicCardStyle.auto =>
              (isTopic &&
                      (displayData.topicWorkCount ?? 0) > 1 &&
                      displayData.topicPreviewCovers.length >= 2)
                  ? HeroTopicCardStyle.magazineSlanted
                  : ((isTopic && (displayData.topicWorkCount ?? 0) <= 1) ||
                        hasFollowChange)
                  ? HeroTopicCardStyle.splitInfo
                  : HeroTopicCardStyle.classic,
            HeroTopicCardStyle.magazineSlanted ||
            HeroTopicCardStyle.verticalSliceStrip =>
              displayData.topicPreviewCovers.length >= 2
                  ? widget.topicCardStyle
                  : HeroTopicCardStyle.classic,
            _ => widget.topicCardStyle,
          };
    final isTopicStrip =
        resolvedTopicStyle == HeroTopicCardStyle.magazineSlanted ||
        resolvedTopicStyle == HeroTopicCardStyle.verticalSliceStrip;
    final isSplitInfo = resolvedTopicStyle == HeroTopicCardStyle.splitInfo;
    if (isTopicStrip || isSplitInfo) {
      isPortrait = false;
      isPoster = false;
    }

    Widget topicStrip() {
      final covers = displayData.topicPreviewCovers;
      Widget thumb(int i, double w) => TopicCoverThumb(
        cover: covers[i].cover,
        memberKey: covers[i].memberKey,
        decodeWidth: w,
      );
      final placeholder = Container(color: scheme.surfaceContainerHigh);
      return resolvedTopicStyle == HeroTopicCardStyle.magazineSlanted
          ? MagazineSlantedCoverStrip(
              key: const ValueKey('core_reading_topic_slanted_strip'),
              height: coverHeight,
              itemCount: covers.length,
              emptyPlaceholder: placeholder,
              sliceWeights: displayData.topicSliceWeights,
              itemBuilder: (_, i, w) => thumb(i, w),
            )
          : TopicVerticalSliceStrip(
              key: const ValueKey('core_reading_topic_vertical_strip'),
              height: coverHeight,
              itemCount: covers.length,
              emptyPlaceholder: placeholder,
              sliceWeights: displayData.topicSliceWeights,
              itemBuilder: (_, i, w) => thumb(i, w),
            );
    }

    Widget splitInfoLayout() {
      // PrePushPolish: light capsules; cover keeps a healthy
      // ~0.64-0.75 ratio (narrow 360px: ~159 wide, top row
      // capped at coverWidth/0.66); narrow right column is
      // slim and tags sink to the bottom full-width block.
      final compact = coverHeight < 240;
      final padding = compact ? 10.0 : 14.0;
      final innerWidth = availableWidth - padding * 2;
      final narrow = availableWidth < 440;
      var coverWidth = compact
          ? 74.0
          : narrow
          ? (innerWidth * 0.48).clamp(74.0, 176.0)
          : (innerWidth * 0.34).clamp(165.0, 216.0);
      final chapterCap = coverHeight >= 420
          ? 6
          : coverHeight >= 300
          ? 4
          : 2;
      final changeLineCap = coverHeight >= 420
          ? 3
          : compact
          ? 1
          : 2;
      final chapters = displayData.followNewChapters;
      final shownChapters = chapters.take(chapterCap).toList();
      final hiddenChapters = chapters.length - shownChapters.length;
      final author =
          (displayData.author != null && displayData.author!.trim().isNotEmpty)
          ? displayData.author!.trim()
          : null;
      final tagsBottom =
          narrow && coverHeight >= 300 && displayData.tags.isNotEmpty;
      final tagsRight =
          !narrow && coverHeight >= 300 && displayData.tags.isNotEmpty;
      final progressValue = shallowDenoised ? null : displayData.progressValue;
      final showProgress = progressValue != null && !hideReadButton;
      final showButton = !hideReadButton || widget.showTopicActionCapsule;
      final bottomReserve =
          16.0 +
          (tagsBottom ? 40.0 : 0) +
          (showProgress ? 42.0 : 0) +
          (shownChapters.isNotEmpty ? 46.0 : 0) +
          displayData.followChangeLines.take(changeLineCap).length * 24.0 +
          (showButton ? 64.0 : 0);
      var topHeight = compact
          ? coverHeight - padding * 2 - bottomReserve
          : (coverWidth / 0.66).clamp(
              120.0,
              (coverHeight - padding * 2 - bottomReserve).clamp(
                120.0,
                double.infinity,
              ),
            );
      if (!compact && topHeight < coverWidth / 0.85) {
        coverWidth = topHeight * 0.70;
      }
      if (compact) topHeight = topHeight.clamp(56.0, double.infinity);

      Widget coverBox() => ClipRRect(
        key: const ValueKey('core_reading_split_cover'),
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: coverWidth,
          height: double.infinity,
          child: coverProvider != null
              ? Image(
                  image: coverProvider,
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                  errorBuilder: (_, _, _) =>
                      Container(color: scheme.surfaceContainerHigh),
                )
              : Container(
                  color: scheme.surfaceContainerHigh,
                  child: Icon(
                    Icons.image_outlined,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
        ),
      );

      Widget chip(String label, {bool primary = false}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: primary
              ? scheme.primaryContainer
              : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: primary ? FontWeight.w600 : FontWeight.w500,
            color: primary
                ? scheme.onPrimaryContainer
                : scheme.onSurfaceVariant,
          ),
        ),
      );

      Widget tagsWrap() => Wrap(
        key: const ValueKey('core_reading_split_tags'),
        spacing: 6,
        runSpacing: 4,
        children: [for (final tag in displayData.tags.take(6)) chip(tag)],
      );

      Widget rightInfo() {
        final authorGroup = [
          if (author != null) author,
          if (groupName != null && groupName.isNotEmpty) groupName,
        ].join(' · ');
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            maxHeight: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (sourceName.isNotEmpty) chip(sourceName),
                    if (displayData.followBadgeText?.isNotEmpty ?? false)
                      chip(displayData.followBadgeText!, primary: true),
                  ],
                ),
                SizedBox(height: compact ? 4 : 8),
                _coreHomeCleanTitle(
                  displayTitle,
                  author: displayData.author,
                  tags: displayData.tags,
                  maxLines: 2,
                  style: TextStyle(
                    fontSize: coverHeight >= 420
                        ? 22
                        : compact
                        ? 16
                        : 18,
                    fontWeight: FontWeight.bold,
                    color: scheme.onSurface,
                  ),
                ),
                if (narrow) ...[
                  if (authorGroup.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      authorGroup,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (chapterText != null && chapterText.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      chapterText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ] else ...[
                  if (author != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (groupName != null && groupName.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      groupName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (!isTopic &&
                      chapterText != null &&
                      chapterText.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      chapterText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (isTopic && metaString.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      metaString,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (tagsRight) ...[const SizedBox(height: 8), tagsWrap()],
                ],
              ],
            ),
          ),
        );
      }

      Widget bottomBlock() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (tagsBottom) ...[tagsWrap(), const SizedBox(height: 8)],
          if (showProgress) ...[
            Row(
              children: [
                if (chapterText != null && chapterText.isNotEmpty) ...[
                  Flexible(
                    child: Text(
                      chapterText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: LinearProgressIndicator(
                    key: const ValueKey('core_reading_follow_progress'),
                    value: progressValue,
                    minHeight: 4,
                    backgroundColor: scheme.surfaceContainerHigh,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  displayData.progressText ??
                      '${(progressValue * 100).round()}%',
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            SizedBox(height: compact ? 6 : 10),
          ],
          if (shownChapters.isNotEmpty) ...[
            Wrap(
              key: const ValueKey('core_reading_follow_new_chapters'),
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final title in shownChapters) chip(title, primary: true),
                if (hiddenChapters > 0) chip('+$hiddenChapters'),
              ],
            ),
            SizedBox(height: compact ? 4 : 8),
          ],
          for (final line in displayData.followChangeLines.take(
            changeLineCap,
          )) ...[
            Text(
              line,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: scheme.primary,
              ),
            ),
            const SizedBox(height: 2),
          ],
          if (showButton) ...[
            SizedBox(height: compact ? 4 : 8),
            hideReadButton
                ? Align(alignment: Alignment.centerLeft, child: topicCapsule())
                : SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      key: const ValueKey('core_reading_read_button'),
                      style: FilledButton.styleFrom(
                        minimumSize: Size.fromHeight(compact ? 36 : 44),
                      ),
                      onPressed: onReadTap,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            displayData.hasProgress
                                ? Icons.menu_book_rounded
                                : Icons.play_arrow_rounded,
                            size: 18,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              buttonLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ],
        ],
      );

      return Container(
        key: const ValueKey('core_reading_split_info_card'),
        height: coverHeight,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [scheme.surfaceContainerHigh, scheme.surfaceContainer],
          ),
        ),
        padding: EdgeInsets.all(padding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: topHeight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  coverBox(),
                  SizedBox(width: compact ? 10 : 14),
                  Expanded(child: rightInfo()),
                ],
              ),
            ),
            const Spacer(),
            bottomBlock(),
          ],
        ),
      );
    }

    // Portrait split routes overlay meta into the right
    // info column (Stage 7C linkage): no cover capsule,
    // external placements keep rendering outside the card.
    final portraitAuthor =
        widget.metaShowAuthor &&
            displayData.author != null &&
            displayData.author!.trim().isNotEmpty
        ? displayData.author!.trim()
        : null;
    final portraitTags = widget.metaShowTags
        ? displayData.tags
              .map((t) => t.trim())
              .where((t) => t.isNotEmpty)
              .take(coverHeight < 260 ? 2 : 3)
              .toList()
        : const <String>[];
    final portraitDescription =
        widget.metaShowDescription &&
            displayData.description != null &&
            displayData.description!.trim().isNotEmpty
        ? displayData.description!.trim()
        : null;
    final showPortraitMeta =
        isPortrait &&
        widget.metaPlacement.isOverlay &&
        (portraitAuthor != null ||
            portraitTags.isNotEmpty ||
            portraitDescription != null);

    Widget bookmarkBadge() => Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
      ),
      child: const Icon(
        Icons.bookmark_outline_rounded,
        size: 18,
        color: Colors.white,
      ),
    );

    Widget portraitLayout() {
      final coverWidth = (coverHeight * 0.75).clamp(
        120.0,
        availableWidth * 0.52,
      );
      return Row(
        key: const ValueKey('hero_layout_portrait_split'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: coverWidth,
            height: coverHeight,
            child: Stack(
              fit: StackFit.expand,
              children: [
                coverWidget,
                if (availableWidth >= 220)
                  Positioned(top: 10, right: 10, child: bookmarkBadge()),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              // Align loosens height: pin it so the Expanded
              // upper area gets a tight budget (no overflow).
              child: SizedBox(
                height: coverHeight - 24,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: ClipRect(
                            child: OverflowBox(
                              alignment: Alignment.topLeft,
                              maxHeight: double.infinity,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (sourceName.isNotEmpty) ...[
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: scheme.surfaceContainerHigh,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        sourceName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: scheme.onSurfaceVariant,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                  ],
                                  _coreHomeCleanTitle(
                                    displayTitle,
                                    author: displayData.author,
                                    tags: displayData.tags,
                                    maxLines: 2,
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                      color: scheme.onSurface,
                                    ),
                                  ),
                                  if (showPortraitMeta) ...[
                                    const SizedBox(height: 6),
                                    Column(
                                      key: const ValueKey(
                                        'core_reading_hero_meta_slot',
                                      ),
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (portraitAuthor != null)
                                          Text(
                                            portraitAuthor,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                              color: scheme.onSurface,
                                            ),
                                          ),
                                        if (portraitTags.isNotEmpty) ...[
                                          if (portraitAuthor != null)
                                            const SizedBox(height: 5),
                                          Wrap(
                                            spacing: 5,
                                            runSpacing: 5,
                                            children: [
                                              for (final tag in portraitTags)
                                                Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 7,
                                                        vertical: 2.5,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: scheme
                                                        .surfaceContainerHigh,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          10,
                                                        ),
                                                  ),
                                                  child: Text(
                                                    tag,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      color: scheme.onSurface,
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ],
                                        if (portraitDescription != null) ...[
                                          if (portraitAuthor != null ||
                                              portraitTags.isNotEmpty)
                                            const SizedBox(height: 5),
                                          Text(
                                            portraitDescription,
                                            maxLines: coverHeight < 260 ? 1 : 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: scheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                  if (metaString.isNotEmpty) ...[
                                    const SizedBox(height: 5),
                                    Text(
                                      metaString,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (displayData.progressValue != null &&
                            !shallowDenoised &&
                            !hideReadButton) ...[
                          const SizedBox(height: 8),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              value: displayData.progressValue,
                              minHeight: 3,
                              backgroundColor: scheme.surfaceContainerHigh,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                scheme.primary,
                              ),
                            ),
                          ),
                        ],
                        if (!hideReadButton ||
                            widget.showTopicActionCapsule) ...[
                          const SizedBox(height: 10),
                          hideReadButton
                              ? topicCapsule()
                              : FilledButton(
                                  key: const ValueKey(
                                    'core_reading_read_button',
                                  ),
                                  onPressed: onReadTap,
                                  style: FilledButton.styleFrom(
                                    minimumSize: const Size(0, 40),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        displayData.hasProgress
                                            ? Icons.menu_book_rounded
                                            : Icons.play_arrow_rounded,
                                        size: 18,
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          buttonLabel,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            height: 1,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    Widget posterLayout() {
      final posterWidth = (coverHeight * 0.75).clamp(
        120.0,
        availableWidth - 48,
      );
      return Stack(
        key: const ValueKey('hero_layout_centered_poster'),
        fit: StackFit.expand,
        children: [
          if (coverProvider != null)
            Image(
              image: coverProvider,
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              errorBuilder: (_, _, _) =>
                  Container(color: scheme.surfaceContainerHigh),
            )
          else
            Container(color: scheme.surfaceContainerHigh),
          Container(color: Colors.black.withValues(alpha: 0.62)),
          Center(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.45),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(
                width: posterWidth,
                height: coverHeight - 16,
                child: coverWidget,
              ),
            ),
          ),
        ],
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      // Cover only: the read button lives on the cover's
      // bottom-right, so no row below steals Core Reading space.
      child: InkWell(
        onTap: onCoverTap,
        child: AspectRatio(
          aspectRatio: coverAspectRatio,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Cover / single-cover layout (Stage 8)
              if (isSplitInfo)
                splitInfoLayout()
              else if (isTopicStrip)
                topicStrip()
              else if (isPortrait)
                portraitLayout()
              else if (isPoster)
                posterLayout()
              else
                coverWidget,
              // Bottom gradient overlay for text contrast and readability
              if (!isPortrait && !isSplitInfo)
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.25, 1.0],
                        colors: [
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.88),
                        ],
                      ),
                    ),
                  ),
                ),

              // Bookmark icon badge on top-right
              if (!isPortrait && !isSplitInfo && availableWidth >= 220)
                Positioned(
                  top: 10,
                  right: 10,
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Icon(
                      Icons.bookmark_outline_rounded,
                      size: 18,
                      color: Colors.white,
                    ),
                  ),
                ),

              // Metadata slot (Stage 7C): displayData only,
              // pointer-transparent, hidden on narrow panes.
              if (!isPortrait &&
                  !isSplitInfo &&
                  widget.metaPlacement.isOverlay &&
                  availableWidth >= 200 &&
                  showOverlayExtras)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        12,
                        widget.metaPlacement ==
                                    HeroMetaPlacement.overlayTopRight &&
                                availableWidth >= 220
                            ? 48
                            : 12,
                        12,
                        76,
                      ),
                      child: Align(
                        alignment: switch (widget.metaPlacement) {
                          HeroMetaPlacement.overlayTopLeft => Alignment.topLeft,
                          HeroMetaPlacement.overlayTopCenter =>
                            Alignment.topCenter,
                          HeroMetaPlacement.overlayTopRight =>
                            Alignment.topRight,
                          HeroMetaPlacement.overlayCenterLeft =>
                            Alignment.centerLeft,
                          HeroMetaPlacement.overlayCenter => Alignment.center,
                          _ => Alignment.centerRight,
                        },
                        child: _HeroMetaSlot(
                          data: displayData,
                          placement: widget.metaPlacement,
                          showAuthor: widget.metaShowAuthor,
                          showTags: widget.metaShowTags,
                          showDescription: widget.metaShowDescription,
                          availableWidth: availableWidth,
                          external: false,
                        ),
                      ),
                    ),
                  ),
                ),

              // Overlaid information inside the cover
              if (!isPortrait && !isSplitInfo)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 16,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (sourceName.isNotEmpty &&
                                availableWidth >= 240 &&
                                showOverlayExtras) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2.5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.6),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: Colors.white30,
                                    width: 0.5,
                                  ),
                                ),
                                child: Text(
                                  sourceName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    color: Colors.white,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 5),
                            ],
                            _coreHomeCleanTitle(
                              displayTitle,
                              author: displayData.author,
                              tags: displayData.tags,
                              maxLines:
                                  (availableWidth < 280 || !showOverlayExtras)
                                  ? 1
                                  : 2,
                              style: TextStyle(
                                fontSize: availableWidth < 280 ? 14 : 16,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                                shadows: const [
                                  Shadow(
                                    blurRadius: 4,
                                    color: Colors.black87,
                                    offset: Offset(0, 1),
                                  ),
                                ],
                              ),
                            ),
                            if (metaString.isNotEmpty && showOverlayExtras) ...[
                              const SizedBox(height: 3),
                              Text(
                                metaString,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: availableWidth < 280 ? 11 : 12,
                                  color: Colors.white.withValues(alpha: 0.85),
                                  fontWeight: FontWeight.w400,
                                  shadows: const [
                                    Shadow(
                                      blurRadius: 3,
                                      color: Colors.black87,
                                      offset: Offset(0, 1),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            if (displayData.progressValue != null &&
                                !shallowDenoised &&
                                !hideReadButton &&
                                showOverlayExtras) ...[
                              const SizedBox(height: 6),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(2),
                                child: LinearProgressIndicator(
                                  value: displayData.progressValue,
                                  minHeight: 3,
                                  backgroundColor: Colors.white24,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    scheme.primary,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (availableWidth >= 80 &&
                          (!hideReadButton || widget.showTopicActionCapsule))
                        const SizedBox(width: 8),
                      // Start/Continue integrated on the cover,
                      // bottom-right, compact so the cover and
                      // title keep the space. Multi-work topic
                      // hides both button and capsule by default
                      // so stats keep the full row width.
                      if (availableWidth >= 80 &&
                          (!hideReadButton || widget.showTopicActionCapsule))
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: (availableWidth - 96).clamp(
                              40.0,
                              availableWidth < 280 ? 118.0 : 168.0,
                            ),
                          ),
                          child: hideReadButton
                              ? topicCapsule()
                              : FilledButton(
                                  key: const ValueKey(
                                    'core_reading_read_button',
                                  ),
                                  onPressed: onReadTap,
                                  style: FilledButton.styleFrom(
                                    minimumSize: Size(
                                      availableWidth < 140 ? 40 : 0,
                                      40,
                                    ),
                                    padding: EdgeInsets.symmetric(
                                      horizontal: availableWidth < 200 ? 8 : 14,
                                      vertical: 10,
                                    ),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: [
                                      Icon(
                                        displayData.hasProgress
                                            ? Icons.menu_book_rounded
                                            : Icons.play_arrow_rounded,
                                        size: availableWidth < 200 ? 16 : 18,
                                      ),
                                      if (availableWidth >= 140) ...[
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            buttonLabel,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: availableWidth < 200
                                                  ? 12
                                                  : 13.5,
                                              fontWeight: FontWeight.w600,
                                              height: 1,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeroMetaSlot extends StatelessWidget {
  const _HeroMetaSlot({
    required this.data,
    required this.placement,
    required this.showAuthor,
    required this.showTags,
    required this.showDescription,
    required this.availableWidth,
    required this.external,
  });

  final HeroDisplayData data;
  final HeroMetaPlacement placement;
  final bool showAuthor;
  final bool showTags;
  final bool showDescription;
  final double availableWidth;
  final bool external;

  String? get _author =>
      showAuthor && data.author != null && data.author!.trim().isNotEmpty
      ? data.author!.trim()
      : null;
  List<String> get _tags => showTags
      ? data.tags
            .map((t) => t.trim())
            .where((t) => t.isNotEmpty)
            .take(external ? 4 : 3)
            .toList()
      : const [];
  String? get _description =>
      showDescription &&
          data.description != null &&
          data.description!.trim().isNotEmpty
      ? data.description!.trim()
      : null;
  bool get hasContent =>
      _author != null || _tags.isNotEmpty || _description != null;

  @override
  Widget build(BuildContext context) {
    if (!hasContent) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final fg = external ? scheme.onSurface : Colors.white;
    final sub = external
        ? scheme.onSurfaceVariant
        : Colors.white.withValues(alpha: 0.88);
    return Container(
      key: const ValueKey('core_reading_hero_meta_slot'),
      width: external ? double.infinity : null,
      constraints: external
          ? const BoxConstraints()
          : BoxConstraints(
              maxWidth: (availableWidth * 0.62).clamp(120.0, 320.0),
            ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: external
            ? scheme.surfaceContainer
            : Colors.black.withValues(alpha: 0.58),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: external ? scheme.outlineVariant : Colors.white24,
          width: 0.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_author != null)
            Text(
              _author!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          if (_tags.isNotEmpty) ...[
            if (_author != null) const SizedBox(height: 5),
            Row(
              mainAxisSize: external ? MainAxisSize.max : MainAxisSize.min,
              children: [
                for (var i = 0; i < _tags.length; i++) ...[
                  if (i > 0) const SizedBox(width: 5),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: external
                            ? scheme.surfaceContainerHigh
                            : Colors.white.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        _tags[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: fg),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
          if (_description != null) ...[
            if (_author != null || _tags.isNotEmpty) const SizedBox(height: 5),
            Text(
              _description!,
              maxLines: external ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: sub),
            ),
          ],
        ],
      ),
    );
  }
}

class _RecentReadingShelf extends StatelessWidget {
  const _RecentReadingShelf({
    required this.items,
    this.titleOverrides = const {},
    this.scrollable = true,
    required this.onComicTap,
    this.topicLookup = const {},
    this.denoiseShallow = false,
    this.shallowDenoiseKeys = const {},
    this.topicTitleOf,
    this.onTopicTap,
  });

  final List<History> items;
  final Map<String, String> titleOverrides;
  final bool scrollable;
  final void Function(History history) onComicTap;

  /// In-memory comic -> topic reverse lookup (zero DB queries).
  final Map<String, ({TopicAlbum album, TopicWorkItem work})> topicLookup;
  final bool denoiseShallow;

  /// All shallow snapshot works (incl. orphan works in no
  /// album), keyed by work/member key.
  final Set<String> shallowDenoiseKeys;
  final String Function(TopicAlbum album)? topicTitleOf;
  final void Function(String albumId)? onTopicTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        // Collapsed/zero-width pane: no cards, and never a
        // cacheWidth <= 0 assertion from a 0-width card.
        if (!availableWidth.isFinite || availableWidth <= 0) {
          return const SizedBox.shrink();
        }
        const minCardWidth = 140.0;
        const maxCardWidth = 220.0;
        const spacing = 12.0;

        int visibleCount =
            ((availableWidth + spacing) / (minCardWidth + spacing)).floor();
        if (visibleCount < 1) visibleCount = 1;

        double cardWidth =
            ((availableWidth - (visibleCount - 1) * spacing) / visibleCount)
                .clamp(minCardWidth, maxCardWidth);

        if (availableWidth < minCardWidth) {
          cardWidth = availableWidth;
        }

        final displayItems = scrollable
            ? items
            : items.take(visibleCount).toList();

        final contentRow = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: displayItems.asMap().entries.map((entry) {
            final index = entry.key;
            final item = entry.value;
            final isLast = index == displayItems.length - 1;

            // Reading progress within the current chapter:
            double? chapterProgress;
            String progressPercentText = '';
            if (item.page > 0 && item.maxPage != null && item.maxPage! > 0) {
              chapterProgress = (item.page / item.maxPage!).clamp(0.0, 1.0);
              progressPercentText = '${(chapterProgress * 100).toInt()}%';
            } else if (item.page > 0) {
              progressPercentText = 'P. ${item.page}';
            }

            final comicKey = '${item.sourceKey}@${item.id}';
            final topicHit = topicLookup[comicKey];
            final shallowDenoised =
                denoiseShallow &&
                (shallowDenoiseKeys.contains(comicKey) ||
                    (topicHit != null && isShallowReadWork(topicHit.work)));
            if (shallowDenoised) {
              chapterProgress = null;
              progressPercentText = '';
            }
            final chapterLabel = shallowDenoised
                ? ''
                : item.subtitle.isNotEmpty
                ? item.subtitle
                : (item.ep > 0 ? 'Ch. ${item.ep}' : '');

            final metaParts = <String>[];
            if (chapterLabel.isNotEmpty) metaParts.add(chapterLabel);
            if (progressPercentText.isNotEmpty) {
              metaParts.add(progressPercentText);
            }
            final metaText = metaParts.join(' · ');

            final image = _coverProviderForHistory(item);

            return Padding(
              padding: EdgeInsets.only(right: isLast ? 0 : spacing),
              child: SizedBox(
                width: cardWidth,
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => onComicTap(item),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Wide landscape cover card with bottom progress bar
                      AspectRatio(
                        aspectRatio: 16 / 9,
                        child: Container(
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: scheme.outlineVariant,
                              width: 1,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (image != null)
                                AnimatedImage(
                                  image: image,
                                  // Bound decode to card size: full-res
                                  // shelf covers were a startup jank
                                  // and memory spike.
                                  cacheWidth: math.max(
                                    1,
                                    (cardWidth *
                                            MediaQuery.devicePixelRatioOf(
                                              context,
                                            ))
                                        .ceil(),
                                  ),
                                  fit: BoxFit.cover,
                                  alignment: Alignment.center,
                                  width: double.infinity,
                                  height: double.infinity,
                                )
                              else
                                Center(
                                  child: Icon(
                                    Icons.image_outlined,
                                    size: 24,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              if (chapterProgress != null)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  height: 4,
                                  child: LinearProgressIndicator(
                                    value: chapterProgress,
                                    backgroundColor: scheme
                                        .surfaceContainerHighest
                                        .withValues(alpha: 0.6),
                                    valueColor: AlwaysStoppedAnimation<Color>(
                                      scheme.primary,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      _coreHomeCleanTitle(
                        isPlaceholderComicTitle(
                              item.title,
                              comicId: item.id,
                              sourceKey: item.sourceKey,
                            )
                            ? (titleOverrides['${item.sourceKey}@${item.id}'] ??
                                  item.title)
                            : item.title,
                        maxLines: 1,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                      if (metaText.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          metaText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                      if (topicHit != null) ...[
                        const SizedBox(height: 4),
                        InkWell(
                          key: ValueKey('recent_reading_topic_$comicKey'),
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => onTopicTap?.call(topicHit.album.id),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: scheme.outlineVariant,
                                width: 0.5,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  topicKindIcon(topicHit.album.kind),
                                  size: 12,
                                  color: scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    topicTitleOf?.call(topicHit.album) ??
                                        topicHit.album.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          }).toList(),
        );

        return scrollable
            ? SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const AlwaysScrollableScrollPhysics(),
                child: contentRow,
              )
            : contentRow;
      },
    );
  }
}

class _LocalComicShelf extends StatelessWidget {
  const _LocalComicShelf({
    required this.items,
    this.density = LauncherLocalDensity.standard,
    required this.onComicTap,
  });

  final List<LocalComic> items;
  final LauncherLocalDensity density;
  final void Function(LocalComic comic) onComicTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        if (!availableWidth.isFinite || availableWidth <= 0) {
          return const SizedBox.shrink();
        }
        final isCompactDensity = density == LauncherLocalDensity.compact;
        final minCardWidth = isCompactDensity ? 76.0 : 92.0;
        final maxCardWidth = isCompactDensity ? 104.0 : 130.0;
        final spacing = isCompactDensity ? 8.0 : 10.0;

        int visibleCount =
            ((availableWidth + spacing) / (minCardWidth + spacing)).floor();
        if (visibleCount < 1) visibleCount = 1;

        double cardWidth =
            ((availableWidth - (visibleCount - 1) * spacing) / visibleCount)
                .clamp(minCardWidth, maxCardWidth);

        if (availableWidth < minCardWidth) {
          cardWidth = availableWidth;
        }

        final displayItems = items;

        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const AlwaysScrollableScrollPhysics(),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: displayItems.asMap().entries.map((entry) {
              final index = entry.key;
              final item = entry.value;
              final isLast = index == displayItems.length - 1;

              final image = item.cover.isNotEmpty
                  ? LocalComicImageProvider(item)
                  : null;

              return Padding(
                padding: EdgeInsets.only(right: isLast ? 0 : spacing),
                child: SizedBox(
                  width: cardWidth,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => onComicTap(item),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AspectRatio(
                          aspectRatio: 3 / 4,
                          child: Container(
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: scheme.outlineVariant,
                                width: 1,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: image != null
                                ? AnimatedImage(
                                    image: image,
                                    cacheWidth: math.max(
                                      1,
                                      (cardWidth *
                                              MediaQuery.devicePixelRatioOf(
                                                context,
                                              ))
                                          .ceil(),
                                    ),
                                    fit: BoxFit.cover,
                                    alignment: Alignment.center,
                                    width: double.infinity,
                                    height: double.infinity,
                                  )
                                : Center(
                                    child: Icon(
                                      Icons.image_outlined,
                                      size: 24,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        _coreHomeCleanTitle(
                          item.title,
                          maxLines: 1,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: scheme.onSurface,
                                fontWeight: FontWeight.w500,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        );
      },
    );
  }
}

class _EmptyShelf extends StatelessWidget {
  const _EmptyShelf({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant, width: 1),
      ),
      child: Text(
        label,
        style: Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
      ),
    );
  }
}

ImageProvider? _coverProviderForHistory(History history) {
  if (history.cover.isEmpty) {
    return null;
  }
  if (history.type == ComicType.local) {
    final localComic = LocalManager().find(history.id, ComicType.local);
    if (localComic != null && localComic.cover.isNotEmpty) {
      return LocalComicImageProvider(localComic);
    }
    return null;
  }
  return HistoryImageProvider(history);
}

class _AuxiliaryWidgetsRegion extends StatefulWidget {
  const _AuxiliaryWidgetsRegion({
    required this.config,
    required this.isCompact,
    this.independentRightColumn = false,
  });

  final LauncherHomeConfig config;
  final bool isCompact;

  /// Independent right column (rightPane / smart wide):
  /// hidden degrades to folded so the column is not blank.
  final bool independentRightColumn;

  @visibleForTesting
  static int queryWeeklyReadingSeconds(Database db, {DateTime? testNow}) =>
      _AuxiliaryWidgetsRegionState.queryWeeklyReadingSeconds(
        db,
        testNow: testNow,
      );

  @override
  State<_AuxiliaryWidgetsRegion> createState() =>
      _AuxiliaryWidgetsRegionState();
}

class _AuxiliaryWidgetsRegionState extends State<_AuxiliaryWidgetsRegion> {
  bool _sessionExpanded = false;
  LauncherHomeConfig get config => widget.config;
  bool get isCompact => widget.isCompact;

  static const List<_RecentUpdate> _updates = [
    _RecentUpdate('Today', 'Completed chapter 12 of Ink & Moss'),
    _RecentUpdate('Yesterday', 'Finished The Quiet Garden vol. 7'),
  ];

  static const List<_AppEntry> _apps = [
    _AppEntry('Downloads', Icons.download_rounded),
    _AppEntry('Pictures', Icons.photo_library_rounded),
    _AppEntry('App', Icons.apps_rounded),
  ];

  static String _formatWeeklyReadingTime(int totalSeconds) {
    if (totalSeconds <= 0) return '0h';
    final totalHours = totalSeconds / 3600.0;
    if (totalHours >= 1) {
      return '${totalHours.toStringAsFixed(1)}h';
    }
    final totalMinutes = (totalSeconds / 60).round();
    return totalMinutes > 0 ? '${totalMinutes}m' : '0h';
  }

  static int _getCurrentWeekReadingSeconds([
    Database? testDb,
    DateTime? testNow,
  ]) {
    try {
      final db = testDb ?? LocalManager().db;
      return queryWeeklyReadingSeconds(db, testNow: testNow);
    } catch (_) {
      return 0;
    }
  }

  /// Queries the total seconds read in the current calendar week from the given database.
  @visibleForTesting
  static int queryWeeklyReadingSeconds(Database db, {DateTime? testNow}) {
    final now = testNow ?? DateTime.now();
    final weekStart = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(Duration(days: now.weekday - 1));
    final rows = db.select(
      'SELECT COALESCE(SUM(seconds), 0) AS total_seconds FROM reading_sessions WHERE last_read_at >= ?;',
      [
        DateTime(
          weekStart.year,
          weekStart.month,
          weekStart.day,
        ).millisecondsSinceEpoch,
      ],
    );
    if (rows.isEmpty) return 0;
    final value = rows.first['total_seconds'];
    if (value is int) return value;
    if (value is num) return value.toInt();
    return 0;
  }

  void _showPreviewMessage(BuildContext context) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Preview mode: this app entry is not connected yet.'.tl),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mode = config.auxiliaryInfoMode;
    if (mode == AuxiliaryInfoMode.hidden && !widget.independentRightColumn) {
      return const SizedBox.shrink(key: ValueKey('auxiliary_info_hidden'));
    }
    final folded =
        (mode == AuxiliaryInfoMode.folded ||
            mode == AuxiliaryInfoMode.hidden) &&
        !_sessionExpanded;
    if (folded) {
      return _RegionCard(
        child: InkWell(
          key: const ValueKey('auxiliary_info_folded'),
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() => _sessionExpanded = true),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Auxiliary Information'.tl,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(
                      context,
                    ).textTheme.titleMedium?.copyWith(color: scheme.onSurface),
                  ),
                ),
                const Icon(Icons.expand_more),
              ],
            ),
          ),
        ),
      );
    }
    final weeklyReadingSeconds = _getCurrentWeekReadingSeconds();

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        // Region availableWidth responsive mode definitions:
        // Mode A: availableWidth >= 340dp
        // Mode B: availableWidth >= 200dp && availableWidth < 340dp
        // Mode C: availableWidth < 200dp
        final isModeC = availableWidth < 200;
        final isModeB = availableWidth >= 200 && availableWidth < 340;

        return _RegionCard(
          title: 'Auxiliary Information'.tl,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _SectionHeader(
                title: 'Reading Stats'.tl,
                trailing: isModeC
                    ? null
                    : Text(
                        'This week'.tl,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: EdgeInsets.symmetric(
                  vertical: isModeC ? 10 : (isModeB ? 14 : 18),
                  horizontal: isModeC ? 10 : 16,
                ),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: scheme.outlineVariant, width: 1),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _formatWeeklyReadingTime(weeklyReadingSeconds),
                      style:
                          (isModeC
                                  ? Theme.of(context).textTheme.titleLarge
                                  : isModeB
                                  ? Theme.of(context).textTheme.headlineMedium
                                  : Theme.of(context).textTheme.displaySmall)
                              ?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: scheme.onSurface,
                              ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isModeC ? 'This week' : 'This week reading time',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              _SectionHeader(title: 'Recent Activity'.tl),
              const SizedBox(height: 10),
              ..._updates.asMap().entries.map((entry) {
                final index = entry.key;
                final update = entry.value;
                return Padding(
                  padding: EdgeInsets.only(
                    bottom: index == _updates.length - 1 ? 0 : 10,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            margin: const EdgeInsets.only(top: 6),
                            decoration: BoxDecoration(
                              color: scheme.onSurface,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (!isModeC) ...[
                                  Text(
                                    update.when,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                  const SizedBox(height: 2),
                                ],
                                Text(
                                  update.summary,
                                  maxLines: isModeC ? 2 : 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: scheme.onSurface),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (index != _updates.length - 1)
                        Container(
                          height: 1,
                          margin: const EdgeInsets.only(top: 8),
                          color: Theme.of(context).dividerColor,
                        ),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 18),
              _SectionHeader(title: 'Quick Access'.tl),
              const SizedBox(height: 10),
              Builder(
                builder: (context) {
                  final media = MediaQuery.sizeOf(context);
                  final isVerticalQuickAccess =
                      availableWidth < 340 || media.height < 550;

                  VoidCallback getOnTap(String name) {
                    switch (name) {
                      case 'Downloads':
                        return () => context.to(() => const DownloadingPage());
                      case 'Pictures':
                        return () =>
                            context.to(() => const ImageFavoritesPage());
                      case 'App':
                      default:
                        return () => _showPreviewMessage(context);
                    }
                  }

                  if (isVerticalQuickAccess) {
                    return Column(
                      children: _apps.map((app) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: getOnTap(app.name),
                            child: Container(
                              padding: EdgeInsets.symmetric(
                                horizontal: isModeC ? 8 : 12,
                                vertical: isModeC ? 6 : 8,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainer,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: scheme.outlineVariant,
                                  width: 1,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    app.icon,
                                    size: isModeC ? 18 : 20,
                                    color: scheme.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      app.name.tl,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                            color: scheme.onSurface,
                                            fontWeight: FontWeight.w600,
                                            fontSize: isModeC ? 12 : null,
                                          ),
                                    ),
                                  ),
                                  if (!isModeC)
                                    Icon(
                                      Icons.chevron_right,
                                      size: 18,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    );
                  }

                  return Row(
                    children: _apps.map((app) {
                      return Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: getOnTap(app.name),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: scheme.surfaceContainer,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: scheme.outlineVariant,
                                      width: 1,
                                    ),
                                  ),
                                  child: Icon(
                                    app.icon,
                                    size: 22,
                                    color: scheme.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  app.name.tl,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(color: scheme.onSurface),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

class _RecentUpdate {
  const _RecentUpdate(this.when, this.summary);

  final String when;
  final String summary;
}

class _AppEntry {
  const _AppEntry(this.name, this.icon);

  final String name;
  final IconData icon;
}

Widget _buildViewAllButton(BuildContext context, VoidCallback onTap) {
  final scheme = Theme.of(context).colorScheme;
  return InkWell(
    borderRadius: BorderRadius.circular(6),
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              "View all".tl,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 2),
          Icon(
            Icons.arrow_forward_ios_rounded,
            size: 10,
            color: scheme.onSurfaceVariant,
          ),
        ],
      ),
    ),
  );
}

Future<void> _openSecondaryPage(BuildContext context, Widget page) {
  return Navigator.of(context).push(AppPageRoute(builder: (_) => page));
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Title + trailing (View all) cannot both fit a tiny
        // pane: the trailing icon alone overflowed. Title wins.
        final showTrailing = trailing != null && constraints.maxWidth >= 180;
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ),
            if (showTrailing) ...[
              const SizedBox(width: 8),
              Flexible(child: trailing!),
            ],
          ],
        );
      },
    );
  }
}

class _RegionCard extends StatelessWidget {
  const _RegionCard({this.title, required this.child});

  /// Null hides the header row entirely (cover gets the space).
  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant, width: 1),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title != null) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(color: scheme.onSurface),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              child,
            ],
          );
        },
      ),
    );
  }
}
