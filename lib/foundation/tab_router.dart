import 'package:flutter/material.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/app_page_route.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/desktop_manager.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/tab_group.dart';
import 'package:venera/foundation/tab_system.dart';
import 'package:venera/pages/aggregated_search_page.dart';
import 'package:venera/pages/categories_page.dart';
import 'package:venera/pages/category_comics_page.dart';
import 'package:venera/pages/explore_page.dart';
import 'package:venera/pages/favorites/favorites_page.dart';
import 'package:venera/pages/home_page.dart';
import 'package:venera/pages/reading_timeline/records_hub_page.dart';
import 'package:venera/pages/search_page.dart';
import 'package:venera/pages/search_result_page.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/utils/translations.dart';

class TabRouter {
  TabRouter._();

  static bool _hasSinglePaneOverride = false;
  static TabPaneController? _singlePaneOverride;
  static bool _overrideCallbackRegistered = false;

  static void _ensureOverrideCallbackRegistered() {
    if (_overrideCallbackRegistered) return;
    _overrideCallbackRegistered = true;
    DesktopManager.instance.registerOverrideClearCallback(
      clearControllerOverrides,
    );
  }

  static void clearControllerOverrides() {
    _hasSinglePaneOverride = false;
    _singlePaneOverride = null;
  }

  static TabPaneController? get singlePaneController {
    _ensureOverrideCallbackRegistered();
    return _hasSinglePaneOverride
        ? _singlePaneOverride
        : DesktopManager.instance.activeDesktop.leftController;
  }

  static set singlePaneController(TabPaneController? value) {
    _ensureOverrideCallbackRegistered();
    _hasSinglePaneOverride = true;
    _singlePaneOverride = value;
  }

  static bool get _isLegacySinglePaneOverrideActive =>
      !DesktopManager.instance.isWorkspaceShellMounted &&
      _hasSinglePaneOverride &&
      _singlePaneOverride != null &&
      !TabletDualPaneController.hasExplicitDualOverrides;

  static bool _sessionProvidersInitialized = false;

  static void ensureSessionProvidersInitialized() {
    // Group definitions must load before any session restore validates
    // groupId references (Phase 1C-1).
    TabGroupManager.instance.init();
    if (_sessionProvidersInitialized) return;
    _sessionProvidersInitialized = true;
    TabSessionManager.singleControllerProvider = () => singlePaneController;
    TabSessionManager.leftControllerProvider = () =>
        _isLegacySinglePaneOverrideActive
            ? null
            : TabletDualPaneController.leftTabController;
    TabSessionManager.rightControllerProvider = () =>
        _isLegacySinglePaneOverrideActive
            ? null
            : TabletDualPaneController.rightTabController;
    TabSessionManager.isDualPaneProvider = () {
      if (DesktopManager.instance.isWorkspaceShellMounted) {
        return TabletDualPaneController.isDualPaneUIActive;
      }
      if (_isLegacySinglePaneOverrideActive) {
        return false;
      }
      return TabletDualPaneController.leftTabController != null &&
          TabletDualPaneController.rightTabController != null;
    };
    TabSessionManager.tabletTabModeProvider =
        () => TabletDualPaneController.tabletTabMode;
    TabSessionManager.hasLegacyControllerOverridesProvider = () =>
        (_hasSinglePaneOverride && _singlePaneOverride != null) ||
        TabletDualPaneController.hasExplicitDualOverrides;
    TabSessionManager.tabFactory = (
      intent, {
      tabId,
      snapshot,
      isRestored = false,
      hydrateImmediately = true,
      originPane,
      listCacheEntryId,
      listQueryIdentity,
    }) =>
        createTabFromIntent(
          intent,
          tabId: tabId,
          snapshot: snapshot,
          isRestored: isRestored,
          hydrateImmediately: hydrateImmediately,
          originPane: originPane,
          listCacheEntryId: listCacheEntryId,
          listQueryIdentity: listQueryIdentity,
        );
  }

  static Future<void> handleLaunchSession({
    bool? isDualPane,
    String? tabletTabMode,
  }) async {
    ensureSessionProvidersInitialized();
    await TabSessionManager.instance.handleLaunchSession(
      isDualPane: isDualPane,
      tabletTabMode: tabletTabMode,
    );
  }

  static Future<bool> tryHandleLaunchSessionAfterControllersReady({
    required bool expectDualPane,
    String? tabletTabMode,
  }) async {
    ensureSessionProvidersInitialized();
    final manager = TabSessionManager.instance;
    if (manager.hasHandledLaunch || manager.isHandlingLaunch) {
      return false;
    }

    if (expectDualPane) {
      final left = TabletDualPaneController.leftTabController;
      final right = TabletDualPaneController.rightTabController;
      if (left == null || right == null) {
        return false;
      }
    } else {
      final single = singlePaneController;
      if (single == null) {
        return false;
      }
    }

    await manager.handleLaunchSession(
      isDualPane: expectDualPane,
      tabletTabMode: tabletTabMode,
    );
    return manager.hasHandledLaunch;
  }

  static Future<void> restoreLastSession() async {
    ensureSessionProvidersInitialized();
    await TabSessionManager.instance.restoreLastSession();
  }

  static WorkspaceHistoryRecord? saveCurrentPaneWorkspaceHistory(
    TabPaneController controller,
  ) {
    ensureSessionProvidersInitialized();
    return WorkspaceHistoryManager.instance.saveManualForController(controller);
  }

  static Future<WorkspaceRestoreStatus> restoreWorkspaceHistory(
    WorkspaceHistoryRecord record, {
    String? targetSide,
  }) async {
    ensureSessionProvidersInitialized();
    return TabSessionManager.instance.restoreWorkspaceHistory(
      record,
      targetSide: targetSide,
    );
  }

  static WorkspaceBookmark? saveWorkspaceBookmark(
    TabPaneController controller, {
    String? name,
    int? savedAt,
  }) {
    ensureSessionProvidersInitialized();
    return WorkspaceBookmarkManager.instance.saveManualForController(
      controller,
      name: name,
      savedAt: savedAt,
    );
  }

  static Future<WorkspaceRestoreStatus> restoreWorkspaceBookmark(
    WorkspaceBookmark bookmark, {
    String? targetSide,
  }) async {
    ensureSessionProvidersInitialized();
    return TabSessionManager.instance.restoreWorkspaceBookmark(
      bookmark,
      targetSide: targetSide,
    );
  }

  static TabPaneController? get listController {
    if (_isLegacySinglePaneOverrideActive) {
      return singlePaneController;
    }
    final dualActive = DesktopManager.instance.isWorkspaceShellMounted
        ? TabletDualPaneController.isDualPaneUIActive
        : TabletDualPaneController.enabled;
    if (dualActive && TabletDualPaneController.leftTabController != null) {
      return TabletDualPaneController.leftTabController;
    }
    return singlePaneController;
  }

  static void openListResult({
    required String id,
    required String title,
    String? subtitle,
    String? cover,
    TabIntent? intent,
    required IconData icon,
    required Widget Function() builder,
    BuildContext? fallbackContext,
    TabProgressSnapshot? snapshot,
    bool isRestored = false,
    String? listCacheEntryId,
    String? listQueryIdentity,
    String? groupId,
  }) {
    final tabsEnabled = appdata.settings['tabsEnabled'] == true;
    final mode = (appdata.settings['listResultOpenMode'] ?? 'newTab').toString();
    final controller = listController;

    if (tabsEnabled && controller != null) {
      if (mode == 'newTab') {
        final existingIdx = controller.tabs.indexWhere((t) => t.id == id);
        if (existingIdx >= 0) {
          final tab = controller.tabs[existingIdx];
          if (snapshot != null) {
            tab.progressSnapshot = tab.progressSnapshot?.copyWith(
                  pageIndex: snapshot.pageIndex,
                  scrollOffset: snapshot.scrollOffset,
                  primaryAnchor: snapshot.primaryAnchor,
                  prevNeighbors: snapshot.prevNeighbors,
                  nextNeighbors: snapshot.nextNeighbors,
                ) ??
                snapshot;
          }
          if (listCacheEntryId != null) {
            tab.listCacheEntryId = listCacheEntryId;
          }
          if (listQueryIdentity != null) {
            tab.listQueryIdentity = listQueryIdentity;
          }
          if (groupId != null) {
            tab.groupId = TabGroupManager.instance.validate(groupId);
          }
          tab.historySyncUnlocked = !isRestored;
          controller.selectTab(existingIdx, refreshActivation: true);
          return;
        }

        final tab = TabItem(
          id: id,
          title: title,
          subtitle: subtitle,
          cover: cover,
          intent: intent,
          groupId: TabGroupManager.instance.validate(groupId),
          icon: icon,
          initialWidget: builder(),
          listCacheEntryId: listCacheEntryId,
          listQueryIdentity: listQueryIdentity,
        );
        if (snapshot != null) {
          tab.progressSnapshot = snapshot;
        }
        tab.historySyncUnlocked = !isRestored;
        controller.addTab(tab, activate: true);
        return;
      }

      if (mode == 'currentTab' && controller.activeTab != null) {
        if (snapshot != null) {
          controller.activeTab!.progressSnapshot = controller.activeTab!.progressSnapshot?.copyWith(
                pageIndex: snapshot.pageIndex,
                scrollOffset: snapshot.scrollOffset,
                primaryAnchor: snapshot.primaryAnchor,
                prevNeighbors: snapshot.prevNeighbors,
                nextNeighbors: snapshot.nextNeighbors,
              ) ??
              snapshot;
        }
        controller.activeTab!.historySyncUnlocked = !isRestored;
        final nav = controller.activeTab!.navigatorKey.currentState;
        if (nav != null) {
          nav.push(AppPageRoute(builder: (_) => builder()));
          return;
        }
      }
    }

    fallbackContext?.to(builder);
  }

