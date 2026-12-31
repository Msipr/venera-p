import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:photo_view/photo_view.dart';
import 'package:shimmer_animation/shimmer_animation.dart';
import 'package:sliver_tools/sliver_tools.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/horizontal_action_scroll.dart';
import 'package:venera/components/rich_comment_content.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/dual_pane_layout.dart';
import 'package:venera/foundation/theme_system.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/components/ken_burns.dart';
import 'package:venera/foundation/comic_background.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/consts.dart';
import 'package:venera/foundation/event_manager.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/app_page_route.dart';
import 'package:venera/foundation/image_provider/cached_image.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/local_comic_details.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/tag_mapping.dart';
import 'package:venera/network/download.dart';
import 'package:venera/network/cache.dart';
import 'package:venera/pages/favorites/favorites_page.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';
import 'package:venera/pages/comic_details_page/comic_comments_hub.dart';
import 'package:venera/pages/reading_timeline/widgets/timeline_ui_helpers.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/foundation/topic/follow_update_store.dart';
import 'package:venera/pages/topic_add_dialog.dart';
import 'package:venera/pages/topic_alias_dialog.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/foundation/tab_router.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/pages/settings/storage/storage_content_detail_page.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/utils/file_type.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/tags_translation.dart';
import 'package:venera/utils/translations.dart';
import 'dart:math' as math;
import 'package:venera/pages/comic_details_page/xgrid_background.dart';

part 'comments_page.dart';

part 'chapters.dart';

part 'thumbnails.dart';

part 'favorite.dart';

part 'comments_preview.dart';

part 'actions.dart';

part 'cover_viewer.dart';

part 'background_settings_dialog.dart';

class ComicPage extends StatefulWidget {
  const ComicPage({
    super.key,
    required this.id,
    required this.sourceKey,
    this.cover,
    this.title,
    this.heroID,
  });

  final String id;

  final String sourceKey;

  final String? cover;

  final String? title;

  final int? heroID;

  @override
  State<ComicPage> createState() => _ComicPageState();
}

