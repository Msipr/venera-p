import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/utils/translations.dart';

/// Settings reorganization framework: stable category IDs, search
/// metadata registry, group headings/breadcrumbs and sync badges.
///
/// Category IDs are stable strings (never list indices) so navigation,
/// search deep links and diagnostics do not break when categories move.
class SettingsCategoryDef {
  const SettingsCategoryDef({
    required this.id,
    required this.titleKey,
    required this.descriptionKey,
    required this.icon,
  });

  final String id;
  final String titleKey;
  final String descriptionKey;
  final IconData icon;
}

const settingsCategories = <SettingsCategoryDef>[
  SettingsCategoryDef(
    id: 'reader',
    titleKey: 'Reader',
    descriptionKey: 'Reading mode, layout, gestures, OCR and translation',
    icon: Icons.menu_book_outlined,
  ),
  SettingsCategoryDef(
    id: 'homeNav',
    titleKey: 'Home & Navigation',
    descriptionKey: 'Launcher home, tabs, panes, navigation and status',
    icon: Icons.home_outlined,
  ),
  SettingsCategoryDef(
    id: 'appearance',
    titleKey: 'Appearance & Theme',
    descriptionKey: 'Theme, icons, backgrounds and visual style',
    icon: Icons.color_lens_outlined,
  ),
  SettingsCategoryDef(
    id: 'browse',
    titleKey: 'Browse & Discover',
    descriptionKey: 'Explore pages, lists, search and content filter',
    icon: Icons.explore_outlined,
  ),
  SettingsCategoryDef(
    id: 'library',
    titleKey: 'Library & Local Content',
    descriptionKey: 'Favorites, local comics and custom tags',
    icon: Icons.collections_bookmark_outlined,
  ),
  SettingsCategoryDef(
    id: 'network',
    titleKey: 'Network & Services',
    descriptionKey: 'Proxy, DNS, downloads, translation and LAN services',
    icon: Icons.public_outlined,
  ),
  SettingsCategoryDef(
    id: 'data',
    titleKey: 'Data & Storage',
    descriptionKey: 'Storage, cache, backup, sync and WebDAV',
    icon: Icons.storage_outlined,
  ),
  SettingsCategoryDef(
    id: 'appMaintenance',
    titleKey: 'App & Maintenance',
    descriptionKey: 'Language, updates, about, statistics and diagnostics',
    icon: Icons.apps_outlined,
  ),
];

SettingsCategoryDef? settingsCategoryById(String id) {
  for (final c in settingsCategories) {
    if (c.id == id) return c;
  }
  return null;
}

/// Reader L2 sections (shared by global page and in-reader sidebar).
class ReaderSectionDef {
  const ReaderSectionDef(this.id, this.titleKey, this.icon);
  final String id;
  final String titleKey;
  final IconData icon;
}

const readerSections = <ReaderSectionDef>[
  ReaderSectionDef('reading', 'Reading', Icons.menu_book_outlined),
  ReaderSectionDef('layout', 'Page Layout', Icons.view_column_outlined),
  ReaderSectionDef('gesture', 'Gestures & Controls', Icons.touch_app_outlined),
  ReaderSectionDef('display', 'Display & Status', Icons.visibility_outlined),
  ReaderSectionDef('image', 'Image Processing', Icons.image_outlined),
  ReaderSectionDef('ocr', 'OCR & Translation', Icons.translate_outlined),
  ReaderSectionDef('pageFilter', 'Page Filter', Icons.filter_alt_outlined),
  ReaderSectionDef('collab', 'Collaboration', Icons.lan_outlined),
];

/// One searchable setting / entry. [titleKey] is resolved through the
/// current language (`.tl`) at search time; [aliases] are extra match
/// terms (also translation keys where applicable).
class SettingsSearchEntry {
  const SettingsSearchEntry({
    required this.titleKey,
    required this.categoryId,
    this.sectionId,
    this.settingKey,
    this.aliases = const [],
  });

  final String titleKey;
  final String categoryId;

  /// Reader section id or appearance/app section id for deep linking.
  final String? sectionId;
  final String? settingKey;
  final List<String> aliases;
}