  static String formatSearchTitle(String text) => text;

  static String formatCategoryTitle(String category, String sourceKey) {
    final sourceName = ComicSource.find(sourceKey)?.name;
    if (sourceName != null && sourceName.isNotEmpty) {
      return '$category · $sourceName';
    }
    return category;
  }

  static void openAggregatedSearch({
    required String keyword,
    BuildContext? fallbackContext,
    TabProgressSnapshot? snapshot,
    bool isRestored = false,
    String? groupId,
  }) {
    final context = fallbackContext ??
        App.mainNavigatorKey?.currentContext ??
        (App.rootNavigatorKey.currentState != null ? App.rootContext : null);
    final id = 'agg_search_$keyword';
    final title = formatSearchTitle(keyword);
    openListResult(
      id: id,
      title: title,
      subtitle: 'Aggregated Search'.tl,
      intent: TabIntent(
        type: 'agg_search',
        title: title,
        subtitle: 'Aggregated Search'.tl,
        params: {'keyword': keyword},
      ),
      icon: Icons.search,
      builder: () => AggregatedSearchPage(keyword: keyword),
      fallbackContext: context,
      snapshot: snapshot,
      isRestored: isRestored,
      groupId: groupId,
    );
  }

  static void openSearch({
    required String text,
    required String sourceKey,
    List<String>? options,
    BuildContext? fallbackContext,
    TabProgressSnapshot? snapshot,
    bool isRestored = false,
    String? listCacheEntryId,
    String? listQueryIdentity,
    String? groupId,
  }) {
    final context = fallbackContext ??
        App.mainNavigatorKey?.currentContext ??
        (App.rootNavigatorKey.currentState != null ? App.rootContext : null);
    final optionsList = List<String>.from(options ?? const []);
    final id = 'search_${sourceKey}_${text}_${optionsList.join(",")}';
    final title = formatSearchTitle(text);
    final sourceName = ComicSource.find(sourceKey)?.name ?? sourceKey;
    openListResult(
      id: id,
      title: title,
      subtitle: sourceName,
      intent: TabIntent(
        type: 'search',
        title: title,
        subtitle: sourceName,
        sourceKey: sourceKey,
        params: {
          'text': text,
          'sourceKey': sourceKey,
          'options': List<String>.from(optionsList),
        },
      ),
      icon: Icons.search,
      builder: () => SearchResultPage(
        text: text,
        sourceKey: sourceKey,
        options: List<String>.from(optionsList),
      ),
      fallbackContext: context,
      snapshot: snapshot,
      isRestored: isRestored,
      listCacheEntryId: listCacheEntryId,
      listQueryIdentity: listQueryIdentity,
      groupId: groupId,
    );
  }

  static void openCategory({
    required String categoryKey,
    required String category,
    required String sourceKey,
    List<String>? options,
    dynamic param,
    BuildContext? fallbackContext,
    TabProgressSnapshot? snapshot,
    bool isRestored = false,
    String? listCacheEntryId,
    String? listQueryIdentity,
    String? groupId,
  }) {
    final context = fallbackContext ??
        App.mainNavigatorKey?.currentContext ??
        (App.rootNavigatorKey.currentState != null ? App.rootContext : null);
    final optionsList = options ?? [];
    final id = 'category_${sourceKey}_${categoryKey}_${category}_$param';
    final title = formatCategoryTitle(category, sourceKey);
    final sourceName = ComicSource.find(sourceKey)?.name ?? sourceKey;
    openListResult(
      id: id,
      title: title,
      subtitle: sourceName,
      intent: TabIntent(
        type: 'category',
        title: title,
        subtitle: sourceName,
        sourceKey: sourceKey,
        params: {
          'categoryKey': categoryKey,
          'category': category,
          'sourceKey': sourceKey,
          'options': optionsList,
          'param': param,
        },
      ),
      icon: Icons.category,
      builder: () => CategoryComicsPage(
        categoryKey: categoryKey,
        category: category,
        options: optionsList,
        param: param,
        sourceKey: sourceKey,
      ),
      fallbackContext: context,
      snapshot: snapshot,
      isRestored: isRestored,
      listCacheEntryId: listCacheEntryId,
      listQueryIdentity: listQueryIdentity,
      groupId: groupId,
    );
  }

  static void openJumpTarget(PageJumpTarget target, [BuildContext? fallbackContext]) {
    final context =
        fallbackContext ??
        App.mainNavigatorKey?.currentContext ??
        (App.rootNavigatorKey.currentState != null ? App.rootContext : null);
    if (target.page == 'search') {
      final text =
          target.attributes?['text'] ?? target.attributes?['keyword'] ?? '';
      final rawOptions = target.attributes?['options'];
      final options =
          rawOptions != null ? List<String>.from(rawOptions) : <String>[];
      openSearch(
        text: text.toString(),
        sourceKey: target.sourceKey,
        options: options,
        fallbackContext: context,
      );
      return;
    }

    if (target.page == 'category') {
      final source = ComicSource.find(target.sourceKey);
      final key = source?.categoryData?.key ?? '';
      final category = (target.attributes?['category'] ?? '').toString();
      final rawOptions = target.attributes?['options'];
      final options =
          rawOptions != null ? List<String>.from(rawOptions) : <String>[];
      final param = target.attributes?['param'];
      openCategory(
        categoryKey: key,
        category: category,
        sourceKey: target.sourceKey,
        options: options,
        param: param,
        fallbackContext: context,
      );
      return;
    }

    if (context != null) {
      target.jump(context);
    }
  }

  static void navigateByTarget(PageJumpTarget target, [BuildContext? context]) {
    openJumpTarget(target, context);
  }

  /// Opens a Comic details page respecting Universal Tab settings and comicDetailOpenMode.
  static void openComic({
    required String id,
    required String sourceKey,
    String? cover,
    String? title,
    int? heroID,
    BuildContext? fallbackContext,
    TabProgressSnapshot? snapshot,
    bool isRestored = false,
    String? groupId,
  }) {
    final dualActive = !_isLegacySinglePaneOverrideActive &&
        (DesktopManager.instance.isWorkspaceShellMounted
            ? TabletDualPaneController.isDualPaneUIActive
            : TabletDualPaneController.enabled);
    if (dualActive) {
      TabletDualPaneController.openComicFromList(
        id: id,
        sourceKey: sourceKey,
        cover: cover,
        title: title,
        heroID: heroID,
        snapshot: snapshot,
        isRestored: isRestored,
        groupId: groupId,
      );
      return;
    }

    final comicWidget = ComicPage(
      id: id,
      sourceKey: sourceKey,
      cover: cover,
      title: title,
      heroID: heroID,
    );

    final tabsEnabled = appdata.settings['tabsEnabled'] == true;
    final mode = (appdata.settings['comicDetailOpenMode'] ?? 'currentTab').toString();
    final controller = singlePaneController;

    if (tabsEnabled && controller != null) {
      if (mode == 'newTab') {
        final tabId = 'comic_${sourceKey}_$id';
        final existingIdx = controller.tabs.indexWhere((t) => t.id == tabId);
        if (existingIdx >= 0) {
          final tab = controller.tabs[existingIdx];
          if (snapshot != null) {
            tab.progressSnapshot = snapshot;
          }
          if (groupId != null) {
            tab.groupId = TabGroupManager.instance.validate(groupId);
          }
          tab.historySyncUnlocked = !isRestored;
          controller.selectTab(existingIdx, refreshActivation: true);
          return;
        }

        final comicTitle = title ?? 'Comic';
        final sourceName = ComicSource.find(sourceKey)?.name ?? sourceKey;
        final tab = TabItem(
          id: tabId,
          title: comicTitle,
          subtitle: sourceName,
          cover: cover,
          intent: TabIntent(
            type: 'comic',
            title: comicTitle,
            subtitle: sourceName,
            sourceKey: sourceKey,
            cover: cover,
            params: {
              'id': id,
              'sourceKey': sourceKey,
              'title': title,
              'cover': cover,
              'heroID': heroID,
            },
          ),
          groupId: TabGroupManager.instance.validate(groupId),
          icon: Icons.menu_book,
          initialWidget: comicWidget,
        );
        if (snapshot != null) {
          tab.progressSnapshot = snapshot;
        }
        tab.historySyncUnlocked = !isRestored;
        controller.addTab(tab, activate: true);
        return;
      }

      // Default: currentTab
      if (controller.activeTab != null) {
        if (snapshot != null) {
          controller.activeTab!.progressSnapshot = snapshot;
        }
        controller.activeTab!.historySyncUnlocked = !isRestored;
        final nav = controller.activeTab!.navigatorKey.currentState;
        if (nav != null) {
          nav.push(AppPageRoute(builder: (_) => comicWidget));
          return;
        }
      }
    }

    final context = fallbackContext ??
        App.mainNavigatorKey?.currentContext ??
        (App.rootNavigatorKey.currentState != null ? App.rootContext : null);
    if (context != null) {
      context.to(() => comicWidget);
    }
  }

