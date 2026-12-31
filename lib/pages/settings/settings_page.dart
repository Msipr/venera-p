import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_reorderable_grid_view/widgets/reorderable_builder.dart';
import 'package:local_auth/local_auth.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/gesture_buttons.dart';
import 'package:venera/foundation/list_scroll_direction.dart';
import 'package:venera/components/reader_badges.dart';
import 'package:venera/components/gesture_buttons.dart';
import 'package:venera/foundation/theme_system.dart';
import 'package:venera/foundation/system_ui_controller.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_meta_cache.dart';
import 'package:venera/foundation/storage/storage_manager.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/local_comic_details.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/pages/stats/reading_stats_page.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/foundation/topic/topic_ai_organizer.dart';
import 'package:venera/foundation/topic/topic_repository.dart';
import 'package:venera/pages/topic_hub_page.dart';
import 'package:venera/foundation/image_processing/image_processing_engine.dart';
import 'package:venera/foundation/image_processing/logical_page.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';
import 'package:venera/foundation/collab/collab_server.dart';
import 'package:venera/pages/image_processing/collab_settings_dialog.dart';
import 'package:venera/pages/image_processing/image_processing_preview_page.dart';
import 'package:venera/pages/settings/content_filter_page.dart';
import 'package:venera/pages/settings/storage_manager_page.dart';
import 'package:venera/pages/settings/settings_framework.dart';
import 'package:venera/pages/settings/manage_custom_tags_page.dart';
import 'package:venera/network/app_dio.dart';
import 'package:venera/utils/data.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/translation_credential_store.dart';
import 'package:venera/foundation/ocr/translation_http_engines.dart';
import 'package:venera/foundation/ocr/translation_provider_store.dart';