const settingsSearchRegistry = <SettingsSearchEntry>[
  // Reader
  SettingsSearchEntry(
    titleKey: 'Reading mode',
    categoryId: 'reader',
    sectionId: 'reading',
    settingKey: 'readerMode',
  ),
  SettingsSearchEntry(
    titleKey: 'Tap to turn Pages',
    categoryId: 'reader',
    sectionId: 'reading',
    settingKey: 'enableTapToTurnPages',
  ),
  SettingsSearchEntry(
    titleKey: 'Auto page turning interval',
    categoryId: 'reader',
    sectionId: 'reading',
    settingKey: 'autoPageTurningInterval',
  ),
  SettingsSearchEntry(
    titleKey: 'Show Chapter Comments',
    categoryId: 'reader',
    sectionId: 'reading',
    settingKey: 'showChapterComments',
  ),
  SettingsSearchEntry(
    titleKey: 'Auto split double page',
    categoryId: 'reader',
    sectionId: 'layout',
    settingKey: 'spreadSplitStrategy',
  ),
  SettingsSearchEntry(
    titleKey: 'Limit image width',
    categoryId: 'reader',
    sectionId: 'layout',
    settingKey: 'limitImageWidth',
  ),
  SettingsSearchEntry(
    titleKey: 'Reader background color',
    categoryId: 'reader',
    sectionId: 'display',
    settingKey: 'readerBackgroundMode',
  ),
  SettingsSearchEntry(
    titleKey: 'Gesture button settings',
    categoryId: 'reader',
    sectionId: 'gesture',
    settingKey: 'gestureButtonsPrefs',
    aliases: ['Floating gesture button'],
  ),
  SettingsSearchEntry(
    titleKey: 'Long press to zoom',
    categoryId: 'reader',
    sectionId: 'gesture',
    settingKey: 'enableLongPressToZoom',
  ),
  SettingsSearchEntry(
    titleKey: 'Quick collect image',
    categoryId: 'reader',
    sectionId: 'gesture',
    settingKey: 'quickCollectImage',
  ),
  SettingsSearchEntry(
    titleKey: 'Reader corner badges',
    categoryId: 'reader',
    sectionId: 'display',
    settingKey: 'readerBadgesPrefs',
    aliases: ['Badges'],
  ),
  SettingsSearchEntry(
    titleKey: 'Show system status bar',
    categoryId: 'reader',
    sectionId: 'display',
    settingKey: 'showSystemStatusBar',
  ),
  SettingsSearchEntry(
    titleKey: 'Image Processing Engine',
    categoryId: 'reader',
    sectionId: 'image',
    settingKey: 'imageProcessingRecipe',
  ),
  SettingsSearchEntry(
    titleKey: 'Custom Image Processing',
    categoryId: 'reader',
    sectionId: 'image',
    settingKey: 'customImageProcessing',
  ),
  SettingsSearchEntry(
    titleKey: 'Number of images preloaded',
    categoryId: 'reader',
    sectionId: 'image',
    settingKey: 'preloadImageCount',
  ),
  SettingsSearchEntry(
    titleKey: 'OCR Source Language',
    categoryId: 'reader',
    sectionId: 'ocr',
    settingKey: 'ocrSourceLanguage',
    aliases: ['OCR'],
  ),
  SettingsSearchEntry(
    titleKey: 'OCR Debug Mode',
    categoryId: 'reader',
    sectionId: 'ocr',
    settingKey: 'ocrDebugMode',
    aliases: ['OCR debug', 'Diagnostics'],
  ),
  SettingsSearchEntry(
    titleKey: 'Translation Settings',
    categoryId: 'reader',
    sectionId: 'ocr',
    aliases: ['Translation provider'],
  ),
  SettingsSearchEntry(
    titleKey: 'AI Organizer Settings',
    categoryId: 'reader',
    sectionId: 'ocr',
    settingKey: 'topicAiConfigPrefs',
    aliases: [
      'AI Organizer',
      'AI 整理',
      'LLM',
      '提示词',
      'Prompt',
      '记忆',
      'Memory',
      'max_tokens',
    ],
  ),
  SettingsSearchEntry(
    titleKey: 'Page Filter',
    categoryId: 'reader',
    sectionId: 'pageFilter',
    aliases: ['Skip pages'],
  ),
  SettingsSearchEntry(
    titleKey: 'LAN Collaboration',
    categoryId: 'reader',
    sectionId: 'collab',
    aliases: ['Collab', 'LAN'],
  ),
  // Home & navigation
  SettingsSearchEntry(
    titleKey: 'Fullscreen mode',
    categoryId: 'homeNav',
    settingKey: 'fullscreenMode',
  ),
  SettingsSearchEntry(
    titleKey: 'Launcher Home layout preview',
    categoryId: 'homeNav',
    settingKey: 'launcherHomeEnabled',
    aliases: ['Launcher', 'Home'],
  ),
  SettingsSearchEntry(
    titleKey: 'Enable tab system',
    categoryId: 'homeNav',
    settingKey: 'tabsEnabled',
    aliases: ['Tabs'],
  ),
  SettingsSearchEntry(
    titleKey: 'Tab bar position',
    categoryId: 'homeNav',
    settingKey: 'tabBarPosition',
  ),
  SettingsSearchEntry(
    titleKey: 'Dual pane layout',
    categoryId: 'homeNav',
    settingKey: 'dualPaneLayoutMode',
    aliases: ['Split pane'],
  ),
  SettingsSearchEntry(
    titleKey: 'Main navigation position',
    categoryId: 'homeNav',
    settingKey: 'navPosition',
  ),
  SettingsSearchEntry(
    titleKey: 'Edge swipe to open nav',
    categoryId: 'homeNav',
    settingKey: 'edgeSwipeEnabled',
  ),
  SettingsSearchEntry(
    titleKey: 'Navigation bar status button',
    categoryId: 'homeNav',
    settingKey: 'navStatusButtonEnabled',
  ),
  SettingsSearchEntry(
    titleKey: 'Initial Page',
    categoryId: 'homeNav',
    settingKey: 'initialPage',
  ),
  SettingsSearchEntry(
    titleKey: 'Multi-Cover Cinematic',
    categoryId: 'homeNav',
    settingKey: 'launcherHomeConfig',
    aliases: [
      'Multi-cover',
      '多封面',
      'Ken Burns',
      '肯伯恩斯',
      'Multi-cover display preset',
      '展示预设',
    ],
  ),
  SettingsSearchEntry(
    titleKey: 'Core Reading source',
    categoryId: 'homeNav',
    settingKey: 'launcherHomeConfig',
    aliases: [
      'Random',
      '随机收藏',
      '随机历史',
      '随机本地',
      '随机混合',
      '随机权重',
      '重复系数',
      'Weighted random',
    ],
  ),
  SettingsSearchEntry(
    titleKey: 'Core Reading metadata display',
    categoryId: 'homeNav',
    settingKey: 'launcherHomeConfig',
    aliases: ['Metadata display', '元信息', '作者', '标签', '简介', '悬浮', 'Overlay'],
  ),
  SettingsSearchEntry(
    titleKey: 'Single-cover layout',
    categoryId: 'homeNav',
    settingKey: 'launcherHomeConfig',
    aliases: ['Portrait split', 'Centered poster', '单封面', '竖向分栏', '居中海报', '布局'],
  ),
  SettingsSearchEntry(
    titleKey: 'Title cleaning',
    categoryId: 'homeNav',
    settingKey: 'topicScopeConfigPrefs',
    aliases: ['标题清洗', '括注', '去除规则', '保留规则', 'Clean display titles'],
  ),
  SettingsSearchEntry(
    titleKey: 'Hero height',
    categoryId: 'homeNav',
    settingKey: 'launcherHomeConfig',
    aliases: ['Tall hero', '核心阅读高度', '增高'],
  ),
  SettingsSearchEntry(
    titleKey: 'Auxiliary info',
    categoryId: 'homeNav',
    settingKey: 'launcherHomeConfig',
    aliases: ['Fold auxiliary', '辅助信息', '折叠', '隐藏'],
  ),
  SettingsSearchEntry(
    titleKey: 'Topics shelf style',
    categoryId: 'homeNav',
    settingKey: 'launcherHomeConfig',
    aliases: ['Shelf style', '专题货架样式', '斜切', '竖切'],
  ),
  SettingsSearchEntry(
    titleKey: 'Show Topics shelf',
    categoryId: 'homeNav',
    settingKey: 'launcherHomeConfig',
    aliases: ['Topics', '专题', 'Random topic', 'Target topic'],
  ),
  // Appearance
  SettingsSearchEntry(
    titleKey: 'Theme',
    categoryId: 'appearance',
    sectionId: 'theme',
    settingKey: 'themeSystemPrefs',
    aliases: ['Color', 'Dark mode'],
  ),
  SettingsSearchEntry(
    titleKey: 'Custom icons',
    categoryId: 'appearance',
    sectionId: 'iconStudio',
    settingKey: 'customIconsPrefs',
    aliases: ['Icon Studio', 'Icons'],
  ),
  SettingsSearchEntry(
    titleKey: 'Comic details art background',
    categoryId: 'appearance',
    sectionId: 'background',
    settingKey: 'enableComicDetailsArtBackground',
  ),
  SettingsSearchEntry(
    titleKey: 'Comic detail background Ken Burns motion',
    categoryId: 'appearance',
    sectionId: 'background',
    settingKey: 'detailKenBurns',
    aliases: ['Ken Burns'],
  ),
  // Browse
  SettingsSearchEntry(
    titleKey: 'Explore Pages',
    categoryId: 'browse',
    settingKey: 'explore_pages',
  ),
  SettingsSearchEntry(
    titleKey: 'Content Filter',
    categoryId: 'browse',
    aliases: ['Filter'],
  ),
  SettingsSearchEntry(
    titleKey: 'Keyword blocking',
    categoryId: 'browse',
    settingKey: 'blockedWords',
  ),
  SettingsSearchEntry(
    titleKey: 'Display mode of comic list',
    categoryId: 'browse',
    settingKey: 'comicListDisplayMode',
  ),
  SettingsSearchEntry(
    titleKey: 'List scroll direction',
    categoryId: 'browse',
    settingKey: 'listScrollDirectionPrefs',
  ),
  SettingsSearchEntry(
    titleKey: 'Auto Language Filters',
    categoryId: 'browse',
    settingKey: 'autoAddLanguageFilter',
  ),
  SettingsSearchEntry(
    titleKey: 'Default Search Target',
    categoryId: 'browse',
    settingKey: 'defaultSearchTarget',
  ),
  // Library
  SettingsSearchEntry(titleKey: 'Local Favorites', categoryId: 'library'),
  SettingsSearchEntry(
    titleKey: 'Local comic optimization',
    categoryId: 'library',
    settingKey: 'localComicOptimization',
  ),
  SettingsSearchEntry(
    titleKey: 'Manage Custom Tags',
    categoryId: 'library',
    aliases: ['Tags'],
  ),
  SettingsSearchEntry(
    titleKey: 'Quick Favorite',
    categoryId: 'library',
    settingKey: 'quickFavorite',
  ),
  // Network
  SettingsSearchEntry(
    titleKey: 'Proxy',
    categoryId: 'network',
    settingKey: 'proxy',
  ),
  SettingsSearchEntry(
    titleKey: 'DNS Overrides',
    categoryId: 'network',
    settingKey: 'dnsOverrides',
  ),
  SettingsSearchEntry(
    titleKey: 'Download Threads',
    categoryId: 'network',
    settingKey: 'downloadThreads',
  ),
  SettingsSearchEntry(
    titleKey: 'Ignore Certificate Errors',
    categoryId: 'network',
    settingKey: 'ignoreBadCertificate',
    aliases: ['Certificate', 'SSL'],
  ),
  SettingsSearchEntry(
    titleKey: 'Translation Settings',
    categoryId: 'network',
    aliases: ['Translation provider', 'API Key'],
  ),
  SettingsSearchEntry(
    titleKey: 'AI Organizer Settings',
    categoryId: 'network',
    settingKey: 'topicAiConfigPrefs',
    aliases: [
      'AI Organizer',
      'AI 整理',
      'LLM',
      '提示词',
      'Prompt',
      '记忆',
      'Memory',
      'max_tokens',
    ],
  ),
  SettingsSearchEntry(
    titleKey: 'LAN Collaboration',
    categoryId: 'network',
    aliases: ['LAN server'],
  ),
  // Data
  SettingsSearchEntry(
    titleKey: 'Storage Management',
    categoryId: 'data',
    aliases: ['Storage'],
  ),
  SettingsSearchEntry(
    titleKey: 'Cache Limit',
    categoryId: 'data',
    settingKey: 'cacheSize',
  ),
  SettingsSearchEntry(
    titleKey: 'Comic metadata cache',
    categoryId: 'data',
    settingKey: 'comicMetaCacheEnabled',
    aliases: ['Metadata cache', 'Comic metadata'],
  ),
  SettingsSearchEntry(
    titleKey: 'Comic metadata cache limit',
    categoryId: 'data',
    settingKey: 'comicMetaCacheLimitMB',
    aliases: ['Metadata cache limit'],
  ),
  SettingsSearchEntry(
    titleKey: 'Export App Data',
    categoryId: 'data',
    aliases: ['Backup', 'Export'],
  ),
  SettingsSearchEntry(
    titleKey: 'Import App Data',
    categoryId: 'data',
    aliases: ['Restore', 'Import'],
  ),
  SettingsSearchEntry(
    titleKey: 'Data Sync',
    categoryId: 'data',
    settingKey: 'webdav',
    aliases: ['WebDAV', 'Sync'],
  ),
  SettingsSearchEntry(
    titleKey: 'Skip Setting Fields',
    categoryId: 'data',
    settingKey: 'disableSyncFields',
    aliases: ['Disable sync fields'],
  ),
  // App & maintenance
  SettingsSearchEntry(
    titleKey: 'Language',
    categoryId: 'appMaintenance',
    settingKey: 'language',
  ),
  SettingsSearchEntry(
    titleKey: 'Authorization Required',
    categoryId: 'appMaintenance',
    settingKey: 'authorizationRequired',
  ),
  SettingsSearchEntry(
    titleKey: 'Check for updates on startup',
    categoryId: 'appMaintenance',
    settingKey: 'checkUpdateOnStart',
  ),
  SettingsSearchEntry(titleKey: 'About', categoryId: 'appMaintenance'),
  SettingsSearchEntry(
    titleKey: 'Reading Stats',
    categoryId: 'appMaintenance',
    aliases: ['Statistics'],
  ),
  SettingsSearchEntry(
    titleKey: 'Merge synonymous tags in statistics',
    categoryId: 'appMaintenance',
    settingKey: 'enableTagMapping',
  ),
  SettingsSearchEntry(
    titleKey: 'Debug',
    categoryId: 'appMaintenance',
    aliases: ['Diagnostics', 'Log', 'JS Evaluator'],
  ),
  SettingsSearchEntry(
    titleKey: 'Open Log',
    categoryId: 'appMaintenance',
    aliases: ['Log'],
  ),
];