  /// Reopens a page from TabIntent with optional progress snapshot
  static void openIntent(
    TabIntent intent, {
    TabProgressSnapshot? snapshot,
    BuildContext? fallbackContext,
    bool isRestored = false,
    String? listCacheEntryId,
    String? listQueryIdentity,
    String? groupId,
  }) {
    final context = fallbackContext ??
        App.mainNavigatorKey?.currentContext ??
        (App.rootNavigatorKey.currentState != null ? App.rootContext : null);

    // Convert legacy intent.params to TabProgressSnapshot if snapshot == null
    TabProgressSnapshot? effectivePassedSnapshot = snapshot;
    if (effectivePassedSnapshot == null) {
      final legacyEp = (intent.params['ep'] as num?)?.toInt();
      final legacyPage = (intent.params['page'] as num?)?.toInt();
      final legacyGroup = (intent.params['group'] as num?)?.toInt();
      if (legacyEp != null || legacyPage != null || legacyGroup != null) {
        effectivePassedSnapshot = TabProgressSnapshot(
          ep: legacyEp,
          page: legacyPage,
          group: legacyGroup,
        );
      }
    }

    if (intent.type == 'search') {
      final text = intent.params['text']?.toString() ?? intent.title;
      final sourceKey = intent.sourceKey ?? intent.params['sourceKey']?.toString() ?? '';
      final rawOptions = intent.params['options'];
      final List<String> options = (rawOptions is List)
          ? rawOptions.map((e) => e.toString()).toList()
          : <String>[];
      openSearch(
        text: text,
        sourceKey: sourceKey,
        options: options,
        fallbackContext: context,
        snapshot: effectivePassedSnapshot,
        isRestored: isRestored,
        listCacheEntryId: listCacheEntryId,
        listQueryIdentity: listQueryIdentity,
        groupId: groupId,
      );
      return;
    }

    if (intent.type == 'agg_search') {
      final keyword = intent.params['keyword']?.toString() ?? intent.title;
      openAggregatedSearch(
        keyword: keyword,
        fallbackContext: context,
        snapshot: effectivePassedSnapshot,
        isRestored: isRestored,
        groupId: groupId,
      );
      return;
    }

    if (intent.type == 'category') {
      final categoryKey = intent.params['categoryKey']?.toString() ?? '';
      final category = intent.params['category']?.toString() ?? intent.title;
      final sourceKey = intent.sourceKey ?? intent.params['sourceKey']?.toString() ?? '';
      final rawOptions = intent.params['options'];
      final List<String> options = (rawOptions is List)
          ? rawOptions.map((e) => e.toString()).toList()
          : <String>[];
      final param = intent.params['param'];
      openCategory(
        categoryKey: categoryKey,
        category: category,
        sourceKey: sourceKey,
        options: options,
        param: param,
        fallbackContext: context,
        snapshot: effectivePassedSnapshot,
        isRestored: isRestored,
        listCacheEntryId: listCacheEntryId,
        listQueryIdentity: listQueryIdentity,
        groupId: groupId,
      );
      return;
    }

    if (intent.type == 'comic') {
      final id = intent.params['id']?.toString() ?? '';
      final sourceKey = intent.sourceKey ?? intent.params['sourceKey']?.toString() ?? '';
      openComic(
        id: id,
        sourceKey: sourceKey,
        cover: intent.cover,
        title: intent.title,
        fallbackContext: context,
        snapshot: effectivePassedSnapshot,
        isRestored: isRestored,
        groupId: groupId,
      );
      return;
    }

    if (intent.type == 'reader') {
      final cid = intent.params['cid']?.toString() ?? intent.params['id']?.toString() ?? '';
      final sourceKey = intent.sourceKey ?? intent.params['sourceKey']?.toString() ?? '';

      // Determine hostTab BEFORE async loadComicInfo:
      TabItem? hostTab;
      if (fallbackContext != null) {
        hostTab = TabItemScope.of(fallbackContext);
      }
      if (hostTab == null) {
        final dualActive = !_isLegacySinglePaneOverrideActive &&
            (DesktopManager.instance.isWorkspaceShellMounted
                ? TabletDualPaneController.isDualPaneUIActive
                : TabletDualPaneController.enabled);
        if (dualActive &&
            TabletDualPaneController.tabsEnabled &&
            TabletDualPaneController.tabletTabMode == 'bothPanes') {
          final rightController = TabletDualPaneController.rightTabController;
          if (rightController != null) {
            final idx = rightController.tabs.indexWhere(
              (t) => t.matchesComic(sourceKey, cid),
            );
            if (idx >= 0) {
              hostTab = rightController.tabs[idx];
            }
          }
          if (hostTab == null && TabletDualPaneController.leftTabController != null) {
            final leftController = TabletDualPaneController.leftTabController!;
            final idx = leftController.tabs.indexWhere(
              (t) => t.matchesComic(sourceKey, cid),
            );
            if (idx >= 0) {
              hostTab = leftController.tabs[idx];
            }
          }
        } else {
          final targetPaneController = singlePaneController;
          if (targetPaneController != null) {
            final idx = targetPaneController.tabs.indexWhere(
              (t) => t.matchesComic(sourceKey, cid),
            );
            if (idx >= 0) {
              hostTab = targetPaneController.tabs[idx];
            }
          }
        }
      }

      if (hostTab != null) {
        if (effectivePassedSnapshot != null) {
          hostTab.progressSnapshot = effectivePassedSnapshot;
        }
        hostTab.historySyncUnlocked = !isRestored;
      }

      // initialSnapshot > HistoryManager > 默认起始位置 (field-by-field)
      final history = HistoryManager().find(cid, ComicType.fromKey(sourceKey));
      final effectiveSnapshot = effectivePassedSnapshot ?? hostTab?.progressSnapshot;

      final ep = effectiveSnapshot?.ep ??
          (history != null && history.ep > 0 ? history.ep : null) ??
          (intent.params['ep'] as num?)?.toInt() ??
          1;
      final page = effectiveSnapshot?.page ??
          (history != null && history.page > 0 ? history.page : null) ??
          (intent.params['page'] as num?)?.toInt() ??
          1;
      final group = effectiveSnapshot?.group ??
          (history != null && history.group != null && history.group! > 0
              ? history.group
              : null) ??
          (intent.params['group'] as num?)?.toInt();

      final isLocked = isRestored ||
          (effectiveSnapshot != null &&
              !(hostTab?.historySyncUnlocked ?? false));

      final source = ComicSource.find(sourceKey);
      if (source != null && source.loadComicInfo != null) {
        source.loadComicInfo!(cid).then((res) {
          if (res.success) {
            final comic = res.data;
            final useHistory = history != null
                ? HistoryManager.upgradeHistoryFromModel(history, comic)
                : History.fromModel(
                    model: comic,
                    ep: ep,
                    page: page,
                    group: group,
                  );
            if (!isLocked && history != null && useHistory.title != history.title) {
              HistoryManager().addHistory(useHistory);
            }
            App.rootContext.to(
              () => Reader(
                type: comic.comicType,
                cid: comic.id,
                name: comic.title,
                chapters: comic.chapters,
                initialChapter: ep,
                initialPage: page,
                initialChapterGroup: group,
                history: useHistory,
                author: comic.findAuthor() ?? '',
                tags: comic.plainTags,
                tagsMap: comic.tags,
                hostTab: hostTab,
                initialHistorySyncLocked: isLocked,
              ),
            );
          } else {
            openComic(
              id: cid,
              sourceKey: sourceKey,
              cover: intent.cover,
              title: intent.title,
              fallbackContext: context,
              snapshot: effectivePassedSnapshot,
              isRestored: isRestored,
            );
          }
        });
      } else {
        openComic(
          id: cid,
          sourceKey: sourceKey,
          cover: intent.cover,
          title: intent.title,
          fallbackContext: context,
          snapshot: effectivePassedSnapshot,
          isRestored: isRestored,
          groupId: groupId,
        );
      }
      return;
    }

    // Fallback for custom or unknown
    if (intent.params['id'] != null && intent.sourceKey != null) {
      openComic(
        id: intent.params['id'].toString(),
        sourceKey: intent.sourceKey!,
        cover: intent.cover,
        title: intent.title,
        fallbackContext: context,
        snapshot: effectivePassedSnapshot,
        isRestored: isRestored,
        groupId: groupId,
      );
    }
  }

  static TabPaneController? findTargetPaneController(String targetPane) {
    final dualActive = !_isLegacySinglePaneOverrideActive &&
        (DesktopManager.instance.isWorkspaceShellMounted
            ? TabletDualPaneController.isDualPaneUIActive
            : TabletDualPaneController.enabled);
    if (dualActive && TabletDualPaneController.tabsEnabled) {
      if (TabletDualPaneController.tabletTabMode == 'bothPanes') {
        if (targetPane == 'left' && TabletDualPaneController.leftTabController != null) {
          return TabletDualPaneController.leftTabController;
        }
        if (targetPane == 'right' && TabletDualPaneController.rightTabController != null) {
          return TabletDualPaneController.rightTabController;
        }
      } else if (TabletDualPaneController.tabletTabMode == 'listPaneOnly') {
        if (TabletDualPaneController.leftTabController != null) {
          return TabletDualPaneController.leftTabController;
        }
      }
    }
    if (targetPane == 'single' && singlePaneController != null) {
      return singlePaneController;
    }

    // Downgrade fallback:
    if (dualActive &&
        TabletDualPaneController.tabsEnabled &&
        TabletDualPaneController.tabletTabMode == 'bothPanes') {
      return TabletDualPaneController.rightTabController ??
          TabletDualPaneController.leftTabController ??
          singlePaneController;
    } else if (dualActive &&
        TabletDualPaneController.tabsEnabled &&
        TabletDualPaneController.tabletTabMode == 'listPaneOnly') {
      return TabletDualPaneController.leftTabController ?? singlePaneController;
    }
    return singlePaneController ??
        TabletDualPaneController.rightTabController ??
        TabletDualPaneController.leftTabController;
  }