part 'reader.dart';
part 'explore_settings.dart';
part 'setting_components.dart';
part 'appearance.dart';
part 'local_favorites.dart';
part 'app.dart';
part 'about.dart';
part 'network.dart';
part 'debug.dart';
part 'translation_settings.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    this.initialPage = -1,
    this.initialCategoryId,
    this.initialSectionId,
    super.key,
  });

  /// Legacy index into the pre-reorg category list; mapped to a stable
  /// category ID. Prefer [initialCategoryId].
  final int initialPage;
  final String? initialCategoryId;
  final String? initialSectionId;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  String? _currentCategoryId;
  String? _currentSectionId;
  String _query = '';
  bool _chainStartBottom = false;
  final _searchController = TextEditingController();

  ColorScheme get colors => Theme.of(context).colorScheme;
  bool get enableTwoViews => context.width > 720;

  static const _legacyIndexToCategory = [
    'browse',
    'reader',
    'appearance',
    'library',
    'data',
    'network',
    'appMaintenance',
    'appMaintenance',
    'appMaintenance',
  ];

  @override
  void initState() {
    super.initState();
    _currentCategoryId =
        widget.initialCategoryId ??
        (widget.initialPage >= 0 &&
                widget.initialPage < _legacyIndexToCategory.length
            ? _legacyIndexToCategory[widget.initialPage]
            : null);
    _currentSectionId = widget.initialSectionId;
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Widget _buildCategory(String categoryId, String? sectionId) {
    switch (categoryId) {
      case 'reader':
        return ReaderSettings(
          useSectionNavigation: true,
          initialSection: sectionId,
        );
      case 'homeNav':
        return const AppearanceSettings(section: 'homeNav');
      case 'appearance':
        return AppearanceSettings(
          section: sectionId == 'iconStudio' ? 'iconStudio' : 'appearance',
        );
      case 'browse':
        return const ExploreSettings();
      case 'library':
        return const LocalFavoritesSettings();
      case 'network':
        return const NetworkSettings();
      case 'data':
        return const AppSettings(section: 'data');
      case 'appMaintenance':
        return const AppSettings(section: 'appMaintenance');
      default:
        return const SizedBox();
    }
  }

  void _openCategory(String categoryId, {String? sectionId}) {
    if (enableTwoViews) {
      setState(() {
        _currentCategoryId = categoryId;
        _currentSectionId = sectionId;
        // Manual selection always opens at the top; only reverse
        // scroll-chaining enters from the bottom.
        _chainStartBottom = false;
      });
    } else {
      context.to(
        () => _SettingsDetailPage(
          categoryId: categoryId,
          buildPage: (id) =>
              _buildCategory(id, id == categoryId ? sectionId : null),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(child: buildBody());
  }

  Widget buildBody() {
    if (enableTwoViews) {
      return Row(
        children: [
          SizedBox(width: 280, height: double.infinity, child: buildLeft()),
          Container(
            height: double.infinity,
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: context.colorScheme.outlineVariant,
                  width: 0.6,
                ),
              ),
            ),
          ),
          Expanded(child: buildRight()),
        ],
      );
    }
    return buildLeft();
  }

  Widget buildLeft() {
    return Material(
      child: Column(
        children: [
          SizedBox(height: MediaQuery.of(context).padding.top),
          SizedBox(
            height: 56,
            child: Row(
              children: [
                const SizedBox(width: 8),
                Tooltip(
                  message: "Back".tl,
                  child: IconButton(
                    icon: const Icon(Icons.arrow_back),
                    onPressed: context.pop,
                  ),
                ),
                const SizedBox(width: 24),
                Text("Settings".tl, style: ts.s20),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              key: const ValueKey('settings-search-field'),
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search settings'.tl,
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      ),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: _query.trim().isEmpty
                ? buildCategories()
                : buildSearchResults(),
          ),
        ],
      ),
    );
  }

  Widget buildSearchResults() {
    final results = searchSettings(_query);
    if (results.isEmpty) {
      return Center(child: Text('No settings found'.tl));
    }
    return ListView.builder(
      itemCount: results.length,
      itemBuilder: (context, index) {
        final entry = results[index];
        final cat = settingsCategoryById(entry.categoryId);
        return ListTile(
          key: ValueKey(
            'settings-search-${entry.categoryId}-${entry.titleKey}',
          ),
          leading: Icon(cat?.icon ?? Icons.settings_outlined),
          title: Text(entry.titleKey.tl),
          subtitle: Text(
            [
              if (cat != null) cat.titleKey.tl,
              if (entry.sectionId != null) entry.sectionId!,
            ].join('  ›  '),
          ),
          trailing: entry.settingKey == null
              ? null
              : SettingSyncBadge(settingKey: entry.settingKey!),
          onTap: () =>
              _openCategory(entry.categoryId, sectionId: entry.sectionId),
        );
      },
    );
  }

  Widget buildCategories() {
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: settingsCategories.length,
      itemBuilder: (context, index) {
        final cat = settingsCategories[index];
        final selected = cat.id == _currentCategoryId;
        return Padding(
          padding: enableTwoViews
              ? const EdgeInsets.fromLTRB(8, 0, 8, 0)
              : EdgeInsets.zero,
          child: InkWell(
            key: ValueKey('settings-category-${cat.id}'),
            onTap: () => _openCategory(cat.id),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              decoration: BoxDecoration(
                color: selected
                    ? colors.primaryContainer.withValues(alpha: 0.36)
                    : null,
                border: Border(
                  left: BorderSide(
                    color: selected ? colors.primary : Colors.transparent,
                    width: 2,
                  ),
                ),
              ),
              child: Row(
                children: [
                  Icon(cat.icon),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          cat.titleKey.tl,
                          style: ts.s16,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          cat.descriptionKey.tl,
                          style: ts.s12,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (selected) const Icon(Icons.arrow_right),
                ],
              ),
            ),
          ).paddingVertical(4),
        );
      },
    );
  }

  Widget buildRight() {
    final id = _currentCategoryId;
    if (id == null) return const SizedBox();
    return SettingsScrollChaining(
      key: ValueKey('settings_detail_${id}_${_currentSectionId ?? ''}'),
      startAtBottom: _chainStartBottom,
      onChain: (dir) {
        final i = settingsCategories.indexWhere((c) => c.id == id);
        final j = i + dir;
        if (i < 0 || j < 0 || j >= settingsCategories.length) return;
        setState(() {
          _currentCategoryId = settingsCategories[j].id;
          _currentSectionId = null;
          _chainStartBottom = dir < 0;
        });
      },
      child: _buildCategory(id, _currentSectionId),
    );
  }
}

class _SettingsDetailPage extends StatefulWidget {
  const _SettingsDetailPage({
    required this.categoryId,
    required this.buildPage,
  });

  final String categoryId;
  final Widget Function(String categoryId) buildPage;

  @override
  State<_SettingsDetailPage> createState() => _SettingsDetailPageState();
}

class _SettingsDetailPageState extends State<_SettingsDetailPage> {
  late String _id = widget.categoryId;
  bool _startBottom = false;

  @override
  Widget build(BuildContext context) {
    return Material(
      child: SettingsScrollChaining(
        key: ValueKey('settings-chain-$_id'),
        startAtBottom: _startBottom,
        onChain: (dir) {
          final i = settingsCategories.indexWhere((c) => c.id == _id);
          final j = i + dir;
          if (i < 0 || j < 0 || j >= settingsCategories.length) return;
          setState(() {
            _id = settingsCategories[j].id;
            _startBottom = dir < 0;
          });
        },
        child: widget.buildPage(_id),
      ),
    );
  }
}