/// Search the registry in the current UI language. [translate] defaults
/// to `.tl`; tests may inject a fake translator.
List<SettingsSearchEntry> searchSettings(
  String query, {
  String Function(String key)? translate,
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  final tr = translate ?? ((k) => k.tl);
  bool hit(String s) => s.toLowerCase().contains(q);
  return settingsSearchRegistry.where((e) {
    if (hit(tr(e.titleKey)) || hit(e.titleKey)) return true;
    if (e.settingKey != null && hit(e.settingKey!)) return true;
    for (final a in e.aliases) {
      if (hit(tr(a)) || hit(a)) return true;
    }
    final cat = settingsCategoryById(e.categoryId);
    if (cat != null && hit(tr(cat.titleKey))) return true;
    return false;
  }).toList();
}

/// Group heading inside a settings page (L2/L3 grouping).
class SettingsGroupHeading extends StatelessWidget {
  const SettingsGroupHeading({super.key, required this.title, this.subtitle});
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (subtitle != null)
            Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

/// Breadcrumb row: Category > Section, with optional back action.
class SettingsBreadcrumb extends StatelessWidget {
  const SettingsBreadcrumb({super.key, required this.parts, this.onBack});

  final List<String> parts;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        if (onBack != null)
          IconButton(
            key: const ValueKey('settings-breadcrumb-back'),
            icon: const Icon(Icons.arrow_back),
            tooltip: 'Back'.tl,
            onPressed: onBack,
          ),
        Expanded(
          child: Text(
            parts.join('  ›  '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
      ],
    );
  }
}

/// Sync badge driven by the real isolation list in appdata
/// ([Appdata.isLocalOnlySetting]); never a hardcoded copy.
class SettingSyncBadge extends StatelessWidget {
  const SettingSyncBadge({super.key, required this.settingKey});
  final String settingKey;

  @override
  Widget build(BuildContext context) {
    final localOnly = Appdata.isLocalOnlySetting(settingKey);
    final userExcluded =
        !localOnly && appdata.isUserExcludedFromSync(settingKey);
    final label = localOnly
        ? 'This device only'.tl
        : userExcluded
        ? 'Excluded from sync'.tl
        : 'Synced'.tl;
    return Chip(
      key: ValueKey('sync-badge-$settingKey'),
      avatar: Icon(
        localOnly || userExcluded ? Icons.smartphone : Icons.cloud_outlined,
        size: 14,
      ),
      label: Text(label, style: const TextStyle(fontSize: 11)),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
  }
}

/// Accumulates overscroll beyond a scroll boundary; fires once the
/// accumulated distance passes [threshold], then locks briefly so one
/// inertial fling cannot skip multiple categories.
class ScrollChainAccumulator {
  ScrollChainAccumulator({this.threshold = 56});
  final double threshold;
  double _acc = 0;
  DateTime? _lockedUntil;
  int _lockedDir = 0;
  DateTime? _lastAdd;
  int? add(double overscroll, {DateTime? now}) {
    final t = now ?? DateTime.now();
    // Lock only the direction that just chained (inertia); a deliberate
    // reverse scroll may chain back immediately.
    if (_lockedUntil != null &&
        t.isBefore(_lockedUntil!) &&
        overscroll.sign == _lockedDir) {
      return null;
    }
    if (overscroll == 0) return null;
    // Partial accumulation expires when the user pauses, so a later
    // unrelated boundary touch cannot complete an old gesture.
    if (_lastAdd != null &&
        t.difference(_lastAdd!) > const Duration(milliseconds: 600)) {
      _acc = 0;
    }
    _lastAdd = t;
    if (_acc != 0 && overscroll.sign != _acc.sign) _acc = 0;
    _acc += overscroll;
    if (_acc.abs() >= threshold) {
      final dir = _acc > 0 ? 1 : -1;
      _acc = 0;
      _lockedUntil = t.add(const Duration(milliseconds: 700));
      _lockedDir = dir;
      return dir;
    }
    return null;
  }

  void reset() => _acc = 0;
}

/// Wraps a settings category/section scroll view. Continued scrolling
/// past the bottom chains to the next category (dir=+1), past the top
/// to the previous (dir=-1). When [startAtBottom] the descendant
/// scrollable is jumped to its end after first layout (reverse entry).
/// Overscroll notifications are consumed when [consume] so nested
/// reader-section chaining does not also trigger global chaining.
class SettingsScrollChaining extends StatefulWidget {
  const SettingsScrollChaining({
    super.key,
    required this.child,
    required this.onChain,
    this.startAtBottom = false,
    this.consume = false,
    this.canChain,
  });
  final Widget child;
  final void Function(int direction) onChain;
  final bool startAtBottom;
  final bool consume;

  /// When set and it returns false for a direction, boundary scrolling
  /// in that direction is NOT consumed here and bubbles to an outer
  /// chaining (e.g. last reader section -> next global category).
  final bool Function(int direction)? canChain;
  static final _sharedAcc = ScrollChainAccumulator();
  @visibleForTesting
  static void debugResetChainLock() {
    _sharedAcc._acc = 0;
    _sharedAcc._lockedUntil = null;
    _sharedAcc._lastAdd = null;
  }

  @override
  State<SettingsScrollChaining> createState() => _SettingsScrollChainingState();
}

class _SettingsScrollChainingState extends State<SettingsScrollChaining> {
  // Wheel events reach every ancestor Listener; a consuming inner
  // chaining (reader section) marks the event so the outer global
  // chaining does not also switch category for the same notch.
  static final _handledWheelEvents = Expando<bool>();
  // Shared across rebuilds/category switches so the post-chain lock
  // survives the new category mounting; otherwise inertia on a short
  // category immediately chains again and skips it.
  ScrollChainAccumulator get _acc => SettingsScrollChaining._sharedAcc;
  final _key = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.startAtBottom) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToBottom(0));
    }
  }

  void _jumpToBottom(int attempt) {
    if (!mounted || attempt > 5) return;
    ScrollableState? found;
    void visit(Element e) {
      if (found != null) return;
      if (e is StatefulElement && e.state is ScrollableState) {
        found = e.state as ScrollableState;
        return;
      }
      e.visitChildren(visit);
    }

    _key.currentContext?.visitChildElements(visit);
    final pos = found?.position;
    if (pos != null && pos.hasContentDimensions && pos.maxScrollExtent > 0) {
      pos.jumpTo(pos.maxScrollExtent);
    } else {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _jumpToBottom(attempt + 1),
      );
    }
  }

  bool _onNotification(ScrollNotification n) {
    if (n is OverscrollNotification && n.depth == 0) {
      // overscroll > 0: beyond bottom (scrolling further down content);
      // overscroll < 0: beyond top.
      final wantDir = n.overscroll > 0 ? 1 : -1;
      if (widget.canChain != null && !widget.canChain!(wantDir)) {
        return false;
      }
      final dir = _acc.add(n.overscroll);
      if (dir != null) widget.onChain(dir);
      return widget.consume || dir != null;
    }
    return false;
  }

  ScrollPosition? _verticalPosition() {
    ScrollPosition? found;
    void visit(Element e) {
      if (found != null) return;
      if (e is StatefulElement && e.state is ScrollableState) {
        final pos = (e.state as ScrollableState).position;
        if (pos.axis == Axis.vertical) {
          found = pos;
          return;
        }
      }
      e.visitChildren(visit);
    }

    _key.currentContext?.visitChildElements(visit);
    return found;
  }

  /// Desktop mouse-wheel / trackpad path. The settings lists use
  /// ClampingScrollPhysics plus a smooth-scroll provider that animates
  /// the controller, so wheel scrolling at a boundary never emits an
  /// OverscrollNotification — the drag-only listener above therefore
  /// never fired on desktop. Here a wheel delta that arrives while the
  /// list is already at the corresponding boundary counts as continued
  /// scrolling past it. The delta that merely reaches the boundary is
  /// not counted, so arriving at the bottom never chains by itself.
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final dy = event.scrollDelta.dy;
    if (dy == 0) return;
    final pos = _verticalPosition();
    if (pos == null || !pos.hasContentDimensions) return;
    final atBottom = pos.pixels >= pos.maxScrollExtent - 0.5;
    final atTop = pos.pixels <= pos.minScrollExtent + 0.5;
    if (_handledWheelEvents[event] == true) return;
    if ((dy > 0 && atBottom) || (dy < 0 && atTop)) {
      final wantDir = dy > 0 ? 1 : -1;
      if (widget.canChain != null && !widget.canChain!(wantDir)) return;
      if (widget.consume) _handledWheelEvents[event] = true;
      final dir = _acc.add(dy);
      if (dir != null) widget.onChain(dir);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: _onPointerSignal,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onNotification,
        child: KeyedSubtree(key: _key, child: widget.child),
      ),
    );
  }
}