  static String _allocateRestoredTabId(
    TabPaneController controller,
    String baseId,
    String recordId,
  ) {
    if (!controller.tabs.any((t) => t.id == baseId)) {
      return baseId;
    }
    var candidate = '${baseId}_$recordId';
    if (!controller.tabs.any((t) => t.id == candidate)) {
      return candidate;
    }
    int suffix = 1;
    while (controller.tabs.any((t) => t.id == '${candidate}_$suffix')) {
      suffix++;
    }
    return '${candidate}_$suffix';
  }

  static bool _isHomeTab(TabItem tab) {
    return tab.id == 'single_home' ||
        tab.id == 'left_home' ||
        tab.intent?.type == 'home' ||
        (tab.intent?.type == 'new_tab' && (tab.intent?.params.isEmpty ?? true));
  }

  static TabItem? createTabFromIntent(
    TabIntent intent, {
    String? tabId,
    TabProgressSnapshot? snapshot,
    bool isRestored = false,
    bool hydrateImmediately = true,
    String? originPane,
    String? listCacheEntryId,
    String? listQueryIdentity,
    String? groupId,
  }) {
    final validatedGroupId = TabGroupManager.instance.validate(groupId);
    final type = intent.type;
    TabProgressSnapshot? effectiveSnapshot = snapshot;
    if (effectiveSnapshot == null && intent.params.isNotEmpty) {
      final epVal = intent.params['ep'];
      final pageVal = intent.params['page'];
      final groupVal = intent.params['group'];
      final legacyEp = epVal is num
          ? epVal.toInt()
          : (epVal is String ? int.tryParse(epVal) : null);
      final legacyPage = pageVal is num
          ? pageVal.toInt()
          : (pageVal is String ? int.tryParse(pageVal) : null);
      final legacyGroup = groupVal is num
          ? groupVal.toInt()
          : (groupVal is String ? int.tryParse(groupVal) : null);
      if (legacyEp != null || legacyPage != null || legacyGroup != null) {
        effectiveSnapshot = TabProgressSnapshot(
          ep: legacyEp,
          page: legacyPage,
          group: legacyGroup,
        );
      }
    }

    if (type == 'home') {
      return TabItem(
        id: tabId ?? 'home',
        title: intent.title.isNotEmpty ? intent.title : 'Home',
        icon: Icons.home,
        initialWidget: const HomePage(),
        intent: intent,
        progressSnapshot: effectiveSnapshot,
        historySyncUnlocked: !isRestored,
        isHydrated: hydrateImmediately,
        originPane: originPane,
      groupId: validatedGroupId,
      );
    }

    if (type == 'settings' || type == 'settings_page') {
      return TabItem(
        id: tabId ?? 'settings_page',
        title: intent.title.isNotEmpty ? intent.title : 'Settings'.tl,
        icon: Icons.settings,
        initialWidget: const SettingsPage(),
        intent: intent,
        progressSnapshot: effectiveSnapshot,
        historySyncUnlocked: !isRestored,
        isHydrated: hydrateImmediately,
        originPane: originPane,
      groupId: validatedGroupId,
      );
    }

    if (type == 'search_page') {
      return TabItem(
        id: tabId ?? 'search_page',
        title: intent.title.isNotEmpty ? intent.title : 'Search'.tl,
        icon: Icons.search,
        initialWidget: const SearchPage(),
        intent: intent,
        progressSnapshot: effectiveSnapshot,
        historySyncUnlocked: !isRestored,
        isHydrated: hydrateImmediately,
        originPane: originPane,
      groupId: validatedGroupId,
      );
    }

    if (type == 'favorites') {
      return TabItem(
        id: tabId ?? 'favorites',
        title: intent.title.isNotEmpty ? intent.title : 'Favorites'.tl,
        icon: Icons.local_activity,
        initialWidget: const FavoritesPage(key: PageStorageKey('favorites')),
        intent: intent,
        progressSnapshot: effectiveSnapshot,
        historySyncUnlocked: !isRestored,
        isHydrated: hydrateImmediately,
        originPane: originPane,
      groupId: validatedGroupId,
      );
    }

    if (type == 'explore') {
      return TabItem(
        id: tabId ?? 'explore',
        title: intent.title.isNotEmpty ? intent.title : 'Explore'.tl,
        icon: Icons.explore,
        initialWidget: const ExplorePage(key: PageStorageKey('explore')),
        intent: intent,
        progressSnapshot: effectiveSnapshot,
        historySyncUnlocked: !isRestored,
        isHydrated: hydrateImmediately,
        originPane: originPane,
      groupId: validatedGroupId,
      );
    }

    if (type == 'events') {
      return TabItem(
        id: tabId ?? 'events',
        title: intent.title.isNotEmpty ? intent.title : 'Records'.tl,
        icon: Icons.timeline,
        initialWidget: const RecordsHubPage(
          key: PageStorageKey('records_hub'),
        ),
        intent: intent,
        progressSnapshot: effectiveSnapshot,
        historySyncUnlocked: !isRestored,
        isHydrated: hydrateImmediately,
        originPane: originPane,
      groupId: validatedGroupId,
      );
    }

    if (type == 'categories') {
      return TabItem(
        id: tabId ?? 'categories',
        title: intent.title.isNotEmpty ? intent.title : 'Categories'.tl,
        icon: Icons.category,
        initialWidget: const CategoriesPage(key: PageStorageKey('categories')),
        intent: intent,
        progressSnapshot: effectiveSnapshot,
        historySyncUnlocked: !isRestored,
        isHydrated: hydrateImmediately,
        originPane: originPane,
      groupId: validatedGroupId,
      );
    }

    if (type == 'custom' || type == 'new_tab') {
      final rawId = tabId ?? '';
      if (rawId == 'search_page' || intent.params['page'] == 'search_page') {
        return TabItem(
          id: tabId ?? 'search_page',
          title: intent.title.isNotEmpty ? intent.title : 'Search'.tl,
          icon: Icons.search,
          initialWidget: const SearchPage(),
          intent: intent,
          progressSnapshot: effectiveSnapshot,
          historySyncUnlocked: !isRestored,
          isHydrated: hydrateImmediately,
          originPane: originPane,
      groupId: validatedGroupId,
        );
      }
      if (rawId == 'settings_page' || intent.params['page'] == 'settings_page') {
        return TabItem(
          id: tabId ?? 'settings_page',
          title: intent.title.isNotEmpty ? intent.title : 'Settings'.tl,
          icon: Icons.settings,
          initialWidget: const SettingsPage(),
          intent: intent,
          progressSnapshot: effectiveSnapshot,
          historySyncUnlocked: !isRestored,
          isHydrated: hydrateImmediately,
          originPane: originPane,
      groupId: validatedGroupId,
        );
      }
      if (rawId.startsWith('nav_page_') ||
          intent.params['page']?.toString().startsWith('nav_page_') == true) {
        final keyStr = rawId.startsWith('nav_page_')
            ? rawId
            : intent.params['page']!.toString();
        final navIdx = int.tryParse(keyStr.replaceFirst('nav_page_', '')) ?? 0;
        Widget pageWidget;
        IconData icon;
        String title = intent.title;
        switch (navIdx) {
          case 1:
            pageWidget = const FavoritesPage(key: PageStorageKey('favorites'));
            icon = Icons.local_activity;
            title = title.isNotEmpty ? title : 'Favorites'.tl;
            break;
          case 2:
            pageWidget = const RecordsHubPage(
              key: PageStorageKey('records_hub'),
            );
            icon = Icons.timeline;
            title = title.isNotEmpty ? title : 'Records'.tl;
            break;
          case 3:
            pageWidget = const ExplorePage(key: PageStorageKey('explore'));
            icon = Icons.explore;
            title = title.isNotEmpty ? title : 'Explore'.tl;
            break;
          case 4:
            pageWidget =
                const CategoriesPage(key: PageStorageKey('categories'));
            icon = Icons.category;
            title = title.isNotEmpty ? title : 'Categories'.tl;
            break;
          case 0:
          default:
            pageWidget = const HomePage();
            icon = Icons.home;
            title = title.isNotEmpty ? title : 'Home'.tl;
            break;
        }
        return TabItem(
          id: tabId ?? keyStr,
          title: title,
          icon: icon,
          initialWidget: pageWidget,
          intent: intent,
          progressSnapshot: effectiveSnapshot,
          historySyncUnlocked: !isRestored,
          isHydrated: hydrateImmediately,
          originPane: originPane,
      groupId: validatedGroupId,
        );
      }
      if (rawId == 'single_home' || rawId == 'left_home' || rawId == 'home') {
        return TabItem(
          id: tabId ?? rawId,
          title: intent.title.isNotEmpty ? intent.title : 'Home',
          icon: Icons.home,
          initialWidget: const HomePage(),
          intent: intent,
          progressSnapshot: effectiveSnapshot,
          historySyncUnlocked: !isRestored,
          isHydrated: hydrateImmediately,
          originPane: originPane,
      groupId: validatedGroupId,
        );
      }
      if (rawId.startsWith('comic_')) {
        for (final src in ComicSource.all()) {
          final prefix = 'comic_${src.key}_';
          if (rawId.startsWith(prefix)) {
            final cId = rawId.substring(prefix.length);
            return createTabFromIntent(
              TabIntent(
                type: 'comic',
                title: intent.title,
                sourceKey: src.key,
                cover: intent.cover,
                params: {'id': cId, 'sourceKey': src.key},
              ),
              tabId: tabId,
              snapshot: effectiveSnapshot,
              isRestored: isRestored,
              hydrateImmediately: hydrateImmediately,
              originPane: originPane,
      groupId: validatedGroupId,
            );
          }
        }
        final parts = rawId.split('_');
        if (parts.length >= 3) {
          final sKey = parts[1];
          final cId = parts.sublist(2).join('_');
          return createTabFromIntent(
            TabIntent(
              type: 'comic',
              title: intent.title,
              sourceKey: sKey,
              cover: intent.cover,
              params: {'id': cId, 'sourceKey': sKey},
            ),
            tabId: tabId,
            snapshot: effectiveSnapshot,
            isRestored: isRestored,
            hydrateImmediately: hydrateImmediately,
            originPane: originPane,
      groupId: validatedGroupId,
          );
        }
      }
      if (rawId.startsWith('reader_')) {
        for (final src in ComicSource.all()) {
          final prefix = 'reader_${src.key}_';
          if (rawId.startsWith(prefix)) {
            final cId = rawId.substring(prefix.length);
            return createTabFromIntent(
              TabIntent(
                type: 'reader',
                title: intent.title,
                subtitle: intent.subtitle,
                sourceKey: src.key,
                cover: intent.cover,
                params: {'cid': cId, 'id': cId, 'sourceKey': src.key},
              ),
              tabId: tabId,
              snapshot: effectiveSnapshot,
              isRestored: isRestored,
              hydrateImmediately: hydrateImmediately,
              originPane: originPane,
      groupId: validatedGroupId,
            );
          }
        }
        final parts = rawId.split('_');
        if (parts.length >= 3) {
          final sKey = parts[1];
          final cId = parts.sublist(2).join('_');
          return createTabFromIntent(
            TabIntent(
              type: 'reader',
              title: intent.title,
              subtitle: intent.subtitle,
              sourceKey: sKey,
              cover: intent.cover,
              params: {'cid': cId, 'id': cId, 'sourceKey': sKey},
            ),
            tabId: tabId,
            snapshot: effectiveSnapshot,
            isRestored: isRestored,
            hydrateImmediately: hydrateImmediately,
            originPane: originPane,
      groupId: validatedGroupId,
          );
        }
      }
    }

    if (type == 'nav_page') {
      final pageName =
          intent.params['page']?.toString() ?? tabId ?? intent.title;
      Widget pageWidget;
      IconData icon;
      String title = intent.title;

      if (pageName == 'search_page' ||
          pageName == 'Search' ||
          pageName == 'search') {
        pageWidget = const SearchPage();
        icon = Icons.search;
        title = 'Search'.tl;
      } else if (pageName == 'settings_page' ||
          pageName == 'Settings' ||
          pageName == 'settings') {
        pageWidget = const SettingsPage();
        icon = Icons.settings;
        title = 'Settings'.tl;
      } else {
        final navIndex = (intent.params['navIndex'] as num?)?.toInt() ?? 0;
        switch (navIndex) {
          case 1:
            pageWidget = const FavoritesPage(key: PageStorageKey('favorites'));
            icon = Icons.local_activity;
            title = 'Favorites'.tl;
            break;
          case 2:
            pageWidget = const RecordsHubPage(
              key: PageStorageKey('records_hub'),
            );
            icon = Icons.timeline;
            title = 'Records'.tl;
            break;
          case 3:
            pageWidget = const ExplorePage(key: PageStorageKey('explore'));
            icon = Icons.explore;
            title = 'Explore'.tl;
            break;
          case 4:
            pageWidget = const CategoriesPage(key: PageStorageKey('categories'));
            icon = Icons.category;
            title = 'Categories'.tl;
            break;
          case 0:
          default:
            pageWidget = const HomePage();
            icon = Icons.home;
            title = 'Home'.tl;
            break;
        }
      }

      return TabItem(
        id: tabId ?? (pageName.isNotEmpty ? pageName : 'nav_page'),
        title: title,
        icon: icon,
        initialWidget: pageWidget,
        intent: intent,
        progressSnapshot: effectiveSnapshot,
        historySyncUnlocked: !isRestored,
        isHydrated: hydrateImmediately,
        originPane: originPane,
      groupId: validatedGroupId,
      );
    }

    if (type == 'search') {
      final text = intent.params['text']?.toString() ?? intent.title;
      final sourceKey =
          intent.sourceKey ?? intent.params['sourceKey']?.toString() ?? '';
      final rawOptions = intent.params['options'];
      final List<String> options = (rawOptions is List)
          ? rawOptions.map((e) => e.toString()).toList()
          : <String>[];
      final baseId = 'search_${sourceKey}_${text}_${options.join(",")}';
      final id = tabId ?? baseId;

      return TabItem(
        id: id,
        title: formatSearchTitle(text),
        subtitle: ComicSource.find(sourceKey)?.name ?? sourceKey,
        icon: Icons.search,
        intent: intent,
        initialWidget: SearchResultPage(
          text: text,
          sourceKey: sourceKey,
          options: options,
        ),
        progressSnapshot: effectiveSnapshot,
        historySyncUnlocked: !isRestored,
        isHydrated: hydrateImmediately,
        originPane: originPane,
        listCacheEntryId: listCacheEntryId,
        listQueryIdentity: listQueryIdentity,
        groupId: validatedGroupId,
      );
    }

    if (type == 'agg_search') {
      final keyword = intent.params['keyword']?.toString() ?? intent.title;
      final baseId = 'agg_search_$keyword';
      final id = tabId ?? baseId;

      return TabItem(
        id: id,
        title: formatSearchTitle(keyword),
        subtitle: 'Aggregated Search'.tl,
        icon: Icons.manage_search,
        intent: intent,
        initialWidget: AggregatedSearchPage(keyword: keyword),
        progressSnapshot: effectiveSnapshot,
        historySyncUnlocked: !isRestored,
        isHydrated: hydrateImmediately,
        originPane: originPane,
      groupId: validatedGroupId,
      );
    }

    if (type == 'category') {
      final categoryKey = intent.params['categoryKey']?.toString() ?? '';
      final category = intent.params['category']?.toString() ?? intent.title;
      final sourceKey =
          intent.sourceKey ?? intent.params['sourceKey']?.toString() ?? '';
      final rawOptions = intent.params['options'];
      final List<String> options = (rawOptions is List)
          ? rawOptions.map((e) => e.toString()).toList()
          : <String>[];
      final param = intent.params['param'];
      final baseId = 'category_${sourceKey}_${categoryKey}_${category}_$param';
      final id = tabId ?? baseId;

      return TabItem(
        id: id,
        title: formatCategoryTitle(category, sourceKey),
        subtitle: ComicSource.find(sourceKey)?.name ?? sourceKey,
        icon: Icons.category,
        intent: intent,
        initialWidget: CategoryComicsPage(
          categoryKey: categoryKey,
          category: category,
          options: options,
          param: param,
          sourceKey: sourceKey,
        ),
        progressSnapshot: effectiveSnapshot,
        historySyncUnlocked: !isRestored,
        isHydrated: hydrateImmediately,
        originPane: originPane,
        listCacheEntryId: listCacheEntryId,
        listQueryIdentity: listQueryIdentity,
        groupId: validatedGroupId,
      );
    }

    if (type == 'comic') {
      final id = intent.params['id']?.toString() ??
          intent.params['cid']?.toString() ??
          '';
      final sourceKey =
          intent.sourceKey ?? intent.params['sourceKey']?.toString() ?? '';
      final title = intent.title.isNotEmpty ? intent.title : 'Comic';
      final cover = intent.cover;
      final heroID = (intent.params['heroID'] as num?)?.toInt();
      final baseTabId = 'comic_${sourceKey}_$id';
      final targetTabId = tabId ?? baseTabId;
      final sourceName = ComicSource.find(sourceKey)?.name ?? sourceKey;

      return TabItem(
        id: targetTabId,
        title: title,
        subtitle: sourceName,
        cover: cover,
        icon: Icons.menu_book,
        intent: intent,
        initialWidget: ComicPage(
          id: id,
          sourceKey: sourceKey,
          cover: cover,
          title: title,
          heroID: heroID,
        ),
        progressSnapshot: effectiveSnapshot,
        historySyncUnlocked: !isRestored,
        isHydrated: hydrateImmediately,
        originPane: originPane,
      groupId: validatedGroupId,
      );
    }

    if (type == 'reader') {
      final cid = intent.params['cid']?.toString() ??
          intent.params['id']?.toString() ??
          '';
      final sourceKey = intent.sourceKey ??
          intent.params['sourceKey']?.toString() ??
          intent.params['source']?.toString() ??
          '';
      final title = intent.title.isNotEmpty ? intent.title : 'Reader';
      final subtitle =
          intent.subtitle ?? ComicSource.find(sourceKey)?.name ?? sourceKey;
      final cover = intent.cover;
      final baseTabId = 'reader_${sourceKey}_$cid';
      final targetTabId = tabId ?? baseTabId;

      late final TabItem readerTab;
      readerTab = TabItem(
        id: targetTabId,
        title: title,
        subtitle: subtitle,
        cover: cover,
        icon: Icons.auto_stories,
        autoHideTabBar: true,
        intent: intent,
        progressSnapshot: effectiveSnapshot,
        historySyncUnlocked: !isRestored,
        isHydrated: hydrateImmediately,
        originPane: originPane,
      groupId: validatedGroupId,
        pageBuilder: (context, tab) => ReaderHostWidget(tab: tab),
        onClosed: () {
          TabletDualPaneController.unregisterPanelReader(
            cid,
            sourceKey,
            readerTab,
            readerTab.desktopId,
          );
        },
      );
      return readerTab;
    }

    return TabItem(
      id: tabId ?? 'tab_${type}_${DateTime.now().millisecondsSinceEpoch}',
      title: intent.title.isNotEmpty ? intent.title : 'Tab',
      subtitle: intent.subtitle,
      cover: intent.cover,
      intent: intent,
      progressSnapshot: effectiveSnapshot,
      historySyncUnlocked: !isRestored,
      isHydrated: hydrateImmediately,
      originPane: originPane,
      groupId: validatedGroupId,
      pageBuilder: (context, tab) => UnrecoverableTabPlaceholder(tab: tab),
    );
  }