class _ComicPageState extends LoadingState<ComicPage, ComicDetails>
    with _ComicPageActions {
  @override
  History? history;

  bool showAppbarTitle = false;

  var scrollController = ScrollController();
  var rightScrollController = ScrollController();

  bool isDownloaded = false;
  bool _instantSnapshot = false;
  bool _snapshotRefreshing = false;

  bool showFAB = false;
  String? _followStateKey;
  bool _followStateValue = false;
  String? _localOnlyFollowKey;
  bool _localOnlyFollowValue = false;

  bool _isLocalOnlyFollowComic(ComicDetails comic) {
    final key = '${comic.sourceKey}@${comic.comicId}';
    if (_localOnlyFollowKey == key) return _localOnlyFollowValue;
    var value = false;
    try {
      final scope = TopicRepository().loadScope();
      value = scope.followConfig.networkCheckDisabledWorkKeys.contains(key);
    } catch (_) {}
    _localOnlyFollowKey = key;
    _localOnlyFollowValue = value;
    return value;
  }

  bool _isFollowedComic(ComicDetails comic) {
    final key = '${comic.sourceKey}@${comic.comicId}';
    if (_followStateKey == key) return _followStateValue;
    var value = false;
    try {
      final repo = TopicRepository();
      final scope = repo.loadScope();
      if (scope.followConfig.followedWorkKeys.contains(key)) {
        value = true;
      } else if (scope.followConfig.followedTopicIds.isNotEmpty) {
        final snap = repo.loadTopicSnapshot(scopeOverride: scope);
        value = isWorkCurrentlyFollowed(
          workKey: key,
          albums: [
            ...snap.customAlbums,
            ...snap.autoAlbums,
            ...snap.smartAlbums,
          ],
          config: scope.followConfig,
        );
      }
    } catch (_) {}
    _followStateKey = key;
    _followStateValue = value;
    return value;
  }

  void _toggleFollowComic(ComicDetails comic) {
    final key = '${comic.sourceKey}@${comic.comicId}';
    try {
      final repo = TopicRepository();
      final scope = repo.loadScope();
      List<TopicAlbum> albums = const [];
      Set<String> aliases = {key};
      try {
        final snap = repo.loadTopicSnapshot(scopeOverride: scope);
        albums = [
          ...snap.customAlbums,
          ...snap.autoAlbums,
          ...snap.smartAlbums,
        ];
        for (final w in snap.works) {
          if (w.workKey == key || w.memberKeys.contains(key)) {
            aliases
              ..add(w.workKey)
              ..addAll(w.memberKeys);
          }
        }
      } catch (_) {}
      final follow = !_isFollowedComic(comic);
      final config = toggleSingleWorkFollow(
        workKey: key,
        albums: albums,
        config: scope.followConfig,
        follow: follow,
      );
      repo.saveScope(scope.copyWith(followConfig: config));
      if (follow && App.isInitialized && App.dataPath.isNotEmpty) {
        try {
          final policy = resolveEffectiveFollowPolicy(
            config,
            sourceKey: comic.sourceKey,
            workKey: key,
            aliases: aliases,
          );
          FollowUpdateStore().recordObservation(
            sourceKey: comic.sourceKey,
            comicId: comic.comicId,
            title: comic.title,
            cover: comic.cover,
            updateTime: comic.updateTime ?? comic.findUpdateTime(),
            uploadTime: comic.uploadTime,
            maxPage: comic.maxPage,
            chapters: extractFollowChapters(comic.chapters),
            chaptersKnown: comic.chapters != null,
            detectChapters: policy.enabled && policy.detectChapters,
            detectPages: policy.enabled && policy.detectPages,
            detectUpdateTime: policy.enabled && policy.detectUpdateTime,
            ignoredChapterGroups: policy.ignoredChapterGroups,
            nowMs: DateTime.now().millisecondsSinceEpoch,
          );
        } catch (_) {}
      }
      setState(() {
        _followStateKey = key;
        _followStateValue = follow;
        if (!follow) {
          _localOnlyFollowKey = key;
          _localOnlyFollowValue = false;
        }
      });
    } catch (_) {}
  }

  void _toggleLocalOnlyFollow(ComicDetails comic) {
    final key = '${comic.sourceKey}@${comic.comicId}';
    try {
      final repo = TopicRepository();
      final scope = repo.loadScope();
      final disabled = scope.followConfig.networkCheckDisabledWorkKeys.contains(
        key,
      );
      final config = toggleWorkNetworkCheckDisabled(
        workKey: key,
        config: scope.followConfig,
        disabled: !disabled,
      );
      repo.saveScope(scope.copyWith(followConfig: config));
      if (!disabled && App.isInitialized && App.dataPath.isNotEmpty) {
        try {
          final aliases = <String>{key};
          for (final g in repo.loadAliasGroups()) {
            if (g.members.contains(key)) {
              aliases
                ..add(g.id)
                ..addAll(g.members);
            }
          }
          final policy = resolveEffectiveFollowPolicy(
            config,
            sourceKey: comic.sourceKey,
            workKey: key,
            aliases: aliases,
          );
          FollowUpdateStore().recordObservation(
            sourceKey: comic.sourceKey,
            comicId: comic.comicId,
            title: comic.title,
            cover: comic.cover,
            updateTime: comic.updateTime ?? comic.findUpdateTime(),
            uploadTime: comic.uploadTime,
            maxPage: comic.maxPage,
            chapters: extractFollowChapters(comic.chapters),
            chaptersKnown: comic.chapters != null,
            detectChapters: policy.enabled && policy.detectChapters,
            detectPages: policy.enabled && policy.detectPages,
            detectUpdateTime: policy.enabled && policy.detectUpdateTime,
            ignoredChapterGroups: policy.ignoredChapterGroups,
            nowMs: DateTime.now().millisecondsSinceEpoch,
          );
        } catch (_) {}
      }
      setState(() {
        _followStateKey = key;
        _followStateValue = true;
        _localOnlyFollowKey = key;
        _localOnlyFollowValue = !disabled;
      });
      context.showMessage(
        message: !disabled
            ? 'Only local catch-up (no network check)'.tl
            : 'Following'.tl,
      );
    } catch (_) {}
  }

  Future<void> _openComicFollowPolicyDialog(ComicDetails comic) async {
    final key = '${comic.sourceKey}@${comic.comicId}';
    try {
      final repo = TopicRepository();
      final scope = repo.loadScope();
      List<TopicAlbum> albums = const [];
      final aliases = <String>{key};
      try {
        final snap = repo.loadTopicSnapshot(scopeOverride: scope);
        albums = [
          ...snap.customAlbums,
          ...snap.autoAlbums,
          ...snap.smartAlbums,
        ];
        for (final w in snap.works) {
          if (w.workKey == key || w.memberKeys.contains(key)) {
            aliases
              ..add(w.workKey)
              ..addAll(w.memberKeys);
          }
        }
      } catch (_) {}
      var chapterGroups = <String>[
        if (comic.chapters?.isGrouped == true)
          for (final g in comic.chapters!.groups)
            if (g.trim().isNotEmpty) g.trim(),
      ];
      if (chapterGroups.isEmpty && App.isInitialized && App.dataPath.isNotEmpty) {
        try {
          final snap = FollowUpdateStore().getWorkSnapshot(
            comic.sourceKey,
            comic.comicId,
          );
          if (snap != null) {
            final seen = <String>{};
            chapterGroups = [
              for (final c in snap.chapters)
                if (c.group.trim().isNotEmpty && seen.add(c.group.trim()))
                  c.group.trim(),
            ];
          }
        } catch (_) {}
      }
      final updated = await showComicFollowPolicyDialog(
        context,
        workKey: key,
        comicTitle: comic.title,
        config: scope.followConfig,
        albums: albums,
        aliases: aliases,
        chapterGroups: chapterGroups,
      );
      if (updated == null) return;
      final latestScope = repo.loadScope();
      repo.saveScope(latestScope.copyWith(followConfig: updated));
      final followed =
          aliases.any(updated.followedWorkKeys.contains) ||
          isWorkCurrentlyFollowed(
            workKey: key,
            albums: albums,
            config: updated,
          );
      final localOnly =
          followed && aliases.any(updated.networkCheckDisabledWorkKeys.contains);
      if (followed && App.isInitialized && App.dataPath.isNotEmpty) {
        try {
          final policy = resolveEffectiveFollowPolicy(
            updated,
            sourceKey: comic.sourceKey,
            workKey: key,
            aliases: aliases,
          );
          FollowUpdateStore().recordObservation(
            sourceKey: comic.sourceKey,
            comicId: comic.comicId,
            title: comic.title,
            cover: comic.cover,
            updateTime: comic.updateTime ?? comic.findUpdateTime(),
            uploadTime: comic.uploadTime,
            maxPage: comic.maxPage,
            chapters: extractFollowChapters(comic.chapters),
            chaptersKnown: comic.chapters != null,
            detectChapters: policy.enabled && policy.detectChapters,
            detectPages: policy.enabled && policy.detectPages,
            detectUpdateTime: policy.enabled && policy.detectUpdateTime,
            ignoredChapterGroups: policy.ignoredChapterGroups,
            nowMs: DateTime.now().millisecondsSinceEpoch,
          );
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _followStateKey = key;
        _followStateValue = followed;
        _localOnlyFollowKey = key;
        _localOnlyFollowValue = localOnly;
      });
    } catch (_) {}
  }

  Widget _followActionButton(ComicDetails comic, Color? color) {
    final followed = _isFollowedComic(comic);
    final localOnly = followed && _isLocalOnlyFollowComic(comic);
    return KeyedSubtree(
      key: const ValueKey('comic_detail_follow_button'),
      child: GestureDetector(
        key: const ValueKey('comic_detail_local_only_follow'),
        onLongPress: () => _toggleLocalOnlyFollow(comic),
        child: _ActionButton(
          icon: const Icon(Icons.notifications_none_outlined),
          activeIcon: Icon(
            localOnly ? Icons.notifications_paused : Icons.notifications_active,
          ),
          isActive: followed,
          text: localOnly
              ? 'Passive tracking only'.tl
              : followed
              ? 'Following'.tl
              : 'Follow'.tl,
          onPressed: () => _toggleFollowComic(comic),
          iconColor: color,
        ),
      ),
    );
  }

  List<ComicBackgroundItem> _selectedBackgrounds = [];

  @override
  void onReadEnd() {
    history = HistoryManager().find(
      widget.id,
      ComicType(widget.sourceKey.hashCode),
    );
    update();
  }

  @override
  Widget buildLoading() {
    if (hasThemeLoadingDisplay()) {
      return const ThemeLoadingCarousel(fullscreen: true);
    }
    return _ComicPageLoadingPlaceHolder(
      cover: widget.cover,
      title: widget.title,
      sourceKey: widget.sourceKey,
      cid: widget.id,
      heroID: widget.heroID,
    );
  }

  @override
  Widget buildError() {
    final isDownloaded = LocalManager().isDownloaded(
      widget.id,
      ComicType.fromKey(widget.sourceKey),
    );
    Widget? action;
    if (isDownloaded) {
      action = FilledButton.tonal(
        child: Text("Read".tl),
        onPressed: () {
          final localComic = LocalManager().find(
            widget.id,
            ComicType.fromKey(widget.sourceKey),
          );
          if (localComic == null) {
            context.showMessage(message: "Local comic not found".tl);
            return;
          }
          localComic.read();
        },
      );
    }
    return NetworkError(message: error!, retry: retry, action: action);
  }

  String? _desktopId;
  TabItem? _hostTab;
  ValueNotifier<Set<String>>? _panelReaderListenable;

  @override
  void initState() {
    scrollController.addListener(onScroll);
    HistoryManager().addListener(_onHistoryChange);
    super.initState();
    // Ensure tag mapping DB initialized so resolveCanonicalTag can be used synchronously in build
    TagMappingManager().init();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _registerQuickNav();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _desktopId = DesktopScope.maybeOf(context);
    _hostTab = TabItemScope.of(context);
    final nextListenable =
        TabletDualPaneController.activePanelReaderListenableFor(_desktopId);
    if (!identical(_panelReaderListenable, nextListenable)) {
      _panelReaderListenable?.removeListener(update);
      _panelReaderListenable = nextListenable;
      _panelReaderListenable!.addListener(update);
    }
  }

  void _registerQuickNav() {
    if (!mounted) return;
    final pane = PaneScope.maybeOf(context);
    if (pane == null) return;
    _desktopId ??= DesktopScope.maybeOf(context);
    _hostTab ??= TabItemScope.of(context);

    QuickNavController.instance.registerComicDetail(
      QuickNavComicDetailTarget(
        token: this,
        pane: pane,
        context: context,
        canRead: () {
          if (!mounted) return false;
          if (data == null) return false;
          final isPanelReading = TabletDualPaneController.isPanelReaderActive(
            data!.id,
            data!.sourceKey,
            desktopId: _desktopId,
          );
          return !isPanelReading;
        },
        hasHistory: () {
          if (!mounted) return false;
          final tabSnapshot = _hostTab?.progressSnapshot;
          return (history != null && (history!.ep > 1 || history!.page > 1)) ||
              (tabSnapshot?.ep != null);
        },
        read: ({required bool keepSidebar}) {
          if (!mounted) return;
          final tabSnapshot = _hostTab?.progressSnapshot;
          final hasHist =
              (history != null && (history!.ep > 1 || history!.page > 1)) ||
              (tabSnapshot?.ep != null);
          if (hasHist) {
            continueRead(keepSidebar);
          } else {
            read(null, null, null, keepSidebar);
          }
        },
      ),
      desktopId: _desktopId,
    );
  }

  void _onHistoryChange() {
    if (!mounted) return;
    final newHistory = HistoryManager().find(
      widget.id,
      ComicType(widget.sourceKey.hashCode),
    );
    if (newHistory != null) {
      history = newHistory;
      update();
    }
  }

  @override
  void dispose() {
    QuickNavController.instance.unregisterComicDetail(
      this,
      desktopId: _desktopId,
    );
    scrollController.removeListener(onScroll);
    scrollController.dispose();
    rightScrollController.dispose();
    _panelReaderListenable?.removeListener(update);
    HistoryManager().removeListener(_onHistoryChange);
    super.dispose();
  }

  @override
  void update() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {});
          QuickNavController.instance.notifyListenersPostFrame();
        }
      });
    } else {
      setState(() {});
      QuickNavController.instance.notifyListenersPostFrame();
    }
  }

  @override
  ComicDetails get comic => data!;

  ComicAppearance? get _appearance =>
      comicAppearanceOf(widget.sourceKey, widget.id);
  String get displayTitle => _appearance?.name ?? comic.title;
  ImageProvider _coverProvider() {
    final path = _appearance?.coverPath;
    if (path != null && File(path).existsSync()) return FileImage(File(path));
    return CachedImageProvider(
      widget.cover ?? comic.cover,
      sourceKey: comic.sourceKey,
      cid: comic.id,
    );
  }

  void onScroll() {
    var offset =
        scrollController.position.pixels -
        scrollController.position.minScrollExtent;
    var showFAB = offset > 0;
    if (showFAB != this.showFAB) {
      setState(() {
        this.showFAB = showFAB;
      });
    }
    if (offset > 100) {
      if (!showAppbarTitle) {
        setState(() {
          showAppbarTitle = true;
        });
      }
    } else {
      if (showAppbarTitle) {
        setState(() {
          showAppbarTitle = false;
        });
      }
    }
  }

  bool get _timelineEmpty {
    final manager = ReadingTimelineManager.instance;
    if (!manager.isInitialized || data == null) return true;
    return manager
            .listUnifiedFeed(
              ReadingEntryQuery(
                sourceKey: comic.sourceKey,
                comicId: comic.id,
                limit: 1,
              ),
            )
            .totalCount ==
        0;
  }

  bool get _moveActionsAboveChapters => smartDetailActionsAboveChaptersEnabled(
    appdata.settings['smartDetailActionsAboveChapters'],
  );

  /// Two-column detail split, orientation-specific: top-bottom panes
  /// obey the wide-short setting, left-right panes obey their own
  /// extreme-wide detail setting (auto/off/on).
  bool _useSmartDetailSplit(BuildContext context, Size size) =>
      useSmartDetailSplit(
        paneVertical: PaneScope.verticalOf(context),
        topBottomSetting: appdata.settings['smartDualPaneLayout'],
        leftRightSetting: appdata.settings['smartLeftRightDetailLayout'],
        width: size.width,
        height: size.height,
      );

  /// Smart two columns with a draggable divider; ratio persisted.
  /// Empty my-record/review card goes to the bottom of the left
  /// column (after info); with content it stays after description.
  Widget _smartTwoColumns({
    required List<Widget> leftTop,
    required List<Widget> right,
  }) {
    final empty = _timelineEmpty;
    final left = <Widget>[
      ...leftTop,
      buildDescription(),
      if (!empty) buildReadingTimelineSummary(),
      buildInfo(),
      if (empty) buildReadingTimelineSummary(),
      SliverPadding(
        padding: EdgeInsets.only(bottom: context.padding.bottom + 80),
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final ratio = parseSmartDetailSplitRatio(
          appdata.settings['smartDetailSplitRatio'],
        );
        const dividerWidth = 12.0;
        final avail = (constraints.maxWidth - dividerWidth).clamp(
          0.0,
          double.infinity,
        );
        return Row(
          key: const ValueKey('smart_detail_two_columns'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: avail * ratio,
              child: SmoothCustomScrollView(
                key: const ValueKey('smart_detail_left_column'),
                controller: scrollController,
                slivers: left,
              ),
            ),
            MouseRegion(
              cursor: SystemMouseCursors.resizeLeftRight,
              child: GestureDetector(
                key: const ValueKey('smart_detail_divider'),
                behavior: HitTestBehavior.opaque,
                onHorizontalDragUpdate: (details) {
                  if (avail <= 0) return;
                  final next = parseSmartDetailSplitRatio(
                    ratio + details.delta.dx / avail,
                  );
                  appdata.settings['smartDetailSplitRatio'] = next;
                  setState(() {});
                },
                onHorizontalDragEnd: (_) => appdata.saveData(false),
                onDoubleTap: () {
                  appdata.settings['smartDetailSplitRatio'] =
                      smartDetailSplitDefaultRatio;
                  appdata.saveData(false);
                  setState(() {});
                },
                child: const SizedBox(
                  width: dividerWidth,
                  child: VerticalDivider(width: 1),
                ),
              ),
            ),
            Expanded(
              child: SmoothCustomScrollView(
                key: const ValueKey('smart_detail_right_column'),
                controller: rightScrollController,
                slivers: [
                  ...right,
                  SliverPadding(
                    padding: EdgeInsets.only(
                      bottom: context.padding.bottom + 80,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  var isFirst = true;

  Widget _detailKenBurns(Widget child) => CoreReadingKenBurns(
    enabled: appdata.settings['detailKenBurns'] == true,
    style: LauncherKenBurnsStyle.fromString(
      appdata.settings['detailKenBurnsStyle'],
    ),
    speed: LauncherKenBurnsSpeed.fromString(
      appdata.settings['detailKenBurnsSpeed'],
    ),
    breathing: appdata.settings['detailKenBurnsBreathing'] != false,
    child: child,
  );

  @override
  Widget buildContent(BuildContext context, ComicDetails data) {
    final enableArtBg =
        appdata.settings['enableComicDetailsArtBackground'] ?? true;
    final isImmersive = appdata.settings['immersiveBackground'] ?? true;
    final isImmersiveHeader = enableArtBg && isImmersive;
    final showActionsInHeader = enableArtBg && isImmersive;

    if (!isImmersiveHeader) {
      return Scaffold(
        floatingActionButton: showFAB
            ? FloatingActionButton(
                onPressed: () {
                  scrollController.animateTo(
                    0,
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.ease,
                  );
                },
                child: const Icon(Icons.arrow_upward),
              )
            : null,
        body: _useSmartDetailSplit(context, MediaQuery.sizeOf(context))
            ? _smartTwoColumns(
                leftTop: [
                  ...buildTitle(),
                  if (!showActionsInHeader && !_moveActionsAboveChapters)
                    buildActions(),
                ],
                right: [
                  if (!showActionsInHeader && _moveActionsAboveChapters)
                    buildActions(),
                  buildChapters(),
                  buildComments(),
                  buildThumbnails(),
                  buildRecommend(),
                ],
              )
            : SmoothCustomScrollView(
                controller: scrollController,
                slivers: [
                  ...buildTitle(),
                  if (!showActionsInHeader) buildActions(),
                  buildDescription(),
                  buildReadingTimelineSummary(),
                  buildInfo(),
                  buildChapters(),
                  buildComments(),
                  buildThumbnails(),
                  buildRecommend(),
                  SliverPadding(
                    padding: EdgeInsets.only(
                      bottom: context.padding.bottom + 80,
                    ), // Add additional padding for FAB
                  ),
                ],
              ),
      );
    }

    final topPadding = MediaQuery.of(context).padding.top;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenSize = MediaQuery.sizeOf(context);
    final isNarrow = screenSize.width < 600;
    final smartWideShort = useSmartWideShortLayout(
      appdata.settings['smartDualPaneLayout'],
      screenSize.width,
      screenSize.height,
    );
    final smartSplit = _useSmartDetailSplit(context, screenSize);
    // In a split the banner lives in the left column only, so size
    // it from that column's width, not the whole pane.
    final bannerWidth = smartSplit
        ? screenSize.width *
              parseSmartDetailSplitRatio(
                appdata.settings['smartDetailSplitRatio'],
              )
        : screenSize.width;
    final baseHeight = smartWideShort
        ? (screenSize.height * 0.62).clamp(180.0, 240.0)
        : (bannerWidth * 0.30).clamp(
            260.0,
            (screenSize.height * 0.42).clamp(260.0, 390.0),
          );
    final extraHeight = smartWideShort ? 0.0 : (isNarrow ? 150.0 : 90.0);
    final effectiveBannerHeight = baseHeight + extraHeight;
    final bannerHeight = effectiveBannerHeight + topPadding + 64.0;
    final titleTextShadows = isDark
        ? [
            Shadow(
              color: Colors.black.withValues(alpha: 0.85),
              offset: const Offset(0, 1.2),
              blurRadius: 4,
            ),
          ]
        : const [
            Shadow(color: Colors.white, offset: Offset(0, 0), blurRadius: 8),
            Shadow(color: Colors.white, offset: Offset(0, 0), blurRadius: 3),
          ];
    final hideCoverAndInfo =
        appdata.settings['hideArtBackgroundCover'] ?? false;
    final compactActions =
        appdata.settings['compactArtBackgroundActions'] ?? true;
    final actionFooterHeight = compactActions ? 48.0 : 96.0;

    final titleContent = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(width: 16),
        GestureDetector(
          onTap: () => _viewCover(context),
          onLongPress: () => _saveCover(context),
          child: widget.heroID == null
              ? Container(
                  decoration: BoxDecoration(
                    color: context.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.15),
                      width: 0.6,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.6),
                        blurRadius: 14,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  height: 144,
                  width: 144 * 0.72,
                  clipBehavior: Clip.antiAlias,
                  child: AnimatedImage(
                    image: _coverProvider(),
                    width: double.infinity,
                    height: double.infinity,
                  ),
                )
              : Hero(
                  tag: comicCoverHeroTag(
                    comic.sourceKey,
                    comic.id,
                    widget.heroID,
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      color: context.colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.15),
                        width: 0.6,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.6),
                          blurRadius: 14,
                          offset: const Offset(0, 5),
                        ),
                      ],
                    ),
                    height: 144,
                    width: 144 * 0.72,
                    clipBehavior: Clip.antiAlias,
                    child: AnimatedImage(
                      image: _coverProvider(),
                      width: double.infinity,
                      height: double.infinity,
                    ),
                  ),
                ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ValueListenableBuilder<TitleCleanConfig>(
                valueListenable: TopicRepository.titleCleanListenable,
                builder: (context, cfg, _) => SelectableText(
                  (_appearance?.name?.isNotEmpty ?? false)
                      ? displayTitle
                      : cleanDisplayTitle(
                          comic.title,
                          author: comic.subTitle,
                          tags: comic.tags.values.expand((e) => e),
                          config: cfg,
                          surface: TitleCleanSurface.globalOther,
                        ),
                  style: ts.s18.copyWith(shadows: titleTextShadows),
                ),
              ),
              if (comic.subTitle != null)
                SelectableText(
                  comic.subTitle!,
                  style: ts.s14.copyWith(shadows: titleTextShadows),
                ).paddingVertical(4),
              Text(
                (ComicSource.find(comic.sourceKey)?.name) ?? '',
                style: ts.s12.copyWith(shadows: titleTextShadows),
              ),
            ],
          ),
        ),
      ],
    );

    final tabSnapshot = TabItemScope.of(context)?.progressSnapshot;
    final hasHistory =
        (history != null && (history!.ep > 1 || history!.page > 1)) ||
        (tabSnapshot?.ep != null);
    final isPanelReading = TabletDualPaneController.isPanelReaderActive(
      comic.id,
      comic.sourceKey,
      desktopId: _desktopId,
    );

    Widget primaryReadButtonWidget = FilledButton.icon(
      onPressed: isPanelReading ? null : (hasHistory ? continueRead : read),
      icon: Icon(
        isPanelReading
            ? Icons.auto_stories
            : (hasHistory ? Icons.menu_book : Icons.play_arrow_rounded),
      ),
      label: Text(
        isPanelReading
            ? 'Reading in Panel'.tl
            : (hasHistory ? 'Continue'.tl : 'Read'.tl),
      ),
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );

    if (TabletDualPaneController.enabled && !isPanelReading) {
      primaryReadButtonWidget = LongPressDraggable<ComicDetails>(
        data: comic,
        feedback: Material(
          elevation: 6,
          borderRadius: BorderRadius.circular(12),
          color: Theme.of(context).colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.menu_book,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  comic.title,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
        childWhenDragging: Opacity(
          opacity: 0.5,
          child: primaryReadButtonWidget,
        ),
        child: primaryReadButtonWidget,
      );
    }

    final immersiveReadButton = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 180),
      child: SizedBox(width: double.infinity, child: primaryReadButtonWidget),
    );

    final floatingHeader = Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Container(
          height: topPadding + 52.0,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: 0.60),
                Colors.black.withValues(alpha: 0.0),
              ],
            ),
          ),
        ),
      ),
    );

    final appBarContent = SafeArea(
      bottom: false,
      child: SizedBox(
        height: 52.0,
        child: Row(
          children: [
            IconButton(
              onPressed: () => Navigator.maybePop(context),
              icon: const Icon(Icons.arrow_back, color: Colors.white),
            ),
            Expanded(
              child: Center(
                child: Text(
                  displayTitle,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            IconButton(
              onPressed: showMoreActions,
              icon: const Icon(Icons.more_horiz, color: Colors.white),
            ),
          ],
        ),
      ),
    );

    final moveActions = smartSplit && _moveActionsAboveChapters;
    final interactionRow = HorizontalActionScroll(
      key: const ValueKey('detail_interaction_buttons'),
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 180),
          child: SizedBox(width: 180, child: primaryReadButtonWidget),
        ),
        const SizedBox(width: 8),
        _ActionButton(
          icon: const Icon(Icons.download),
          text: 'Download'.tl,
          onPressed: download,
          iconColor: context.useTextColor(Colors.cyan),
        ),
        _ActionButton(
          icon: const Icon(Icons.bookmark_outline_outlined),
          activeIcon: const Icon(Icons.bookmark),
          isActive: isFavorite || isAddToLocalFav,
          text: 'Favorite'.tl,
          onPressed: openFavPanel,
          onLongPressed: quickFavorite,
          iconColor: context.useTextColor(Colors.purple),
        ),
        if (comic.sourceKey != 'local')
          _followActionButton(comic, context.useTextColor(Colors.orange)),
        _ActionButton(
          icon: const Icon(Icons.comment),
          text: (comic.commentCount ?? 'Comments'.tl).toString(),
          onPressed: showComments,
          iconColor: context.useTextColor(Colors.green),
        ),
        _ActionButton(
          icon: const Icon(Icons.share),
          text: 'Share'.tl,
          onPressed: share,
          iconColor: context.useTextColor(Colors.blue),
        ),
      ],
    );

    final bannerSliver = SliverLazyToBoxAdapter(
      child: SizedBox(
        height: bannerHeight,
        width: double.infinity,
        child: Stack(
          children: [
            Positioned.fill(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _detailKenBurns(
                    XGridBackground(
                      items: _selectedBackgrounds,
                      height: bannerHeight,
                      isImmersive: true,
                    ),
                  ),
                  if (_appearance?.backgroundPath != null &&
                      File(_appearance!.backgroundPath!).existsSync())
                    _detailKenBurns(
                      Image.file(
                        File(_appearance!.backgroundPath!),
                        cacheWidth: CoreReadingKenBurns.decodeWidthFor(
                          Size(MediaQuery.sizeOf(context).width, bannerHeight),
                          MediaQuery.devicePixelRatioOf(context),
                        ),
                        fit: BoxFit.cover,
                        width: double.infinity,
                        height: double.infinity,
                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                      ),
                    ),
                ],
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: topPadding + 64.0,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.0, 0.4, 1.0],
                      colors: [
                        context.colorScheme.surface,
                        context.colorScheme.surface.withValues(alpha: 0.6),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.black.withValues(alpha: 0.28)
                      : Colors.white.withValues(alpha: 0.08),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: actionFooterHeight,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, context.colorScheme.surface],
                    ),
                  ),
                ),
              ),
            ),
            if (!hideCoverAndInfo)
              Align(
                alignment: Alignment.topLeft,
                child: Padding(
                  padding: EdgeInsets.only(
                    left: 16,
                    right: 16,
                    top: topPadding + 52.0 + 12.0,
                  ),
                  child: titleContent,
                ),
              ),
            if (!moveActions && compactActions)
              Positioned(
                left: 16,
                right: 16,
                bottom: 8.0,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: immersiveReadButton,
                ),
              )
            else if (!moveActions)
              Positioned(
                left: 16,
                right: 16,
                bottom: 8.0,
                child: interactionRow,
              ),
          ],
        ),
      ),
    );
    // Smart wide-short: left column is the original top half (banner
    // cover/title/actions + description/info), right column is the
    // original bottom half (chapters/comments/thumbnails/recommendations).
    // Each column scrolls independently so neither half is compressed.
    final Widget scrollView = smartSplit
        ? _smartTwoColumns(
            leftTop: [bannerSliver],
            right: [
              SliverPadding(padding: EdgeInsets.only(top: topPadding + 52)),
              if (moveActions)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: interactionRow,
                  ),
                ),
              buildChapters(),
              buildComments(),
              buildThumbnails(),
              buildRecommend(),
            ],
          )
        : SmoothCustomScrollView(
            controller: scrollController,
            slivers: [
              bannerSliver,
              buildDescription(),
              buildReadingTimelineSummary(),
              buildInfo(),
              buildChapters(),
              buildComments(),
              buildThumbnails(),
              buildRecommend(),
              SliverPadding(
                padding: EdgeInsets.only(bottom: context.padding.bottom + 80),
              ),
            ],
          );

    return Scaffold(
      floatingActionButton: showFAB
          ? FloatingActionButton(
              onPressed: () {
                scrollController.animateTo(
                  0,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.ease,
                );
              },
              child: const Icon(Icons.arrow_upward),
            )
          : null,
      body: Stack(
        children: [
          scrollView,
          Positioned(top: 0, left: 0, right: 0, child: appBarContent),
          floatingHeader,
        ],
      ),
    );
  }

  void _repairPlaceholderTitles(ComicDetails details) {
    try {
      if (isPlaceholderComicTitle(
        details.title,
        comicId: details.id,
        sourceKey: details.sourceKey,
      )) {
        return;
      }
      final hostTab = _hostTab ?? (mounted ? TabItemScope.of(context) : null);
      final isLocked = !(hostTab?.historySyncUnlocked ?? true);
      if (!isLocked) {
        try {
          final existing = HistoryManager().find(
            details.id,
            ComicType.fromKey(details.sourceKey),
          );
          if (existing != null) {
            // Title and cover repair independently: a real title
            // is never overwritten to backfill a blank cover, and
            // a real cover is never overwritten to fix a title.
            final titlePlaceholder = isPlaceholderComicTitle(
              existing.title,
              comicId: existing.id,
              sourceKey: existing.sourceKey,
            );
            final coverBlank =
                existing.cover.trim().isEmpty &&
                details.cover.trim().isNotEmpty;
            if (titlePlaceholder || coverBlank) {
              final upgraded = HistoryManager.upgradeHistoryFromModel(
                existing,
                details,
              );
              if (!titlePlaceholder) {
                upgraded.title = existing.title;
                upgraded.subtitle = existing.subtitle;
              }
              if (!coverBlank) upgraded.cover = existing.cover;
              HistoryManager().addHistory(upgraded);
            }
          }
        } catch (_) {}
      }
      try {
        for (final item in LocalFavoritesManager().allComics()) {
          if (item.id != details.id || item.sourceKey != details.sourceKey) {
            continue;
          }
          final titlePlaceholder = isPlaceholderComicTitle(
            item.name,
            comicId: item.id,
            sourceKey: item.sourceKey,
          );
          final coverBlank =
              item.coverPath.trim().isEmpty && details.cover.trim().isNotEmpty;
          if (!titlePlaceholder && !coverBlank) continue;
          LocalFavoritesManager().updateInfo(
            item.folder,
            FavoriteItem(
              id: item.id,
              // Preserve a user rename; only placeholder titles
              // are replaced, blank covers backfilled separately.
              name: titlePlaceholder ? details.title.trim() : item.name,
              coverPath: coverBlank ? details.cover.trim() : item.coverPath,
              author: item.author,
              type: item.type,
              tags: item.tags,
            ),
          );
        }
      } catch (_) {}
    } catch (_) {}
  }

  @override
  Future<Res<ComicDetails>> loadData() async {
    isAddToLocalFav = LocalFavoritesManager().isExist(
      widget.id,
      ComicType.fromKey(widget.sourceKey),
    );
    history = HistoryManager().find(
      widget.id,
      ComicType(widget.sourceKey.hashCode),
    );
    final localComic = LocalManager().find(
      widget.id,
      ComicType.fromKey(widget.sourceKey),
    );
    final store = localComicDetailsStore();
    // Stale-while-revalidate: a saved snapshot (entering via
    // local comics, or a bound online comic) shows instantly
    // with no loading wait; online refresh then updates the
    // page and re-saves the snapshot in the background.
    if (localComicOptimizationEnabled) {
      final localRecord = localComic == null
          ? null
          : store.recordFor(localComicKey(localComic));
      final onlineRecord = localRecord?.snapshot != null
          ? null
          : store.recordForOnline(widget.sourceKey, widget.id);
      final record = localRecord?.snapshot != null
          ? localRecord
          : onlineRecord?.$2;
      if (record?.snapshot != null) {
        _instantSnapshot = true;
        final binding =
            record!.binding ??
            (localComic == null ? null : originBindingOf(localComic)) ??
            OnlineBinding(
              sourceKey: record.snapshot!.sourceKey,
              sourceComicId: record.snapshot!.sourceComicId,
              boundAt: record.snapshot!.lastSyncedAt,
            );
        final key = localComic != null
            ? localComicKey(localComic)
            : onlineRecord!.$1;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _refreshSnapshotInBackground(key, binding, localComic);
        });
        final snapshotDetails = localComic != null
            ? buildLocalComicDetails(localComic, record: record)
            : buildSnapshotComicDetails(record.snapshot!);
        // Snapshot early return must not skip meta/title/cover
        // repair: even if the background refresh fails or the
        // user leaves immediately, topics see the real values.
        try {
          ComicMetaCache().observeDetails(
            snapshotDetails,
            chaptersKnown: false,
          );
          _repairPlaceholderTitles(snapshotDetails);
        } catch (_) {}
        return Res(snapshotDetails);
      }
    }
    Res<ComicDetails> localDetails() => Res(
      buildLocalComicDetails(
        localComic!,
        record: store.recordFor(localComicKey(localComic)),
      ),
    );
    if (widget.sourceKey == 'local') {
      if (localComic == null) {
        return const Res.error('Local comic not found');
      }
      return localDetails();
    }
    var comicSource = ComicSource.find(widget.sourceKey);
    if (comicSource?.loadComicInfo == null) {
      if (localComic != null) return localDetails();
      return const Res.error('Comic source not found');
    }
    final res = await comicSource!.loadComicInfo!(widget.id);
    if (res.success && res.dataOrNull != null) {
      try {
        ComicMetaCache().observeDetails(res.dataOrNull!);
        _repairPlaceholderTitles(res.dataOrNull!);
      } catch (_) {}
    }
    if (res.error && localComic != null) return localDetails();
    if (res.success && localComic != null && localComicOptimizationEnabled) {
      // Save for instant entry next time.
      final key = localComicKey(localComic);
      store.saveSnapshot(
        key,
        LocalDetailSnapshot.fromDetails(key, res.dataOrNull!),
      );
    }
    return res;
  }

  Future<void> _refreshSnapshotInBackground(
    String key,
    OnlineBinding binding,
    LocalComic? localComic,
  ) async {
    if (_snapshotRefreshing || !mounted) return;
    final source = ComicSource.find(binding.sourceKey);
    if (source?.loadComicInfo == null) return;
    _snapshotRefreshing = true;
    try {
      final res = await source!.loadComicInfo!(binding.sourceComicId);
      if (!mounted) return;
      if (res.success && res.dataOrNull != null) {
        final fresh = res.dataOrNull!;
        try {
          ComicMetaCache().observeDetails(fresh);
          _repairPlaceholderTitles(fresh);
        } catch (_) {}
        final store = localComicDetailsStore();
        store.saveSnapshot(key, LocalDetailSnapshot.fromDetails(key, fresh));
        store.updateBinding(
          key,
          binding.copyWith(
            originalUrl: fresh.url,
            lastSyncedAt: DateTime.now(),
            status: OnlineBindingStatus.accessible,
          ),
        );
        // Keep local chapters when online has none (downloaded).
        data = fresh.chapters == null && localComic?.chapters != null
            ? buildLocalComicDetails(localComic!, record: store.recordFor(key))
            : fresh;
        isFavorite = fresh.isFavorite ?? isFavorite;
        update();
        unawaited(loadBackgrounds());
      } else {
        localComicDetailsStore().updateBinding(
          key,
          binding.copyWith(status: OnlineBindingStatus.unreachable),
        );
        // Keep showing the snapshot; never replace with error.
      }
    } catch (_) {
      // Keep snapshot on any refresh failure.
    } finally {
      _snapshotRefreshing = false;
    }
  }

  Future<void> loadBackgrounds() async {
    await ComicBackgroundManager().ensureDefaultCoverBackground(
      comicId: comic.id,
      sourceKey: comic.sourceKey,
      coverUrl: comic.cover,
    );
    _selectedBackgrounds = await ComicBackgroundManager()
        .getSelectedBackgrounds(comic.id, comic.sourceKey);
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> openBackgroundSettingsDialog() async {
    await showBackgroundSettingsDialog(
      context,
      comic,
      onRefresh: () async {
        await loadBackgrounds();
      },
      onLiveReorder: (items) {
        if (!mounted) return;
        setState(() {
          _selectedBackgrounds = List.from(items);
        });
      },
    );
  }

  @override
  Future<void> onDataLoaded() async {
    isFavorite = comic.isFavorite ?? false;
    if (_instantSnapshot) {
      // Snapshot already on screen: favorite-folder query and
      // backgrounds must not hold the loading state.
      unawaited(loadBackgrounds());
      return;
    }
    // For sources with multi-folder favorites, prefer querying folders to get accurate favorite status
    // Some sources may not set isFavorite reliably when multi-folder is enabled
    if (comicSourceOrNull?.favoriteData?.loadFolders != null &&
        comicSourceOrNull!.isLogged) {
      var res = await comicSourceOrNull!.favoriteData!.loadFolders!(comic.id);
      if (!res.error) {
        if (res.subData is List) {
          var list = List<String>.from(res.subData);
          isFavorite = list.isNotEmpty;
          update();
        }
      }
    }
    if (comic.chapters == null) {
      isDownloaded = LocalManager().isDownloaded(comic.id, comic.comicType, 0);
    }
    if (appdata.settings['eventsEnabled'] != false &&
        widget.sourceKey != 'local') {
      EventManager().recordEvent(
        'COMIC_DETAIL_VIEW',
        comicId: widget.id,
        comicType: ComicType(widget.sourceKey.hashCode).value,
        metadata: {
          if (comic.title.isNotEmpty) 'title': comic.title,
          'sourceKey': widget.sourceKey,
          if (comic.cover.isNotEmpty) 'cover': comic.cover,
          if (comic.findAuthor() != null && comic.findAuthor()!.isNotEmpty)
            'author': comic.findAuthor()!,
          if (comic.plainTags.isNotEmpty)
            'tags': comic.plainTags.take(3).toList(),
        },
      );
    }
    await loadBackgrounds();
    QuickNavController.instance.notifyListenersPostFrame();
  }

  Iterable<Widget> buildTitle() sync* {
    final enableArtBg =
        appdata.settings['enableComicDetailsArtBackground'] ?? true;
    final isImmersive = appdata.settings['immersiveBackground'] ?? true;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenSize = MediaQuery.sizeOf(context);
    final isNarrow = screenSize.width < 600;
    final baseHeight = (screenSize.width * 0.30).clamp(
      260.0,
      (screenSize.height * 0.42).clamp(260.0, 390.0),
    );
    final extraHeight = isImmersive ? (isNarrow ? 150.0 : 90.0) : 0.0;
    final effectiveBannerHeight = baseHeight + extraHeight;
    final titleTextShadows = isDark
        ? [
            Shadow(
              color: Colors.black.withValues(alpha: 0.85),
              offset: const Offset(0, 1.2),
              blurRadius: 4,
            ),
          ]
        : const [
            Shadow(color: Colors.white, offset: Offset(0, 0), blurRadius: 8),
            Shadow(color: Colors.white, offset: Offset(0, 0), blurRadius: 3),
          ];

    yield SliverAppbar(
      title: AnimatedOpacity(
        opacity: showAppbarTitle ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 200),
        child: Text(displayTitle),
      ),
      actions: [
        IconButton(
          onPressed: showMoreActions,
          icon: const Icon(Icons.more_horiz),
        ),
      ],
    );

    yield const SliverPadding(padding: EdgeInsets.only(top: 8));

    final titleContent = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(width: 16),
        GestureDetector(
          onTap: () => _viewCover(context),
          onLongPress: () => _saveCover(context),
          child: widget.heroID == null
              ? Container(
                  decoration: BoxDecoration(
                    color: context.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.15),
                      width: 0.6,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.6),
                        blurRadius: 14,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  height: 144,
                  width: 144 * 0.72,
                  clipBehavior: Clip.antiAlias,
                  child: AnimatedImage(
                    image: _coverProvider(),
                    width: double.infinity,
                    height: double.infinity,
                  ),
                )
              : Hero(
                  tag: comicCoverHeroTag(
                    comic.sourceKey,
                    comic.id,
                    widget.heroID,
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      color: context.colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.15),
                        width: 0.6,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.6),
                          blurRadius: 14,
                          offset: const Offset(0, 5),
                        ),
                      ],
                    ),
                    height: 144,
                    width: 144 * 0.72,
                    clipBehavior: Clip.antiAlias,
                    child: AnimatedImage(
                      image: _coverProvider(),
                      width: double.infinity,
                      height: double.infinity,
                    ),
                  ),
                ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ValueListenableBuilder<TitleCleanConfig>(
                valueListenable: TopicRepository.titleCleanListenable,
                builder: (context, cfg, _) => SelectableText(
                  (_appearance?.name?.isNotEmpty ?? false)
                      ? displayTitle
                      : cleanDisplayTitle(
                          comic.title,
                          author: comic.subTitle,
                          tags: comic.tags.values.expand((e) => e),
                          config: cfg,
                          surface: TitleCleanSurface.globalOther,
                        ),
                  style: ts.s18.copyWith(shadows: titleTextShadows),
                ),
              ),
              if (comic.subTitle != null)
                SelectableText(
                  comic.subTitle!,
                  style: ts.s14.copyWith(shadows: titleTextShadows),
                ).paddingVertical(4),
              Text(
                (ComicSource.find(comic.sourceKey)?.name) ?? '',
                style: ts.s12.copyWith(shadows: titleTextShadows),
              ),
            ],
          ),
        ),
      ],
    );

    final tabSnapshot = TabItemScope.of(context)?.progressSnapshot;
    final hasHistory =
        (history != null && (history!.ep > 1 || history!.page > 1)) ||
        (tabSnapshot?.ep != null);
    final contentColor = isDark ? Colors.white : context.colorScheme.onSurface;
    final compactActions =
        appdata.settings['compactArtBackgroundActions'] ?? true;
    final isPanelReading = TabletDualPaneController.isPanelReaderActive(
      comic.id,
      comic.sourceKey,
      desktopId: _desktopId,
    );

    Widget primaryReadButtonWidget = FilledButton.icon(
      onPressed: isPanelReading ? null : (hasHistory ? continueRead : read),
      icon: Icon(
        isPanelReading
            ? Icons.auto_stories
            : (hasHistory ? Icons.menu_book : Icons.play_arrow_rounded),
      ),
      label: Text(
        isPanelReading
            ? 'Reading in Panel'.tl
            : (hasHistory ? 'Continue'.tl : 'Read'.tl),
      ),
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );

    if (TabletDualPaneController.enabled && !isPanelReading) {
      primaryReadButtonWidget = LongPressDraggable<ComicDetails>(
        data: comic,
        feedback: Material(
          elevation: 6,
          borderRadius: BorderRadius.circular(12),
          color: Theme.of(context).colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.menu_book,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  comic.title,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
        childWhenDragging: Opacity(
          opacity: 0.5,
          child: primaryReadButtonWidget,
        ),
        child: primaryReadButtonWidget,
      );
    }

    final immersiveReadButton = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 180),
      child: SizedBox(width: double.infinity, child: primaryReadButtonWidget),
    );
    final actionFooterHeight = compactActions ? 48.0 : 96.0;

    final secondaryActions = Row(
      children: [
        _ActionButton(
          icon: const Icon(Icons.bookmark_outline_outlined),
          activeIcon: const Icon(Icons.bookmark),
          isActive: isFavorite || isAddToLocalFav,
          text: 'Favorite'.tl,
          onPressed: openFavPanel,
          onLongPressed: quickFavorite,
          iconColor: contentColor,
        ),
        if (comic.sourceKey != 'local')
          _followActionButton(comic, contentColor),
        _ActionButton(
          icon: const Icon(Icons.comment),
          text: (comic.commentCount ?? 'Comments'.tl).toString(),
          onPressed: showComments,
          iconColor: contentColor,
        ),
        _ActionButton(
          icon: const Icon(Icons.share),
          text: 'Share'.tl,
          onPressed: share,
          iconColor: contentColor,
        ),
      ],
    );

    final primaryActions = Row(
      children: [
        Expanded(
          child: Container(
            height: 48,
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.black.withValues(alpha: 0.45)
                  : Colors.white.withValues(alpha: 0.80),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.12)
                    : Colors.black.withValues(alpha: 0.08),
                width: 0.8,
              ),
            ),
            child: InkWell(
              onTap: download,
              borderRadius: BorderRadius.circular(10),
              child: Center(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.download, color: contentColor),
                    const SizedBox(width: 8),
                    Text(
                      'Download'.tl,
                      style: TextStyle(
                        color: contentColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Builder(
            builder: (context) {
              final tabSnapshot = TabItemScope.of(context)?.progressSnapshot;
              final hasProgress =
                  (history != null && (history!.ep > 1 || history!.page > 1)) ||
                  (tabSnapshot?.ep != null);
              return FilledButton.icon(
                onPressed: hasProgress ? continueRead : read,
                icon: const Icon(Icons.play_arrow_rounded),
                style: FilledButton.styleFrom(
                  backgroundColor: context.colorScheme.primaryContainer,
                  foregroundColor: context.colorScheme.onPrimaryContainer,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                label: Text(
                  hasProgress ? 'Continue'.tl : 'Read'.tl,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              );
            },
          ),
        ),
      ],
    );

    final actionRow = isNarrow
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              HorizontalActionScroll(children: secondaryActions.children),
              const SizedBox(height: 8),
              SizedBox(height: 52, child: primaryActions),
            ],
          )
        : HorizontalActionScroll(
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 180),
                child: SizedBox(width: 180, child: primaryReadButtonWidget),
              ),
              const SizedBox(width: 8),
              _ActionButton(
                icon: const Icon(Icons.download),
                text: 'Download'.tl,
                onPressed: download,
                iconColor: context.useTextColor(Colors.cyan),
              ),
              _ActionButton(
                icon: const Icon(Icons.bookmark_outline_outlined),
                activeIcon: const Icon(Icons.bookmark),
                isActive: isFavorite || isAddToLocalFav,
                text: 'Favorite'.tl,
                onPressed: openFavPanel,
                onLongPressed: quickFavorite,
                iconColor: context.useTextColor(Colors.purple),
              ),
              _ActionButton(
                icon: const Icon(Icons.comment),
                text: (comic.commentCount ?? 'Comments'.tl).toString(),
                onPressed: showComments,
                iconColor: context.useTextColor(Colors.green),
              ),
              _ActionButton(
                icon: const Icon(Icons.share),
                text: 'Share'.tl,
                onPressed: share,
                iconColor: context.useTextColor(Colors.blue),
              ),
            ],
          );

    if (enableArtBg) {
      yield SliverLazyToBoxAdapter(
        child: SizedBox(
          height: isImmersive ? effectiveBannerHeight : baseHeight,
          width: double.infinity,
          child: Stack(
            children: [
              Positioned.fill(
                child: _detailKenBurns(
                  XGridBackground(
                    items: _selectedBackgrounds,
                    height: isImmersive ? effectiveBannerHeight : baseHeight,
                    isImmersive: isImmersive,
                  ),
                ),
              ),
              if (_appearance?.backgroundPath != null &&
                  File(_appearance!.backgroundPath!).existsSync())
                Positioned.fill(
                  child: _detailKenBurns(
                    Image.file(
                      File(_appearance!.backgroundPath!),
                      cacheWidth: CoreReadingKenBurns.decodeWidthFor(
                        Size(
                          MediaQuery.sizeOf(context).width,
                          isImmersive ? effectiveBannerHeight : baseHeight,
                        ),
                        MediaQuery.devicePixelRatioOf(context),
                      ),
                      fit: BoxFit.cover,
                      width: double.infinity,
                      height: double.infinity,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.black.withValues(alpha: 0.28)
                        : Colors.white.withValues(alpha: 0.08),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: actionFooterHeight,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.45, 1.0],
                        colors: [
                          Colors.transparent,
                          context.colorScheme.surface.withValues(alpha: 0.75),
                          context.colorScheme.surface,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.topLeft,
                child: Padding(
                  padding: const EdgeInsets.only(
                    left: 16,
                    right: 16,
                    top: 12,
                    bottom: 12,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      titleContent,
                      if (isImmersive) ...[
                        const SizedBox(height: 12),
                        if (compactActions)
                          Align(
                            alignment: Alignment.centerRight,
                            child: immersiveReadButton,
                          )
                        else
                          actionRow,
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );

      if (isImmersive) {
        yield const SliverToBoxAdapter(child: SizedBox(height: 4));
      }
      return;
    }

    yield SliverToBoxAdapter(
      child: Container(
        color: context.colorScheme.surface,
        padding: const EdgeInsets.only(top: 12, bottom: 12),
        child: titleContent,
      ),
    );
  }

  Widget _buildActionButtonRow() {
    bool isMobile = context.width < changePoint;
    final tabSnapshot = TabItemScope.of(context)?.progressSnapshot;
    bool hasHistory =
        (history != null && (history!.ep > 1 || history!.page > 1)) ||
        (tabSnapshot?.ep != null);
    return HorizontalActionScroll(
      children: [
        if (hasHistory && !isMobile)
          _ActionButton(
            icon: const Icon(Icons.menu_book),
            text: 'Continue'.tl,
            onPressed: continueRead,
            iconColor: context.useTextColor(Colors.yellow),
          ),
        if (!isMobile || hasHistory)
          _ActionButton(
            icon: const Icon(Icons.play_circle_outline),
            text: 'Start'.tl,
            onPressed: read,
            iconColor: context.useTextColor(Colors.orange),
          ),
        if (!isMobile && !isDownloaded)
          _ActionButton(
            icon: const Icon(Icons.download),
            text: 'Download'.tl,
            onPressed: download,
            iconColor: context.useTextColor(Colors.cyan),
          ),
        _ActionButton(
          icon: const Icon(Icons.bookmark_outline_outlined),
          activeIcon: const Icon(Icons.bookmark),
          isActive: isFavorite || isAddToLocalFav,
          text: 'Favorite'.tl,
          onPressed: openFavPanel,
          onLongPressed: quickFavorite,
          iconColor: context.useTextColor(Colors.purple),
        ),
        if (comic.sourceKey != 'local')
          _followActionButton(comic, context.useTextColor(Colors.orange)),
        _ActionButton(
          icon: const Icon(Icons.comment),
          text: (comic.commentCount ?? 'Comments'.tl).toString(),
          onPressed: showComments,
          iconColor: context.useTextColor(Colors.green),
        ),
        _ActionButton(
          icon: const Icon(Icons.share),
          text: 'Share'.tl,
          onPressed: share,
          iconColor: context.useTextColor(Colors.blue),
        ),
      ],
    );
  }

  Widget buildActions() {
    bool isMobile = context.width < changePoint;
    final tabSnapshot = TabItemScope.of(context)?.progressSnapshot;
    bool hasHistory =
        (history != null && (history!.ep > 1 || history!.page > 1)) ||
        (tabSnapshot?.ep != null);
    return SliverLazyToBoxAdapter(
      child: Column(
        children: [
          _buildActionButtonRow(),
          if (isMobile)
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonal(
                    onPressed: download,
                    child: Text("Download".tl),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: hasHistory
                      ? FilledButton(
                          onPressed: continueRead,
                          child: Text("Continue".tl),
                        )
                      : FilledButton(onPressed: read, child: Text("Read".tl)),
                ),
              ],
            ).paddingHorizontal(16).paddingVertical(8),
          if (history != null)
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: context.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.history, color: context.useTextColor(Colors.teal)),
                  const SizedBox(width: 8),
                  Builder(
                    builder: (context) {
                      bool haveChapter = comic.chapters != null;
                      var page = history!.page;
                      var ep = history!.ep;
                      var group = history!.group;
                      String text;
                      if (haveChapter) {
                        var epName = "E$ep";
                        String? groupName;
                        try {
                          if (group == null) {
                            epName = comic.chapters!.titles.elementAt(
                              math.min(ep - 1, comic.chapters!.length - 1),
                            );
                          } else {
                            groupName = comic.chapters!.groups.elementAt(
                              group - 1,
                            );
                            epName = comic.chapters!
                                .getGroupByIndex(group - 1)
                                .values
                                .elementAt(ep - 1);
                          }
                        } catch (e) {
                          // ignore
                        }
                        text = groupName == null
                            ? "${"Last Reading".tl}: $epName P$page"
                            : "${"Last Reading".tl}: $groupName $epName P$page";
                      } else {
                        text = "${"Last Reading".tl}: P$page";
                      }
                      return Text(text);
                    },
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ).toAlign(Alignment.centerLeft),
          const Divider(),
        ],
      ).paddingTop(16),
    );
  }

  Widget buildDescription() {
    if (comic.description == null || comic.description!.trim().isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    return SliverLazyToBoxAdapter(
      child: Column(
        children: [
          ListTile(title: Text("Description".tl)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SelectableText(comic.description!).fixWidth(double.infinity),
          ),
          const SizedBox(height: 16),
          const Divider(),
        ],
      ),
    );
  }

  Widget buildReadingTimelineSummary() {
    final manager = ReadingTimelineManager.instance;
    if (!manager.isInitialized) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }

    return SliverLazyToBoxAdapter(
      child: ComicTimelinePreviewCard(
        sourceKey: comic.sourceKey,
        comicId: comic.id,
        comicTitleSnapshot: comic.title,
        comicCoverSnapshot: comic.cover,
        chapters: comic.chapters,
        manager: manager,
        onTap: showPersonalRecords,
      ),
    );
  }

  Widget buildInfo() {
    if (comic.tags.isEmpty &&
        comic.uploader == null &&
        comic.uploadTime == null &&
        comic.uploadTime == null &&
        comic.maxPage == null) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }

    final customTags = LocalManager().getCustomTags(comic.sourceKey, comic.id);
    final knownTags = LocalManager().getKnownTags(comic.sourceKey);
    final tagEntries = <MapEntry<String, List<String>>>[];
    for (final entry in comic.tags.entries) {
      tagEntries.add(entry);
    }
    final displayTags = <String>[];
    for (final entry in tagEntries) {
      for (final tag in entry.value) {
        displayTags.add(tag);
      }
    }
    for (final tag in customTags) {
      if (!displayTags.contains(tag)) {
        displayTags.add(tag);
      }
    }
    final uniqueKnownTags = <String>{...knownTags};
    int i = 0;

    Future<void> refreshTagLibrary() async {
      final allTags = <String>{};
      for (final entry in comic.tags.entries) {
        for (final tag in entry.value) {
          allTags.add(tag);
        }
      }
      for (final tag in customTags) {
        allTags.add(tag);
      }
      await LocalManager().recordKnownTags(comic.sourceKey, allTags);
      setState(() {});
    }

    Widget buildTag({
      required String text,
      VoidCallback? onTap,
      bool isTitle = false,
      bool isCustom = false,
      bool isAddButton = false,
      VoidCallback? onLongPress,
    }) {
      Color color;
      if (isAddButton) {
        color = context.colorScheme.primaryContainer;
      } else if (isCustom) {
        color = Colors.transparent;
      } else if (isTitle) {
        const colors = [
          Colors.blue,
          Colors.cyan,
          Colors.red,
          Colors.pink,
          Colors.purple,
          Colors.indigo,
          Colors.teal,
          Colors.green,
          Colors.lime,
          Colors.yellow,
        ];
        color = context.useBackgroundColor(colors[(i++) % (colors.length)]);
      } else {
        color = context.colorScheme.surfaceContainerLow;
      }

      final borderRadius = BorderRadius.circular(12);
      const padding = EdgeInsets.symmetric(horizontal: 16, vertical: 6);
      final decoration = BoxDecoration(
        color: color,
        borderRadius: borderRadius,
        border: isCustom || isAddButton
            ? Border.all(color: context.colorScheme.outline)
            : null,
      );

      final content = Container(
        decoration: decoration,
        child: Text(text).padding(padding),
      );

      if (isAddButton) {
        return GestureDetector(onTap: onTap, child: content);
      }

      if (onTap != null || onLongPress != null) {
        return GestureDetector(
          onTap: onTap,
          onLongPress:
              onLongPress ??
              () {
                Clipboard.setData(ClipboardData(text: text));
                context.showMessage(message: 'Copied'.tl);
              },
          child: content,
        );
      }
      return content;
    }

    String formatTime(String time) {
      if (int.tryParse(time) != null) {
        var t = int.tryParse(time);
        if (t! > 1000000000000) {
          return DateTime.fromMillisecondsSinceEpoch(
            t,
          ).toString().substring(0, 19);
        } else {
          return DateTime.fromMillisecondsSinceEpoch(
            t * 1000,
          ).toString().substring(0, 19);
        }
      }
      if (time.contains('T') || time.contains('Z')) {
        var t = DateTime.parse(time);
        return t.toString().substring(0, 19);
      }
      return time;
    }

    Widget buildWrap({required List<Widget> children}) {
      return Wrap(
        runSpacing: 8,
        spacing: 8,
        children: children,
      ).paddingHorizontal(16).paddingBottom(8);
    }

    bool enableTranslation =
        App.locale.languageCode == 'zh' &&
        (comicSourceOrNull?.enableTagsTranslate ?? false);

    bool isTypeCategoryField(String key, String title) {
      final normalizedKey = key.toLowerCase();
      final normalizedTitle = title.toLowerCase();
      final keywords = [
        '类',
        'type',
        '标',
        'tag',
        '题',
        'genre',
        '分',
        'cat',
        '主题',
        'theme',
        '风格',
      ];
      for (final keyword in keywords) {
        if (normalizedKey.contains(keyword) ||
            normalizedTitle.contains(keyword)) {
          return true;
        }
      }
      return false;
    }

    String displayForTag(String rawTag) {
      try {
        final resolved = TagMappingManager().resolveCanonicalTag(rawTag);
        if (resolved != null && resolved.trim().isNotEmpty) {
          return resolved;
        }
      } catch (e) {
        // ignore if mapping DB not ready
      }
      if (enableTranslation) {
        return TagsTranslation.translationTagWithNamespace(rawTag, '');
      }
      return rawTag;
    }

    Future<void> showTagMappingDialog(String rawTag) async {
      await TagMappingManager().ensureInitialized();
      final currentCanonical = TagMappingManager().resolveCanonicalTag(rawTag);
      final controller = TextEditingController(
        text: currentCanonical ?? rawTag,
      );

      final result = await showDialog<bool>(
        context: context,
        builder: (dialogContext) {
          return ContentDialog(
            title: 'Tag Mapping'.tl,
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Raw tag: $rawTag'),
                  const SizedBox(height: 12),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    decoration: InputDecoration(labelText: 'Canonical name'.tl),
                  ),
                ],
              ),
            ),
            actions: [
              if (currentCanonical != null)
                Button.outlined(
                  onPressed: () async {
                    await TagMappingManager().removeMember(rawTag);
                    if (mounted) setState(() {});
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop(true);
                    }
                  },
                  child: Text('Unmap'.tl),
                ),
              Button.filled(
                onPressed: () async {
                  final cleanText = controller.text.trim();
                  if (cleanText.isEmpty) {
                    return;
                  }
                  final groupId = await TagMappingManager().createGroup(
                    cleanText,
                  );
                  await TagMappingManager().addMember(groupId, rawTag);
                  if (mounted) setState(() {});
                  if (dialogContext.mounted) {
                    Navigator.of(dialogContext).pop(true);
                  }
                },
                child: Text('Save'.tl),
              ),
              Button.outlined(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text('Cancel'.tl),
              ),
            ],
          );
        },
      );

      if (result == true && mounted) {
        setState(() {});
      }
    }

    Future<void> showTagActionMenu(String rawTag) async {
      final result = await showModalBottomSheet<String>(
        context: context,
        builder: (context) {
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.swap_horiz),
                  title: Text('Tag Mapping'.tl),
                  onTap: () => Navigator.of(context).pop('map'),
                ),
                ListTile(
                  leading: const Icon(Icons.block),
                  title: Text('Block this tag'.tl),
                  onTap: () => Navigator.of(context).pop('block_global'),
                ),
                ListTile(
                  leading: const Icon(Icons.filter_list_off),
                  title: Text('Block this tag on current source only'.tl),
                  onTap: () => Navigator.of(context).pop('block_source'),
                ),
              ],
            ),
          );
        },
      );

      if (result == 'map') {
        showTagMappingDialog(rawTag);
      } else if (result == 'block_global' || result == 'block_source') {
        final isSourceOnly = result == 'block_source';
        final targetSourceKey = isSourceOnly ? comic.sourceKey : null;

        String tagPattern = rawTag;
        String? rawNs;
        if (rawTag.contains(':')) {
          final parts = rawTag.split(':');
          rawNs = parts.first;
          tagPattern = parts.sublist(1).join(':');
        }

        final finalNs = resolveDefaultNamespace(targetSourceKey, rawNs);

        final rulesRaw = appdata.settings['comicFilterRules'];
        final List<Map<String, dynamic>> rulesJson = [];
        if (rulesRaw is List) {
          for (final e in rulesRaw) {
            if (e is Map<String, dynamic>) {
              rulesJson.add(Map<String, dynamic>.from(e));
            } else if (e is Map) {
              rulesJson.add(Map<String, dynamic>.from(e));
            }
          }
        }

        final existingIdx = rulesJson.indexWhere(
          (r) =>
              r['type'] == FilterRuleType.tag.name &&
              r['mode'] == FilterMode.exclude.name &&
              (r['pattern'] as String?)?.trim().toLowerCase() ==
                  tagPattern.trim().toLowerCase() &&
              (r['namespace'] ?? '') == (finalNs ?? '') &&
              (r['sourceKey'] ?? '') == (targetSourceKey ?? '') &&
              r['contexts'] == null,
        );

        if (existingIdx != -1) {
          rulesJson[existingIdx]['enabled'] = true;
          if (mounted)
            context.showMessage(message: 'Filter rule enabled and updated'.tl);
        } else {
          final newRule = ComicFilterRule(
            id: DateTime.now().microsecondsSinceEpoch.toString(),
            type: FilterRuleType.tag,
            mode: FilterMode.exclude,
            pattern: tagPattern,
            namespace: finalNs,
            sourceKey: targetSourceKey,
            contexts: null,
            enabled: true,
          );
          rulesJson.add(newRule.toJson());
          if (mounted)
            context.showMessage(message: 'Tag blocked successfully'.tl);
        }

        appdata.settings['comicFilterRules'] = rulesJson;
        appdata.saveData();
        ComicFilter.instance.invalidate();
        if (mounted) setState(() {});
      }
    }

    Future<void> openCategoryEditor(
      String categoryKey,
      String categoryTitle,
      List<String> originalValues,
    ) async {
      await LocalManager().cacheCategoryData(comic.sourceKey);
      // Try infer genre key from this comic's tags if not set yet
      try {
        final existingGenre = LocalManager().getGenreKey(comic.sourceKey);
        if (existingGenre == null) {
          await LocalManager().inferAndCacheGenreKey(
            comic.sourceKey,
            comic.tags,
          );
        }
      } catch (e) {
        // ignore
      }
      final customDimensionController = TextEditingController();

      await showDialog(
        context: context,
        builder: (dialogContext) {
          return StatefulBuilder(
            builder: (context, setDialogState) {
              final customDimensions = LocalManager().getAllDefinedDimensions();
              String? selectedDimension =
                  LocalManager().getCategoryDimension(
                    comic.sourceKey,
                    categoryKey,
                  ) ??
                  (LocalManager().getGenreKey(comic.sourceKey) == categoryKey
                      ? 'genre'
                      : null);
              return ContentDialog(
                title: 'Edit @cat'.tlParams({'cat': categoryTitle}),
                content: SizedBox(
                  width: 480,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Statistics dimension'.tl).paddingBottom(8),
                      Text(
                        'Author / Artist categories feed author topics, not content tags.'
                            .tl,
                      ).paddingBottom(8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ChoiceChip(
                            label: Text('Content genre'.tl),
                            selected: selectedDimension == 'genre',
                            onSelected: (_) async {
                              selectedDimension = 'genre';
                              await LocalManager().setCategoryDimension(
                                comic.sourceKey,
                                categoryKey,
                                'genre',
                              );
                              setDialogState(() {});
                              if (mounted) setState(() {});
                            },
                          ),
                          ChoiceChip(
                            label: Text('Author / Artist'.tl),
                            selected: selectedDimension == 'author',
                            onSelected: (_) async {
                              selectedDimension = 'author';
                              await LocalManager().setCategoryDimension(
                                comic.sourceKey,
                                categoryKey,
                                'author',
                              );
                              setDialogState(() {});
                              if (mounted) setState(() {});
                            },
                          ),
                          ChoiceChip(
                            label: Text('Region / form'.tl),
                            selected: selectedDimension == 'region',
                            onSelected: (_) async {
                              selectedDimension = 'region';
                              await LocalManager().setCategoryDimension(
                                comic.sourceKey,
                                categoryKey,
                                'region',
                              );
                              setDialogState(() {});
                              if (mounted) setState(() {});
                            },
                          ),
                          ChoiceChip(
                            label: Text(
                              'Category: @cat'.tlParams({'cat': categoryTitle}),
                            ),
                            selected: selectedDimension == categoryTitle,
                            onSelected: (_) async {
                              selectedDimension = categoryTitle;
                              await LocalManager().setCategoryDimension(
                                comic.sourceKey,
                                categoryKey,
                                categoryTitle,
                              );
                              setDialogState(() {});
                              if (mounted) setState(() {});
                            },
                          ),
                          ChoiceChip(
                            label: Text('Ignore in stats'.tl),
                            selected: selectedDimension == 'none',
                            onSelected: (_) async {
                              selectedDimension = 'none';
                              await LocalManager().setCategoryDimension(
                                comic.sourceKey,
                                categoryKey,
                                'none',
                              );
                              setDialogState(() {});
                              if (mounted) setState(() {});
                            },
                          ),
                        ],
                      ),
                      if (customDimensions.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: customDimensions
                                .where((d) => d != categoryTitle)
                                .map<Widget>((dim) {
                                  final isSelected = selectedDimension == dim;
                                  return GestureDetector(
                                    onLongPress: () async {
                                      final renameController =
                                          TextEditingController(text: dim);
                                      final result = await showDialog<bool>(
                                        context: context,
                                        builder: (context) => AlertDialog(
                                          title: Text('Manage dimension'.tl),
                                          content: SizedBox(
                                            width: 320,
                                            child: TextField(
                                              controller: renameController,
                                              decoration: InputDecoration(
                                                labelText: 'Dimension name'.tl,
                                              ),
                                            ),
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () async {
                                                final newName = renameController
                                                    .text
                                                    .trim();
                                                if (newName.isEmpty) {
                                                  Navigator.of(
                                                    context,
                                                  ).pop(false);
                                                  return;
                                                }
                                                if (newName != dim) {
                                                  await LocalManager()
                                                      .renameDimension(
                                                        dim,
                                                        newName,
                                                      );
                                                }
                                                if (context.mounted) {
                                                  Navigator.of(
                                                    context,
                                                  ).pop(true);
                                                }
                                              },
                                              child: Text('Rename'.tl),
                                            ),
                                            TextButton(
                                              onPressed: () async {
                                                await LocalManager()
                                                    .deleteDimension(dim);
                                                if (context.mounted) {
                                                  Navigator.of(
                                                    context,
                                                  ).pop(true);
                                                }
                                              },
                                              child: Text('Delete'.tl),
                                            ),
                                            TextButton(
                                              onPressed: () => Navigator.of(
                                                context,
                                              ).pop(false),
                                              child: Text('Cancel'.tl),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (result == true) {
                                        setDialogState(() {});
                                        if (mounted) setState(() {});
                                      }
                                    },
                                    child: ChoiceChip(
                                      label: Text(dim),
                                      selected: isSelected,
                                      onSelected: (_) async {
                                        selectedDimension = dim;
                                        await LocalManager()
                                            .setCategoryDimension(
                                              comic.sourceKey,
                                              categoryKey,
                                              dim,
                                            );
                                        setDialogState(() {});
                                        if (mounted) setState(() {});
                                      },
                                    ),
                                  );
                                })
                                .toList(),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: customDimensionController,
                                decoration: InputDecoration(
                                  hintText: 'Custom dimension'.tl,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.tonal(
                              onPressed: () async {
                                final value = customDimensionController.text
                                    .trim();
                                if (value.isEmpty) return;
                                selectedDimension = value;
                                await LocalManager().setCategoryDimension(
                                  comic.sourceKey,
                                  categoryKey,
                                  value,
                                );
                                customDimensionController.clear();
                                setDialogState(() {});
                                if (mounted) setState(() {});
                              },
                              child: Text('Apply'.tl),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  Button.outlined(
                    onPressed: dialogContext.pop,
                    child: Text('Close'.tl),
                  ),
                ],
              );
            },
          );
        },
      );
    }

    return SliverLazyToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(title: Text("Information".tl)),
          if (comic.stars != null)
            Row(
              children: [
                StarRating(value: comic.stars!, size: 24, onTap: starRating),
                const SizedBox(width: 8),
                Text(comic.stars!.toStringAsFixed(2)),
              ],
            ).paddingLeft(16).paddingVertical(8),
          // 每个标签类别独立一行渲染，避免不同类别混排。
          // customTags、长按映射和“+”按钮仅追加在“类型”行末。
          () {
            final widgets = <Widget>[];
            for (var e in comic.tags.entries) {
              final title = e.key.ts(comic.sourceKey);
              final configuredDimension = LocalManager().getCategoryDimension(
                comic.sourceKey,
                e.key,
              );
              final inferredDimension =
                  configuredDimension ??
                  (isTypeCategoryField(e.key, title) ? 'genre' : null);
              final normalizedTitle = title.toLowerCase();
              final bool hasTypeSemantic = isTypeCategoryField(e.key, title);
              final bool hasRegionSemantic =
                  normalizedTitle.contains('地') ||
                  normalizedTitle.contains('国') ||
                  normalizedTitle.contains('region') ||
                  normalizedTitle.contains('form') ||
                  normalizedTitle.contains('地区') ||
                  normalizedTitle.contains('国家');
              String displayTitle = title;
              if (configuredDimension == title) {
                displayTitle = title;
              } else if (configuredDimension != null &&
                  configuredDimension.trim().isNotEmpty &&
                  configuredDimension != 'genre' &&
                  configuredDimension != 'region' &&
                  configuredDimension != 'none') {
                displayTitle = '$title ($configuredDimension)';
              } else if (!hasTypeSemantic &&
                  inferredDimension == 'genre' &&
                  configuredDimension == 'genre') {
                displayTitle = '$title (题材)';
              } else if (!hasRegionSemantic &&
                  inferredDimension == 'region' &&
                  configuredDimension == 'region') {
                displayTitle = '$title (地区)';
              }
              final bool isTypeCategory;
              if (configuredDimension == 'none') {
                isTypeCategory = false;
              } else if (configuredDimension != null &&
                  configuredDimension.trim().isNotEmpty &&
                  configuredDimension != 'none') {
                isTypeCategory = true;
              } else {
                isTypeCategory = isTypeCategoryField(e.key, title);
              }
              final children = <Widget>[];
              if (e.value.isNotEmpty) {
                children.add(
                  buildTag(
                    text: displayTitle,
                    isTitle: true,
                    onLongPress: () =>
                        openCategoryEditor(e.key, title, e.value),
                  ),
                );
                for (var tag in e.value) {
                  final display = displayForTag(tag);
                  children.add(
                    buildTag(
                      text: display,
                      onTap: () => onTapTag(tag, e.key),
                      onLongPress: () => showTagActionMenu(tag),
                    ),
                  );
                }
              }

              // 如果这是“类型”类别，则在该行末尾追加自定义标签与“+”按钮
              if (isTypeCategory) {
                final customForCategory = LocalManager()
                    .getCustomTagsForCategory(comic.sourceKey, comic.id, e.key);
                for (var tag in customForCategory) {
                  if (!e.value.contains(tag)) {
                    children.add(
                      buildTag(
                        text: displayForTag(tag),
                        isCustom: true,
                        onLongPress: () => showTagActionMenu(tag),
                      ),
                    );
                  }
                }
                children.add(
                  buildTag(
                    text: '+',
                    isAddButton: true,
                    onTap: () async {
                      await refreshTagLibrary();
                      if (!mounted) return;
                      await showDialog(
                        context: context,
                        builder: (dialogContext) {
                          final customTagController = TextEditingController();
                          return DefaultTabController(
                            length: 2,
                            child: ContentDialog(
                              title: 'Add tag'.tl,
                              content: SizedBox(
                                width: 540,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const TabBar(
                                      tabs: [
                                        Tab(text: 'Library'),
                                        Tab(text: 'Custom'),
                                      ],
                                    ),
                                    SizedBox(
                                      height: 280,
                                      child: TabBarView(
                                        children: [
                                          // Library tab: 优先使用源的 categoryData（按分组显示），
                                          // 若无则回退到 known_tags 列表；另外在 categoryData 下方
                                          // 附加 known_tags 中未包含在官方分类里的“其他”分组。
                                          SingleChildScrollView(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                TextField(
                                                  decoration: InputDecoration(
                                                    hintText:
                                                        'Search known tags'.tl,
                                                  ),
                                                  onChanged: (value) {
                                                    setState(() {});
                                                  },
                                                ).paddingBottom(8),
                                                Builder(
                                                  builder: (context) {
                                                    final source =
                                                        ComicSource.find(
                                                          comic.sourceKey,
                                                        );
                                                    final cd =
                                                        source?.categoryData;
                                                    final catLabels =
                                                        <String>{};
                                                    final children = <Widget>[];
                                                    if (cd != null) {
                                                      for (final part
                                                          in cd.categories) {
                                                        children.add(
                                                          Text(
                                                            part.title,
                                                          ).paddingBottom(6),
                                                        );
                                                        final chips =
                                                            <Widget>[];
                                                        for (final ci
                                                            in part
                                                                .categories) {
                                                          catLabels.add(
                                                            ci.label,
                                                          );
                                                          chips.add(
                                                            ActionChip(
                                                              label: Text(
                                                                ci.label,
                                                              ),
                                                              onPressed: () async {
                                                                await LocalManager()
                                                                    .addCustomTags(
                                                                      comic
                                                                          .sourceKey,
                                                                      comic.id,
                                                                      [
                                                                        ci.label,
                                                                      ],
                                                                      categoryKey:
                                                                          e.key,
                                                                    );
                                                                if (mounted) {
                                                                  setState(
                                                                    () {},
                                                                  );
                                                                }
                                                                if (dialogContext
                                                                    .mounted) {
                                                                  dialogContext
                                                                      .pop();
                                                                }
                                                              },
                                                            ),
                                                          );
                                                        }
                                                        children.add(
                                                          Wrap(
                                                            spacing: 8,
                                                            runSpacing: 8,
                                                            children: chips,
                                                          ),
                                                        );
                                                        children.add(
                                                          const SizedBox(
                                                            height: 8,
                                                          ),
                                                        );
                                                      }
                                                    } else {
                                                      // 没有 categoryData（例如本地漫画），直接显示 known_tags
                                                      final chips = uniqueKnownTags.map((
                                                        tag,
                                                      ) {
                                                        return ActionChip(
                                                          label: Text(tag),
                                                          onPressed: () async {
                                                            await LocalManager()
                                                                .addCustomTags(
                                                                  comic
                                                                      .sourceKey,
                                                                  comic.id,
                                                                  [tag],
                                                                  categoryKey:
                                                                      e.key,
                                                                );
                                                            if (mounted) {
                                                              setState(() {});
                                                            }
                                                            if (dialogContext
                                                                .mounted) {
                                                              dialogContext
                                                                  .pop();
                                                            }
                                                          },
                                                        );
                                                      }).toList();
                                                      children.add(
                                                        Wrap(
                                                          spacing: 8,
                                                          runSpacing: 8,
                                                          children: chips,
                                                        ),
                                                      );
                                                    }

                                                    // 附加 "其他".tl 分组
                                                    final other =
                                                        uniqueKnownTags
                                                            .where(
                                                              (t) => !catLabels
                                                                  .contains(t),
                                                            )
                                                            .toList();
                                                    if (other.isNotEmpty &&
                                                        cd != null) {
                                                      children.add(
                                                        const SizedBox(
                                                          height: 6,
                                                        ),
                                                      );
                                                      children.add(
                                                        Text(
                                                          'Other'.tl,
                                                        ).paddingBottom(6),
                                                      );
                                                      children.add(
                                                        Wrap(
                                                          spacing: 8,
                                                          runSpacing: 8,
                                                          children: other.map((
                                                            tag,
                                                          ) {
                                                            return ActionChip(
                                                              label: Text(tag),
                                                              onPressed: () async {
                                                                await LocalManager()
                                                                    .addCustomTags(
                                                                      comic
                                                                          .sourceKey,
                                                                      comic.id,
                                                                      [tag],
                                                                    );
                                                                if (mounted) {
                                                                  setState(
                                                                    () {},
                                                                  );
                                                                }
                                                                if (dialogContext
                                                                    .mounted) {
                                                                  dialogContext
                                                                      .pop();
                                                                }
                                                              },
                                                            );
                                                          }).toList(),
                                                        ),
                                                      );
                                                    }

                                                    return Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: children,
                                                    );
                                                  },
                                                ),
                                              ],
                                            ),
                                          ),
                                          Column(
                                            children: [
                                              TextField(
                                                controller: customTagController,
                                                autofocus: true,
                                                decoration: InputDecoration(
                                                  hintText:
                                                      'Enter custom tag'.tl,
                                                ),
                                              ).paddingBottom(8),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              actions: [
                                Button.outlined(
                                  onPressed: () {
                                    customTagController.dispose();
                                    dialogContext.pop();
                                  },
                                  child: Text('Cancel'.tl),
                                ),
                                Button.filled(
                                  onPressed: () async {
                                    final tag = customTagController.text.trim();
                                    if (tag.isNotEmpty) {
                                      await LocalManager().addCustomTags(
                                        comic.sourceKey,
                                        comic.id,
                                        [tag],
                                        categoryKey: e.key,
                                      );
                                      if (mounted) {
                                        setState(() {});
                                      }
                                    }
                                    customTagController.dispose();
                                    if (dialogContext.mounted) {
                                      dialogContext.pop();
                                    }
                                  },
                                  child: Text('Add'.tl),
                                ),
                              ],
                            ),
                          );
                        },
                      );
                    },
                  ),
                );
              }

              if (children.isNotEmpty) {
                widgets.add(buildWrap(children: children));
              }
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: widgets,
            );
          }(),
          if (comic.uploader != null)
            buildWrap(
              children: [
                buildTag(text: 'Uploader'.tl, isTitle: true),
                buildTag(text: comic.uploader!),
              ],
            ),
          if (comic.uploadTime != null)
            buildWrap(
              children: [
                buildTag(text: 'Upload Time'.tl, isTitle: true),
                buildTag(text: formatTime(comic.uploadTime!)),
              ],
            ),
          if (comic.updateTime != null)
            buildWrap(
              children: [
                buildTag(text: 'Update Time'.tl, isTitle: true),
                buildTag(text: formatTime(comic.updateTime!)),
              ],
            ),
          if (comic.maxPage != null)
            buildWrap(
              children: [
                buildTag(text: 'Pages'.tl, isTitle: true),
                buildTag(text: comic.maxPage.toString()),
              ],
            ),
          const SizedBox(height: 12),
          const Divider(),
        ],
      ),
    );
  }

  Widget buildChapters() {
    if (comic.chapters == null) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    return _ComicChapters(
      history: history,
      groupedMode: comic.chapters!.isGrouped,
    );
  }

  Widget buildThumbnails() {
    if (comic.thumbnails == null &&
        comicSourceOrNull?.loadComicThumbnail == null) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    return const _ComicThumbnails();
  }

  Widget buildRecommend() {
    final recommends = comic.recommend;
    if (recommends == null || recommends.isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    // 仅过滤掉自身，防止数据源自推荐
    final validRecommends = recommends
        .where((item) => item.id != comic.id)
        .toList();
    if (validRecommends.isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: ListTile(title: Text("Related".tl))),
        SliverGridComics(
          comics: validRecommends,
          onTap: (comic, heroID) {
            TabRouter.openComic(
              id: comic.id,
              sourceKey: comic.sourceKey,
              cover: comic.cover,
              title: comic.title,
              heroID: heroID,
            );
          },
        ),
      ],
    );
  }

  Widget buildComments() {
    if (comic.comments == null || comic.comments!.isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    return _CommentsPart(comments: comic.comments!, showMore: showComments);
  }

  void _viewCover(BuildContext context) {
    final imageProvider = CachedImageProvider(
      widget.cover ?? comic.cover,
      sourceKey: comic.sourceKey,
      cid: comic.id,
    );

    context.to(
      () => _CoverViewer(
        imageProvider: imageProvider,
        title: comic.title,
        heroTag: comicCoverHeroTag(comic.sourceKey, comic.id, widget.heroID),
      ),
    );
  }

  void _saveCover(BuildContext context) async {
    try {
      final imageProvider = CachedImageProvider(
        widget.cover ?? comic.cover,
        sourceKey: comic.sourceKey,
        cid: comic.id,
      );

      final imageStream = imageProvider.resolve(const ImageConfiguration());
      final completer = Completer<Uint8List>();

      imageStream.addListener(
        ImageStreamListener((ImageInfo info, bool _) async {
          final byteData = await info.image.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (byteData != null) {
            completer.complete(byteData.buffer.asUint8List());
          }
        }),
      );

      final data = await completer.future;
      final fileType = detectFileType(data);
      await saveFile(filename: "cover${fileType.ext}", data: data);
    } catch (e) {
      if (context.mounted) {
        context.showMessage(message: "Error".tl);
      }
    }
  }
}

// _GeometricArtCollage extracted to XGridBackground in
// lib/pages/comic_details_page/xgrid_background.dart

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.text,
    required this.onPressed,
    this.onLongPressed,
    this.activeIcon,
    this.isActive,
    this.iconColor,
  });

  final Widget icon;

  final Widget? activeIcon;

  final bool? isActive;

  final String text;

  final void Function() onPressed;

  final Color? iconColor;

  final void Function()? onLongPressed;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: context.colorScheme.outlineVariant,
          width: 0.6,
        ),
      ),
      child: InkWell(
        onTap: onPressed,
        onLongPress: onLongPressed,
        borderRadius: BorderRadius.circular(18),
        child: IconTheme.merge(
          data: IconThemeData(size: 20, color: iconColor),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              (isActive ?? false) ? (activeIcon ?? icon) : icon,
              const SizedBox(width: 8),
              Text(text),
            ],
          ).paddingHorizontal(16),
        ),
      ),
    );
  }
}