  static void migrateSingleToDual({
    required TabPaneController single,
    required TabPaneController left,
    required TabPaneController right,
    required String tabletTabMode,
  }) {
    single.activeTab?.captureLatestSnapshot();

    single.performBatchOperation(() {
      left.performBatchOperation(() {
        right.performBatchOperation(() {
          final tabsToMove = single.tabs.where((t) => !_isHomeTab(t)).toList();
          final previousActiveTab = single.activeTab;

          single.tabs.removeWhere((t) => !_isHomeTab(t));
          if (single.tabs.isNotEmpty) {
            single.activeIndex = 0;
          }

          TabItem? activeInLeft;
          TabItem? activeInRight;

          for (final tab in tabsToMove) {
            final isPreviousActive = tab == previousActiveTab;

            if (tabletTabMode == 'listPaneOnly') {
              tab.originPane ??= 'left';
              left.tabs.add(tab);
              if (isPreviousActive) {
                activeInLeft = tab;
              }
            } else {
              String destPane;
              if (tab.originPane == 'right') {
                destPane = 'right';
              } else if (tab.originPane == 'left') {
                destPane = 'left';
              } else {
                if (tab.intent?.type == 'comic' || tab.intent?.type == 'reader') {
                  destPane = 'right';
                  tab.originPane = 'right';
                } else {
                  destPane = 'left';
                  tab.originPane = 'left';
                }
              }

              if (destPane == 'right') {
                right.tabs.add(tab);
                if (isPreviousActive) {
                  activeInRight = tab;
                }
              } else {
                left.tabs.add(tab);
                if (isPreviousActive) {
                  activeInLeft = tab;
                }
              }
            }
          }

          if (activeInLeft != null) {
            left.activeIndex = left.tabs.indexOf(activeInLeft);
          } else if (left.tabs.isNotEmpty) {
            if (TabSessionManager.instance.lastLeftActiveTabId != null) {
              final idx = left.tabs.indexWhere(
                (t) => t.id == TabSessionManager.instance.lastLeftActiveTabId,
              );
              if (idx >= 0) {
                left.activeIndex = idx;
              } else if (left.activeIndex >= left.tabs.length) {
                left.activeIndex = left.tabs.length - 1;
              }
            } else if (left.activeIndex >= left.tabs.length) {
              left.activeIndex = left.tabs.length - 1;
            }
          }

          if (activeInRight != null) {
            right.activeIndex = right.tabs.indexOf(activeInRight);
          } else if (right.tabs.isNotEmpty) {
            if (TabSessionManager.instance.lastRightActiveTabId != null) {
              final idx = right.tabs.indexWhere(
                (t) => t.id == TabSessionManager.instance.lastRightActiveTabId,
              );
              if (idx >= 0) {
                right.activeIndex = idx;
              } else if (right.activeIndex >= right.tabs.length) {
                right.activeIndex = right.tabs.length - 1;
              }
            } else if (right.activeIndex >= right.tabs.length) {
              right.activeIndex = right.tabs.length - 1;
            }
          }
        });
      });
    });

    if (tabletTabMode == 'listPaneOnly') {
      left.ensureActiveTabHydrated();
    } else {
      left.ensureActiveTabHydrated();
      right.ensureActiveTabHydrated();
    }
  }

  static void migrateDualToSingle({
    required TabPaneController left,
    required TabPaneController right,
    required TabPaneController single,
  }) {
    left.activeTab?.captureLatestSnapshot();
    right.activeTab?.captureLatestSnapshot();

    TabSessionManager.instance.lastLeftActiveTabId = left.activeTab?.id;
    TabSessionManager.instance.lastRightActiveTabId = right.activeTab?.id;

    single.performBatchOperation(() {
      left.performBatchOperation(() {
        right.performBatchOperation(() {
          final previousActiveRight = right.activeTab;
          final previousActiveLeft = left.activeTab;

          final leftTabsToMove = left.tabs.where((t) => !_isHomeTab(t)).toList();
          final rightTabsToMove = right.tabs.where((t) => !_isHomeTab(t)).toList();

          left.tabs.removeWhere((t) => !_isHomeTab(t));
          if (left.tabs.isNotEmpty) {
            left.activeIndex = 0;
          }

          right.tabs.removeWhere((t) => !_isHomeTab(t));
          if (right.tabs.isNotEmpty) {
            right.activeIndex = 0;
          }

          for (final tab in leftTabsToMove) {
            tab.originPane ??= 'left';
            if (!single.tabs.contains(tab)) {
              single.tabs.add(tab);
            }
          }

          for (final tab in rightTabsToMove) {
            tab.originPane ??= 'right';
            if (!single.tabs.contains(tab)) {
              single.tabs.add(tab);
            }
          }

          TabItem? targetActive;
          if (previousActiveRight != null && !_isHomeTab(previousActiveRight)) {
            targetActive = previousActiveRight;
          } else if (previousActiveLeft != null && !_isHomeTab(previousActiveLeft)) {
            targetActive = previousActiveLeft;
          }

          if (targetActive != null) {
            final idx = single.tabs.indexOf(targetActive);
            if (idx >= 0) {
              single.activeIndex = idx;
            }
          } else if (single.activeIndex >= single.tabs.length) {
            single.activeIndex = (single.tabs.length - 1).clamp(0, single.tabs.length);
          }
        });
      });
    });

    single.ensureActiveTabHydrated();
  }

  static void migrateDualModeChange({
    required TabPaneController left,
    required TabPaneController right,
    required String fromMode,
    required String toMode,
  }) {
    if (fromMode == toMode) return;

    left.activeTab?.captureLatestSnapshot();
    right.activeTab?.captureLatestSnapshot();

    if (fromMode == 'bothPanes' && toMode == 'listPaneOnly') {
      TabSessionManager.instance.lastLeftActiveTabId = left.activeTab?.id;
      TabSessionManager.instance.lastRightActiveTabId = right.activeTab?.id;
    }

    left.performBatchOperation(() {
      right.performBatchOperation(() {
        if (toMode == 'listPaneOnly') {
          final previousActiveRight = right.activeTab;
          final tabsToMove = right.tabs.where((t) => !_isHomeTab(t)).toList();
          right.tabs.removeWhere((t) => !_isHomeTab(t));
          if (right.tabs.isNotEmpty) {
            right.activeIndex = 0;
          }

          for (final tab in tabsToMove) {
            tab.originPane ??= 'right';
            if (!left.tabs.contains(tab)) {
              left.tabs.add(tab);
            }
          }

          if (previousActiveRight != null && !_isHomeTab(previousActiveRight)) {
            final idx = left.tabs.indexOf(previousActiveRight);
            if (idx >= 0) {
              left.activeIndex = idx;
            }
          }
        } else if (toMode == 'bothPanes') {
          final previousActiveLeft = left.activeTab;
          final tabsToMoveToRight = <TabItem>[];

          for (final tab in left.tabs.where((t) => !_isHomeTab(t)).toList()) {
            if (tab.originPane == 'right') {
              tabsToMoveToRight.add(tab);
            } else if (tab.originPane == null &&
                (tab.intent?.type == 'comic' || tab.intent?.type == 'reader')) {
              tab.originPane = 'right';
              tabsToMoveToRight.add(tab);
            }
          }

          left.tabs.removeWhere((t) => tabsToMoveToRight.contains(t));

          for (final tab in tabsToMoveToRight) {
            if (!right.tabs.contains(tab)) {
              right.tabs.add(tab);
            }
          }

          if (previousActiveLeft != null) {
            if (tabsToMoveToRight.contains(previousActiveLeft)) {
              right.activeIndex = right.tabs.indexOf(previousActiveLeft);
              if (left.tabs.isNotEmpty) {
                if (TabSessionManager.instance.lastLeftActiveTabId != null) {
                  final idx = left.tabs.indexWhere(
                    (t) => t.id == TabSessionManager.instance.lastLeftActiveTabId,
                  );
                  if (idx >= 0) {
                    left.activeIndex = idx;
                  } else {
                    left.activeIndex =
                        (left.tabs.length - 1).clamp(0, left.tabs.length - 1);
                  }
                } else {
                  left.activeIndex =
                      (left.tabs.length - 1).clamp(0, left.tabs.length - 1);
                }
              }
            } else {
              left.activeIndex = left.tabs.indexOf(previousActiveLeft);
              if (right.tabs.isNotEmpty) {
                if (TabSessionManager.instance.lastRightActiveTabId != null) {
                  final idx = right.tabs.indexWhere(
                    (t) => t.id == TabSessionManager.instance.lastRightActiveTabId,
                  );
                  if (idx >= 0) {
                    right.activeIndex = idx;
                  } else {
                    right.activeIndex =
                        (right.tabs.length - 1).clamp(0, right.tabs.length - 1);
                  }
                } else {
                  right.activeIndex =
                      (right.tabs.length - 1).clamp(0, right.tabs.length - 1);
                }
              }
            }
          }
        }
      });
    });

    if (toMode == 'listPaneOnly') {
      left.ensureActiveTabHydrated();
    } else {
      left.ensureActiveTabHydrated();
      right.ensureActiveTabHydrated();
    }
  }