class _SelectDownloadChapter extends StatefulWidget {
  const _SelectDownloadChapter(this.eps, this.finishSelect, this.downloadedEps);

  final List<String> eps;
  final void Function(List<int>) finishSelect;
  final List<int> downloadedEps;

  @override
  State<_SelectDownloadChapter> createState() => _SelectDownloadChapterState();
}

class _SelectDownloadChapterState extends State<_SelectDownloadChapter> {
  List<int> selected = [];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: Appbar(
        title: Text("Download".tl),
        backgroundColor: context.colorScheme.surfaceContainerLow,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ListView.builder(
              padding: EdgeInsets.zero,
              itemCount: widget.eps.length,
              itemBuilder: (context, i) {
                return CheckboxListTile(
                  title: Text(widget.eps[i]),
                  value:
                      selected.contains(i) || widget.downloadedEps.contains(i),
                  onChanged: widget.downloadedEps.contains(i)
                      ? null
                      : (v) {
                          setState(() {
                            if (selected.contains(i)) {
                              selected.remove(i);
                            } else {
                              selected.add(i);
                            }
                          });
                        },
                );
              },
            ),
          ),
          Container(
            height: 50,
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: context.colorScheme.outlineVariant),
              ),
            ),
            child: Row(
              children: [
                const SizedBox(width: 16),
                Expanded(
                  child: TextButton(
                    onPressed: () {
                      var res = <int>[];
                      for (int i = 0; i < widget.eps.length; i++) {
                        if (!widget.downloadedEps.contains(i)) {
                          res.add(i);
                        }
                      }
                      widget.finishSelect(res);
                      context.pop();
                    },
                    child: Text("Download All".tl),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: FilledButton(
                    onPressed: selected.isEmpty
                        ? null
                        : () {
                            widget.finishSelect(selected);
                            context.pop();
                          },
                    child: Text("Download Selected".tl),
                  ),
                ),
                const SizedBox(width: 16),
              ],
            ),
          ),
          SizedBox(height: MediaQuery.of(context).padding.bottom),
        ],
      ),
    );
  }
}

class _ComicPageLoadingPlaceHolder extends StatelessWidget {
  const _ComicPageLoadingPlaceHolder({
    this.cover,
    this.title,
    required this.sourceKey,
    required this.cid,
    this.heroID,
  });

  final String? cover;

  final String? title;

  final String sourceKey;

  final String cid;

  final int? heroID;

  @override
  Widget build(BuildContext context) {
    Widget buildContainer(
      double? width,
      double? height, {
      Color? color,
      double? radius,
    }) {
      return Container(
        height: height,
        width: width,
        decoration: BoxDecoration(
          color: color ?? context.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(radius ?? 4),
        ),
      );
    }

    return Shimmer(
      color: context.isDarkMode ? Colors.grey.shade700 : Colors.white,
      child: Column(
        children: [
          Appbar(title: Text(""), backgroundColor: context.colorScheme.surface),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(width: 16),
              buildImage(context),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (title != null)
                      Text(title ?? "", style: ts.s18)
                    else
                      buildContainer(200, 25),
                    const SizedBox(height: 8),
                    buildContainer(80, 20),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (context.width < changePoint)
            Row(
              children: [
                Expanded(child: buildContainer(null, 36, radius: 18)),
                const SizedBox(width: 16),
                Expanded(child: buildContainer(null, 36, radius: 18)),
              ],
            ).paddingHorizontal(16),
          const Divider(),
          const SizedBox(height: 8),
          Center(
            child: CircularProgressIndicator(
              strokeWidth: 2.4,
            ).fixHeight(24).fixWidth(24),
          ),
        ],
      ),
    );
  }

  Widget buildImage(BuildContext context) {
    Widget child;
    if (cover != null) {
      child = AnimatedImage(
        image: CachedImageProvider(cover!, sourceKey: sourceKey, cid: cid),
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
      );
    } else {
      child = const SizedBox();
    }

    final imageShell = Container(
      decoration: BoxDecoration(
        color: context.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(8),
        boxShadow: [
          BoxShadow(
            color: context.colorScheme.outlineVariant,
            blurRadius: 1,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      height: 144,
      width: 144 * 0.72,
      clipBehavior: Clip.antiAlias,
      child: child,
    );

    return imageShell;
  }
}