  static void restoreClosedRecord(
    TabClosedRecord record, {
    BuildContext? fallbackContext,
  }) {
    if (TabClosedHistoryManager.instance.isRestoring(record.id)) {
      return;
    }
    TabClosedHistoryManager.instance.markRestoring(record.id);

    final context = fallbackContext ??
        App.mainNavigatorKey?.currentContext ??
        (App.rootNavigatorKey.currentState != null ? App.rootContext : null);

    final targetController = findTargetPaneController(record.targetPane);
    final intent = record.intent;
    final snapshot = record.snapshot;

    if (intent.type == 'comic') {
      final id = intent.params['id']?.toString() ?? '';
      final sourceKey = intent.sourceKey ?? intent.params['sourceKey']?.toString() ?? '';
      final title = intent.title;
      final cover = intent.cover;
      final heroID = (intent.params['heroID'] as num?)?.toInt();

      if (targetController != null) {
        final baseTabId = 'comic_${sourceKey}_$id';
        final tabId = _allocateRestoredTabId(targetController, baseTabId, record.id);

        final comicWidget = ComicPage(
          id: id,
          sourceKey: sourceKey,
          cover: cover,
          title: title,
          heroID: heroID,
        );
        final sourceName = ComicSource.find(sourceKey)?.name ?? sourceKey;
        final tab = TabItem(
          id: tabId,
          title: title,
          subtitle: sourceName,
          cover: cover,
          intent: intent,
          groupId: TabGroupManager.instance.validate(record.groupId),
          icon: Icons.menu_book,
          initialWidget: comicWidget,
        );
        if (snapshot != null) {
          tab.progressSnapshot = snapshot;
        }
        tab.historySyncUnlocked = false;
        final insertIdx = targetController.activeIndex >= 0
            ? targetController.activeIndex + 1
            : targetController.tabs.length;
        targetController.insertTab(insertIdx, tab, activate: true);
        TabClosedHistoryManager.instance.removeRecord(record.id);
        TabClosedHistoryManager.instance.unmarkRestoring(record.id);
        return;
      }

      openComic(
        id: id,
        sourceKey: sourceKey,
        cover: cover,
        title: title,
        heroID: heroID,
        fallbackContext: context,
        snapshot: snapshot,
        isRestored: true,
        groupId: TabGroupManager.instance.validate(record.groupId),
      );
      TabClosedHistoryManager.instance.removeRecord(record.id);
      TabClosedHistoryManager.instance.unmarkRestoring(record.id);
      return;
    }

    if (intent.type == 'search') {
      final text = intent.params['text']?.toString() ?? intent.title;
      final sourceKey = intent.sourceKey ?? intent.params['sourceKey']?.toString() ?? '';
      final rawOptions = intent.params['options'];
      final List<String> options = (rawOptions is List)
          ? rawOptions.map((e) => e.toString()).toList()
          : <String>[];

      if (targetController != null) {
        final baseId = 'search_${sourceKey}_${text}_${options.join(",")}';
        final id = _allocateRestoredTabId(targetController, baseId, record.id);

        final sourceName = ComicSource.find(sourceKey)?.name ?? sourceKey;
        final tab = TabItem(
          id: id,
          title: formatSearchTitle(text),
          subtitle: sourceName,
          intent: intent,
          groupId: TabGroupManager.instance.validate(record.groupId),
          icon: Icons.search,
          initialWidget: SearchResultPage(
            text: text,
            sourceKey: sourceKey,
            options: options,
          ),
          listCacheEntryId: record.listCacheEntryId,
          listQueryIdentity: record.listQueryIdentity,
        );
        if (snapshot != null) {
          tab.progressSnapshot = snapshot;
        }
        tab.historySyncUnlocked = false;
        final insertIdx = targetController.activeIndex >= 0
            ? targetController.activeIndex + 1
            : targetController.tabs.length;
        targetController.insertTab(insertIdx, tab, activate: true);
        TabClosedHistoryManager.instance.removeRecord(record.id);
        TabClosedHistoryManager.instance.unmarkRestoring(record.id);
        return;
      }

      openSearch(
        text: text,
        sourceKey: sourceKey,
        options: options,
        fallbackContext: context,
        snapshot: snapshot,
        isRestored: true,
        listCacheEntryId: record.listCacheEntryId,
        listQueryIdentity: record.listQueryIdentity,
        groupId: TabGroupManager.instance.validate(record.groupId),
      );
      TabClosedHistoryManager.instance.removeRecord(record.id);
      TabClosedHistoryManager.instance.unmarkRestoring(record.id);
      return;
    }

    if (intent.type == 'category') {
      final categoryKey = intent.params['categoryKey']?.toString() ?? '';
      final category = intent.params['category']?.toString() ?? intent.title;
      final sourceKey = intent.sourceKey ?? intent.params['sourceKey']?.toString() ?? '';
      final rawOptions = intent.params['options'];
      final List<String> options = (rawOptions is List)
          ? rawOptions.map((e) => e.toString()).toList()
          : <String>[];
      final param = intent.params['param'];

      if (targetController != null) {
        final baseId = 'category_${sourceKey}_${categoryKey}_${category}_$param';
        final id = _allocateRestoredTabId(targetController, baseId, record.id);

        final sourceName = ComicSource.find(sourceKey)?.name ?? sourceKey;
        final tab = TabItem(
          id: id,
          title: formatCategoryTitle(category, sourceKey),
          subtitle: sourceName,
          intent: intent,
          groupId: TabGroupManager.instance.validate(record.groupId),
          icon: Icons.category,
          initialWidget: CategoryComicsPage(
            categoryKey: categoryKey,
            category: category,
            options: options,
            param: param,
            sourceKey: sourceKey,
          ),
          listCacheEntryId: record.listCacheEntryId,
          listQueryIdentity: record.listQueryIdentity,
        );
        if (snapshot != null) {
          tab.progressSnapshot = snapshot;
        }
        tab.historySyncUnlocked = false;
        final insertIdx = targetController.activeIndex >= 0
            ? targetController.activeIndex + 1
            : targetController.tabs.length;
        targetController.insertTab(insertIdx, tab, activate: true);
        TabClosedHistoryManager.instance.removeRecord(record.id);
        TabClosedHistoryManager.instance.unmarkRestoring(record.id);
        return;
      }

      openCategory(
        categoryKey: categoryKey,
        category: category,
        sourceKey: sourceKey,
        options: options,
        param: param,
        fallbackContext: context,
        snapshot: snapshot,
        isRestored: true,
        listCacheEntryId: record.listCacheEntryId,
        listQueryIdentity: record.listQueryIdentity,
        groupId: TabGroupManager.instance.validate(record.groupId),
      );
      TabClosedHistoryManager.instance.removeRecord(record.id);
      TabClosedHistoryManager.instance.unmarkRestoring(record.id);
      return;
    }

    if (intent.type == 'agg_search') {
      final keyword = intent.params['keyword']?.toString() ?? intent.title;
      if (targetController != null) {
        final baseId = 'agg_search_$keyword';
        final id = _allocateRestoredTabId(targetController, baseId, record.id);

        final tab = TabItem(
          id: id,
          title: formatSearchTitle(keyword),
          subtitle: 'Aggregated Search'.tl,
          intent: intent,
          groupId: TabGroupManager.instance.validate(record.groupId),
          icon: Icons.search,
          initialWidget: AggregatedSearchPage(keyword: keyword),
        );
        if (snapshot != null) {
          tab.progressSnapshot = snapshot;
        }
        tab.historySyncUnlocked = false;
        final insertIdx = targetController.activeIndex >= 0
            ? targetController.activeIndex + 1
            : targetController.tabs.length;
        targetController.insertTab(insertIdx, tab, activate: true);
        TabClosedHistoryManager.instance.removeRecord(record.id);
        TabClosedHistoryManager.instance.unmarkRestoring(record.id);
        return;
      }

      openAggregatedSearch(
        keyword: keyword,
        fallbackContext: context,
        snapshot: snapshot,
        isRestored: true,
        groupId: TabGroupManager.instance.validate(record.groupId),
      );
      TabClosedHistoryManager.instance.removeRecord(record.id);
      TabClosedHistoryManager.instance.unmarkRestoring(record.id);
      return;
    }

    if (intent.type == 'reader') {
      final cid = intent.params['cid']?.toString() ?? intent.params['id']?.toString() ?? '';
      final sourceKey = intent.sourceKey ?? intent.params['sourceKey']?.toString() ?? '';

      final source = ComicSource.find(sourceKey);
      if (source == null || source.loadComicInfo == null || targetController == null) {
        TabClosedHistoryManager.instance.unmarkRestoring(record.id);
        return;
      }

      final effectiveSnapshot = snapshot;

      source.loadComicInfo!(cid).then((res) {
        if (res.success) {
          final comic = res.data;

          final baseTabId = 'reader_${comic.sourceKey}_${comic.id}';
          final targetTabId = _allocateRestoredTabId(targetController, baseTabId, record.id);

          late final TabItem readerTab;
          bool settled = false;

          void cleanupFailure({bool removeTab = true}) {
            if (settled) return;
            settled = true;
            if (removeTab) {
              final idx = targetController.tabs.indexOf(readerTab);
              if (idx >= 0) {
                targetController.closeTab(idx, recordClosedHistory: false);
              }
            }
            TabClosedHistoryManager.instance.unmarkRestoring(record.id);
          }

          void handleInitialized() {
            if (settled) return;
            settled = true;
            if (TabClosedHistoryManager.instance.isRestoring(record.id)) {
              TabClosedHistoryManager.instance.removeRecord(record.id);
              TabClosedHistoryManager.instance.unmarkRestoring(record.id);
            }
          }

          readerTab = createTabFromIntent(
            intent,
            tabId: targetTabId,
            snapshot: effectiveSnapshot,
            isRestored: true,
            hydrateImmediately: true,
            originPane: record.targetPane,
          )!;
          readerTab.groupId =
              TabGroupManager.instance.validate(record.groupId);
          readerTab.cachedComicDetails = comic;
          readerTab.onReaderInitialized = handleInitialized;
          readerTab.onClosed = () {
            TabletDualPaneController.unregisterPanelReader(
              comic.id,
              comic.sourceKey,
              readerTab,
              readerTab.desktopId,
            );
            cleanupFailure(removeTab: false);
          };

          final insertIdx = targetController.activeIndex >= 0
              ? targetController.activeIndex + 1
              : targetController.tabs.length;
          targetController.insertTab(insertIdx, readerTab, activate: true);

          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!targetController.tabs.contains(readerTab)) {
              cleanupFailure(removeTab: true);
              return;
            }

            final nav = readerTab.navigatorKey.currentState;
            if (nav == null) {
              cleanupFailure(removeTab: true);
              return;
            }

            TabletDualPaneController.registerPanelReader(
              comic.id,
              comic.sourceKey,
              readerTab,
              readerTab.desktopId ?? targetController.desktopId,
            );
          });
          WidgetsBinding.instance.scheduleFrame();
        } else {
          TabClosedHistoryManager.instance.unmarkRestoring(record.id);
        }
      }).catchError((_) {
        // Async failure: retain record for retry
        TabClosedHistoryManager.instance.unmarkRestoring(record.id);
      });
      return;
    }

    openIntent(
      intent,
      snapshot: snapshot,
      fallbackContext: context,
      isRestored: true,
      listCacheEntryId: record.listCacheEntryId,
      listQueryIdentity: record.listQueryIdentity,
    );
    TabClosedHistoryManager.instance.removeRecord(record.id);
    TabClosedHistoryManager.instance.unmarkRestoring(record.id);
  }
}

class ReaderHostWidget extends StatefulWidget {
  const ReaderHostWidget({super.key, required this.tab});

  final TabItem tab;

  @override
  State<ReaderHostWidget> createState() => _ReaderHostWidgetState();
}

class _ReaderHostWidgetState extends State<ReaderHostWidget> {
  ComicDetails? _comic;
  bool _isLoading = false;
  String? _errorMessage;
  String? _registeredCid;
  String? _registeredSourceKey;
  String? _registeredDesktopId;

  String? _resolveDesktopId() {
    return widget.tab.desktopId ?? DesktopScope.maybeOf(context);
  }

  void _syncPanelReaderRegistration() {
    final cid = widget.tab.intent?.params['cid']?.toString() ??
        widget.tab.intent?.params['id']?.toString() ??
        _comic?.id;
    final sourceKey = widget.tab.intent?.sourceKey ??
        widget.tab.intent?.params['sourceKey']?.toString() ??
        _comic?.sourceKey;
    final desktopId = _resolveDesktopId();

    if (cid == null || cid.isEmpty || sourceKey == null || sourceKey.isEmpty) {
      return;
    }

    if (_registeredCid == cid &&
        _registeredSourceKey == sourceKey &&
        _registeredDesktopId == desktopId) {
      return;
    }

    _unregisterCurrentReader();

    _registeredCid = cid;
    _registeredSourceKey = sourceKey;
    _registeredDesktopId = desktopId;
    TabletDualPaneController.registerPanelReader(
      cid,
      sourceKey,
      widget.tab,
      desktopId,
    );
  }

  void _unregisterCurrentReader() {
    if (_registeredCid != null && _registeredSourceKey != null) {
      TabletDualPaneController.unregisterPanelReader(
        _registeredCid!,
        _registeredSourceKey!,
        widget.tab,
        _registeredDesktopId,
      );
      _registeredCid = null;
      _registeredSourceKey = null;
      _registeredDesktopId = null;
    }
  }

  @override
  void initState() {
    super.initState();
    _initComic();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPanelReaderRegistration();
  }

  @override
  void didUpdateWidget(ReaderHostWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncPanelReaderRegistration();
    final oldCid = oldWidget.tab.intent?.params['cid']?.toString() ??
        oldWidget.tab.intent?.params['id']?.toString() ??
        '';
    final oldSourceKey = oldWidget.tab.intent?.sourceKey ??
        oldWidget.tab.intent?.params['sourceKey']?.toString() ??
        '';
    final cid = widget.tab.intent?.params['cid']?.toString() ??
        widget.tab.intent?.params['id']?.toString() ??
        '';
    final sourceKey = widget.tab.intent?.sourceKey ??
        widget.tab.intent?.params['sourceKey']?.toString() ??
        '';
    if (oldCid != cid || oldSourceKey != sourceKey || oldWidget.tab != widget.tab) {
      _initComic();
    }
  }

  @override
  void dispose() {
    _unregisterCurrentReader();
    super.dispose();
  }

  void _initComic() {
    final cid = widget.tab.intent?.params['cid']?.toString() ??
        widget.tab.intent?.params['id']?.toString() ??
        '';
    final sourceKey = widget.tab.intent?.sourceKey ??
        widget.tab.intent?.params['sourceKey']?.toString() ??
        '';
    final targetIdentity = '${sourceKey}_$cid';

    final cached = widget.tab.cachedComicDetails;
    if (cached != null) {
      if (cached.sourceKey == sourceKey && cached.id == cid) {
        _comic = cached;
        _isLoading = false;
        return;
      } else {
        widget.tab.cachedComicDetails = null;
        widget.tab.pendingComicInfoFuture = null;
        widget.tab.pendingComicIdentity = null;
      }
    }

    final source = ComicSource.find(sourceKey);
    if (source == null || source.loadComicInfo == null) {
      _errorMessage = 'Source not found: $sourceKey';
      _isLoading = false;
      return;
    }

    _isLoading = true;
    _errorMessage = null;
    _comic = null;

    final Future<Res<ComicDetails>> future;
    final int requestGeneration;

    if (widget.tab.pendingComicInfoFuture != null &&
        widget.tab.pendingComicIdentity == targetIdentity) {
      future = widget.tab.pendingComicInfoFuture!;
      requestGeneration = widget.tab.pendingComicGeneration;
    } else {
      widget.tab.pendingComicIdentity = targetIdentity;
      requestGeneration = ++widget.tab.pendingComicGeneration;
      future = source.loadComicInfo!(cid);
      widget.tab.pendingComicInfoFuture = future;
    }

    future.then((res) {
      if (widget.tab.isClosed ||
          widget.tab.pendingComicGeneration != requestGeneration ||
          widget.tab.pendingComicIdentity != targetIdentity) {
        return;
      }
      if (res.success) {
        widget.tab.cachedComicDetails = res.data;
        widget.tab.pendingComicInfoFuture = null;
        if (!mounted) return;
        widget.tab.pendingComicIdentity = null;
        setState(() {
          _comic = res.data;
          _isLoading = false;
        });
        _syncPanelReaderRegistration();
      } else {
        widget.tab.pendingComicInfoFuture = null;
        if (!mounted) return;
        widget.tab.pendingComicIdentity = null;
        setState(() {
          _errorMessage = res.errorMessage ?? 'Failed to load comic details';
          _isLoading = false;
        });
      }
    }).catchError((e) {
      if (widget.tab.isClosed ||
          widget.tab.pendingComicGeneration != requestGeneration ||
          widget.tab.pendingComicIdentity != targetIdentity) {
        return;
      }
      widget.tab.pendingComicInfoFuture = null;
      if (!mounted) return;
      widget.tab.pendingComicIdentity = null;
      setState(() {
        _errorMessage = e.toString();
        _isLoading = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        body: Center(
          child: CircularProgressIndicator(),
        ),
      );
    }

    if (_errorMessage != null || _comic == null) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_errorMessage ?? 'Failed to load comic'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () {
                  setState(() {
                    _errorMessage = null;
                    _initComic();
                  });
                },
                child: Text('Retry'.tl),
              ),
            ],
          ),
        ),
      );
    }

    final comic = _comic!;

    final effectiveSnapshot = widget.tab.progressSnapshot;
    final history = HistoryManager().find(
      comic.id,
      comic.comicType,
    );

    final targetEp = effectiveSnapshot?.ep ??
        (history != null && history.ep > 0 ? history.ep : null) ??
        (widget.tab.intent?.params['ep'] as num?)?.toInt() ??
        1;
    final targetPage = effectiveSnapshot?.page ??
        (history != null && history.page > 0 ? history.page : null) ??
        (widget.tab.intent?.params['page'] as num?)?.toInt() ??
        1;
    final targetGroup = effectiveSnapshot?.group ??
        (history != null &&
                history.group != null &&
                history.group! > 0
            ? history.group
            : null) ??
        (widget.tab.intent?.params['group'] as num?)?.toInt();

    History useHistory;
    if (history != null) {
      useHistory = HistoryManager.upgradeHistoryFromModel(history, comic);
      if (widget.tab.historySyncUnlocked && useHistory.title != history.title) {
        HistoryManager().addHistory(useHistory);
      }
    } else {
      useHistory = History.fromModel(
        model: comic,
        ep: targetEp,
        page: targetPage,
        group: targetGroup,
      );
    }

    return Reader(
      type: comic.comicType,
      cid: comic.id,
      name: comic.title,
      chapters: comic.chapters,
      initialChapter: targetEp,
      initialPage: targetPage,
      initialChapterGroup: targetGroup,
      history: useHistory,
      author: comic.findAuthor() ?? '',
      tags: comic.plainTags,
      tagsMap: comic.tags,
      hostTab: widget.tab,
      initialHistorySyncLocked: !widget.tab.historySyncUnlocked,
      onReaderInitialized: () {
        widget.tab.onReaderInitialized?.call();
      },
    );
  }
}
