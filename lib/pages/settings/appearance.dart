part of 'settings_page.dart';

/// UI-only derived Multi-Cover display preset. Never
/// persisted: the three orthogonal config fields are the
/// single source of truth, so no state can drift.
enum _MultiCoverDisplayPreset {
  classic7b,
  centeredGallery,
  strongCinema,
  custom,
}

_MultiCoverDisplayPreset _matchedMultiCoverPreset(LauncherHomeConfig c) {
  if (c.heroMultiCoverLayout == MultiCoverLayoutMode.leftAligned &&
      c.heroMultiCoverBreathingIntensity ==
          MultiCoverBreathingIntensity.standard &&
      c.heroMultiCoverSideDim == MultiCoverSideDim.off) {
    return _MultiCoverDisplayPreset.classic7b;
  }
  if (c.heroMultiCoverLayout == MultiCoverLayoutMode.centeredPeek &&
      c.heroMultiCoverBreathingIntensity ==
          MultiCoverBreathingIntensity.standard &&
      c.heroMultiCoverSideDim == MultiCoverSideDim.soft) {
    return _MultiCoverDisplayPreset.centeredGallery;
  }
  if (c.heroMultiCoverLayout == MultiCoverLayoutMode.centeredPeek &&
      c.heroMultiCoverBreathingIntensity ==
          MultiCoverBreathingIntensity.strong &&
      c.heroMultiCoverSideDim == MultiCoverSideDim.soft) {
    return _MultiCoverDisplayPreset.strongCinema;
  }
  return _MultiCoverDisplayPreset.custom;
}

/// UI-only derived random weight preset. Never persisted:
/// the three orthogonal weight fields are the truth.
enum _HeroRandomWeightPreset {
  dormantInProgress,
  balancedExplore,
  resumePriority,
  longReadsFirst,
  deepBacklog,
  custom,
}

_HeroRandomWeightPreset _matchedRandomWeightPreset(LauncherHomeConfig c) {
  final p = c.heroRandomProgressWeight;
  final r = c.heroRandomRecencyWeight;
  final d = c.heroRandomDurationWeight;
  if (p == HeroRandomProgressWeight.boostInProgress &&
      r == HeroRandomRecencyWeight.preferDormant &&
      d == HeroRandomDurationWeight.neutral) {
    return _HeroRandomWeightPreset.dormantInProgress;
  }
  if (p == HeroRandomProgressWeight.neutral &&
      r == HeroRandomRecencyWeight.neutral &&
      d == HeroRandomDurationWeight.neutral) {
    return _HeroRandomWeightPreset.balancedExplore;
  }
  if (p == HeroRandomProgressWeight.boostInProgress &&
      r == HeroRandomRecencyWeight.neutral &&
      d == HeroRandomDurationWeight.neutral) {
    return _HeroRandomWeightPreset.resumePriority;
  }
  if (p == HeroRandomProgressWeight.neutral &&
      r == HeroRandomRecencyWeight.cooldownRecent &&
      d == HeroRandomDurationWeight.boostHigh) {
    return _HeroRandomWeightPreset.longReadsFirst;
  }
  if (p == HeroRandomProgressWeight.boostUnread &&
      r == HeroRandomRecencyWeight.preferDormant &&
      d == HeroRandomDurationWeight.boostLow) {
    return _HeroRandomWeightPreset.deepBacklog;
  }
  return _HeroRandomWeightPreset.custom;
}

class AppearanceSettings extends StatefulWidget {
  const AppearanceSettings({super.key, this.section});

  /// null = all (legacy), 'homeNav', 'appearance', or 'iconStudio'.
  final String? section;

  @override
  State<AppearanceSettings> createState() => _AppearanceSettingsState();
}

class _AppearanceSettingsState extends State<AppearanceSettings> {
  bool _showIconStudio = false;
  bool _expandMultiCoverCustom = false;
  bool _expandRandomCustom = false;

  /// Cached topic albums for the Target topic selector;
  /// loaded once (never per build), cleared when the hero
  /// source switches so a fresh snapshot is read.
  List<TopicAlbum>? _topicAlbumsCache;

  List<TopicAlbum> _topicAlbums() {
    if (_topicAlbumsCache != null) return _topicAlbumsCache!;
    try {
      final snapshot = TopicRepository().loadTopicSnapshot();
      _topicAlbumsCache = [
        ...snapshot.customAlbums,
        ...snapshot.autoAlbums,
        ...snapshot.smartAlbums,
      ].where((a) => a.works.isNotEmpty).toList();
    } catch (_) {
      _topicAlbumsCache = const [];
    }
    return _topicAlbumsCache!;
  }

  @override
  void initState() {
    super.initState();
    appdata.settings['enableComicDetailsArtBackground'] ??= true;
    appdata.settings['tabletDualPaneEnabled'] ??= false;
    appdata.settings['tabletDualPaneRatio'] ??= 0.42;
    appdata.settings['navPosition'] ??= 'original';
    appdata.settings['navBehavior'] ??= 'auto';
    appdata.settings['edgeSwipeEnabled'] ??= false;
    appdata.settings['edgeSwipeWidth'] ??= 24.0;
    appdata.settings['launcherHomeEnabled'] ??= false;
    appdata.settings.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    appdata.settings.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    if (App.isMobile) {
      SystemUiController.syncSystemUi();
    }
    if (mounted) {
      setState(() {});
    }
  }

  LauncherHomeConfig _getLauncherConfig() {
    final raw = appdata.settings['launcherHomeConfig'];
    if (raw is Map) {
      final Map<String, dynamic> converted = {};
      for (final entry in raw.entries) {
        converted[entry.key.toString()] = entry.value;
      }
      return LauncherHomeConfig.fromJson(converted);
    }
    return LauncherHomeConfig.defaultConfig();
  }

  List<String> _favoriteFolderNames() {
    try {
      return LocalFavoritesManager().folderNames;
    } catch (_) {
      return const [];
    }
  }

  void _saveLauncherConfig(LauncherHomeConfig config) {
    appdata.settings['launcherHomeConfig'] = config.toJson();
    appdata.saveData();
    setState(() {});
  }

  /// Checkbox multi-select; empty selection means "all".
  Future<void> _pickMultiSelect({
    required String title,
    required List<(String, String)> options,
    required List<String> selected,
    required ValueChanged<List<String>> onChanged,
  }) async {
    final current = selected.toSet();
    final result = await showDialog<List<String>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 360,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final (value, label) in options)
                  CheckboxListTile(
                    title: Text(label),
                    value: current.contains(value),
                    onChanged: (checked) => setDialogState(() {
                      if (checked == true) {
                        current.add(value);
                      } else {
                        current.remove(value);
                      }
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text('Cancel'.tl),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, current.toList()..sort()),
              child: Text('OK'.tl),
            ),
          ],
        ),
      ),
    );
    if (result != null) onChanged(result);
  }

  void _applyPerformanceProfile(String profile) {
    appdata.settings['navStatusPerformanceProfile'] = profile;
    if (profile == 'staticPowerSave') {
      appdata.settings['navStatusBatteryListenMode'] = 'periodic';
      appdata.settings['navStatusDownloadListenMode'] = 'onVisible';
      appdata.settings['navStatusRefreshMode'] = 'threshold';
      appdata.settings['navStatusBatteryStepThreshold'] = 5;
      appdata.settings['navStatusTimeRefreshMode'] = 'minute';
      appdata.settings['navStatusAnimationEnabled'] = false;
      appdata.settings['navStatusBatteryMoveAnimation'] = false;
      appdata.settings['navStatusRingProgressAnimation'] = false;
      appdata.settings['navStatusBadgeAnimation'] = false;
      appdata.settings['navStatusTimeAnimationEnabled'] = false;
    } else if (profile == 'balanced') {
      appdata.settings['navStatusBatteryListenMode'] = 'periodic';
      appdata.settings['navStatusDownloadListenMode'] = 'realtime';
      appdata.settings['navStatusRefreshMode'] = 'threshold';
      appdata.settings['navStatusBatteryStepThreshold'] = 2;
      appdata.settings['navStatusTimeRefreshMode'] = 'minute';
      appdata.settings['navStatusAnimationEnabled'] = true;
      appdata.settings['navStatusBatteryMoveAnimation'] = true;
      appdata.settings['navStatusRingProgressAnimation'] = true;
      appdata.settings['navStatusBadgeAnimation'] = true;
      appdata.settings['navStatusTimeAnimationEnabled'] = true;
      appdata.settings['navStatusAnimationDuration'] = 300;
    } else if (profile == 'responsive') {
      appdata.settings['navStatusBatteryListenMode'] = 'realtime';
      appdata.settings['navStatusDownloadListenMode'] = 'realtime';
      appdata.settings['navStatusRefreshMode'] = 'realtime';
      appdata.settings['navStatusBatteryStepThreshold'] = 1;
      appdata.settings['navStatusTimeRefreshMode'] = 'second';
      appdata.settings['navStatusAnimationEnabled'] = true;
      appdata.settings['navStatusBatteryMoveAnimation'] = true;
      appdata.settings['navStatusRingProgressAnimation'] = true;
      appdata.settings['navStatusBadgeAnimation'] = true;
      appdata.settings['navStatusTimeAnimationEnabled'] = true;
      appdata.settings['navStatusAnimationDuration'] = 200;
    }
    appdata.saveData();
    SystemStatusService.instance.reconfigureFromSettings();
    setState(() {});
  }

  String _themePageId = 'home';
  IconSchemeScope _iconSchemeScope = IconSchemeScope.all;

  void _saveTheme(ThemeSystemConfig cfg) {
    saveThemeSystemConfig(cfg);
    App.forceRebuild();
    setState(() {});
  }

  /// Import a loading icon image/GIF/SVG directly: validate,
  /// store, assign the loading slot, and switch display mode
  /// so it actually shows (default mode is image-only).
  Future<void> _importLoadingIcon() async {
    final f = await selectFile(
      ext: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'svg'],
    );
    if (f == null) return;
    final isSvg = f.path.toLowerCase().endsWith('.svg');
    final valid = isSvg
        ? await isSafeSvgFile(f.path)
        : await isValidIconImageFile(f.path);
    if (!valid) {
      if (mounted) context.showMessage(message: 'Invalid image file'.tl);
      return;
    }
    final stored = await importCustomIconImage(f.path);
    saveCustomIconsConfig(
      loadCustomIconsConfig().withSlot(
        'loading',
        CustomIconSpec(
          kind: isSvg ? CustomIconKind.svg : CustomIconKind.image,
          value: stored,
        ),
      ),
    );
    final cfg = loadThemeSystemConfig();
    _saveTheme(
      cfg.copyWith(
        loadingDisplayMode: cfg.loadingImagePaths.isEmpty
            ? LoadingDisplayMode.icon
            : LoadingDisplayMode.imageWithIcon,
      ),
    );
  }

  Widget _colorSwatches(
    String label,
    int? current,
    void Function(int?) onPick,
  ) {
    const colors = [
      0xFF1565C0,
      0xFF2E7D32,
      0xFFC62828,
      0xFF6A1B9A,
      0xFFEF6C00,
      0xFF00838F,
      0xFF000000,
      0xFFFFFFFF,
      0xFFFFEB3B,
      0xFF212121,
    ];
    return ListTile(
      title: Text(label),
      subtitle: Wrap(
        spacing: 8,
        children: [
          for (final c in colors)
            InkWell(
              onTap: () => onPick(c),
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: Color(c),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: current == c
                        ? Theme.of(context).colorScheme.primary
                        : Colors.grey,
                    width: current == c ? 3 : 1,
                  ),
                ),
              ),
            ),
          TextButton(onPressed: () => onPick(null), child: Text('Clear'.tl)),
        ],
      ),
    );
  }

  List<Widget> _themeSystemSlivers() {
    final cfg = loadThemeSystemConfig();
    final resolved = cfg.resolve();
    Widget sliver(Widget w) => SliverToBoxAdapter(child: w);
    return [
      sliver(
        ListTile(
          title: Text('Theme System'.tl),
          subtitle: Text(
            '${'Current'.tl}: ${resolved.preset.labelKey.tl}'
            '${resolved.isHoliday ? ' (${resolved.holiday.labelKey.tl})' : ''}',
          ),
        ),
      ),
      SelectSetting(
        title: "Theme Mode".tl,
        settingKey: "theme_mode",
        optionTranslation: {
          "system": "System".tl,
          "light": "Light".tl,
          "dark": "Dark".tl,
        },
        onChanged: () async {
          App.forceRebuild();
        },
      ).toSliver(),
      SelectSetting(
        title: "Theme Color".tl,
        settingKey: "color",
        optionTranslation: {
          "system": "System".tl,
          "red": "Red".tl,
          "pink": "Pink".tl,
          "purple": "Purple".tl,
          "green": "Green".tl,
          "orange": "Orange".tl,
          "blue": "Blue".tl,
          "yellow": "Yellow".tl,
          "cyan": "Cyan".tl,
        },
        onChanged: () async {
          // Legacy theme color only seeds standard/custom; selecting it
          // must take effect immediately, so leave any preset override.
          final cfg = loadThemeSystemConfig();
          // Theme color controls Venera Classic: clear holiday and
          // schedule overrides that would mask it.
          saveThemeSystemConfig(
            cfg.copyWith(
              preset: cfg.preset == ThemePreset.custom
                  ? ThemePreset.custom
                  : ThemePreset.standard,
              manualHolidayOverride: HolidayTheme.none,
              scheduleEnabled: false,
            ),
          );
          await App.init();
          App.forceRebuild();
        },
      ).toSliver(),
      sliver(
        ListTile(
          title: Text('Theme preset'.tl),
          trailing: DropdownButton<ThemePreset>(
            value: cfg.preset,
            items: [
              for (final p in ThemePreset.values)
                DropdownMenuItem(value: p, child: Text(p.labelKey.tl)),
            ],
            onChanged: (v) {
              if (v != null) {
                _saveTheme(
                  cfg.copyWith(
                    preset: v,
                    manualHolidayOverride: v == ThemePreset.standard
                        ? HolidayTheme.none
                        : cfg.manualHolidayOverride,
                  ),
                );
              }
            },
          ),
        ),
      ),
      sliver(
        SwitchListTile(
          title: Text('Automatic holiday theme'.tl),
          subtitle: Text('Local date, static by default'.tl),
          value: cfg.holidayAutoEnabled,
          onChanged: (v) => _saveTheme(cfg.copyWith(holidayAutoEnabled: v)),
        ),
      ),
      if (resolved.isHoliday)
        sliver(
          SwitchListTile(
            title: Text('Dynamic holiday effects'.tl),
            value: cfg.dynamicEffects,
            onChanged: (v) => _saveTheme(cfg.copyWith(dynamicEffects: v)),
          ),
        ),
      sliver(
        ListTile(
          title: Text('Manual holiday override'.tl),
          trailing: DropdownButton<String>(
            value: cfg.manualHolidayOverride?.storageName ?? 'auto',
            items: [
              DropdownMenuItem(value: 'auto', child: Text('Auto'.tl)),
              for (final h in HolidayTheme.values)
                DropdownMenuItem(
                  value: h.storageName,
                  child: Text(h.labelKey.tl),
                ),
            ],
            onChanged: (v) => _saveTheme(
              cfg.copyWith(
                manualHolidayOverride: v == 'auto'
                    ? null
                    : HolidayThemeX.fromStorageName(v),
              ),
            ),
          ),
        ),
      ),
      sliver(
        ListTile(
          title: Text('Font size scale'.tl),
          subtitle: Slider(
            value: cfg.fontScale,
            min: ThemeSystemConfig.minFontScale,
            max: ThemeSystemConfig.maxFontScale,
            divisions: 16,
            label: cfg.fontScale.toStringAsFixed(2),
            onChanged: (v) => _saveTheme(cfg.copyWith(fontScale: v)),
          ),
        ),
      ),
      sliver(
        _colorSwatches('Custom primary color'.tl, cfg.customColors.primary, (
          c,
        ) {
          _saveTheme(
            cfg.copyWith(
              preset: ThemePreset.custom,
              customColors: cfg.customColors.copyWith(
                primary: c,
                clearPrimary: c == null,
              ),
            ),
          );
        }),
      ),
      sliver(
        _colorSwatches(
          'Custom background color'.tl,
          cfg.customColors.background,
          (c) {
            _saveTheme(
              cfg.copyWith(
                preset: ThemePreset.custom,
                customColors: cfg.customColors.copyWith(
                  background: c,
                  clearBackground: c == null,
                ),
              ),
            );
          },
        ),
      ),
      sliver(
        _colorSwatches('Custom text color'.tl, cfg.customColors.text, (c) {
          _saveTheme(
            cfg.copyWith(
              preset: ThemePreset.custom,
              customColors: cfg.customColors.copyWith(
                text: c,
                clearText: c == null,
              ),
            ),
          );
        }),
      ),
      sliver(
        ListTile(
          title: Text('Reader toolbar theme'.tl),
          trailing: DropdownButton<ReaderToolbarColorMode>(
            value: cfg.readerToolbarMode,
            items: [
              DropdownMenuItem(
                value: ReaderToolbarColorMode.follow,
                child: Text('Follow app theme'.tl),
              ),
              DropdownMenuItem(
                value: ReaderToolbarColorMode.independent,
                child: Text('Independent'.tl),
              ),
            ],
            onChanged: (v) {
              if (v != null) _saveTheme(cfg.copyWith(readerToolbarMode: v));
            },
          ),
        ),
      ),
      if (cfg.readerToolbarMode == ReaderToolbarColorMode.independent)
        sliver(
          _colorSwatches('Reader toolbar color'.tl, cfg.readerToolbarColor, (
            c,
          ) {
            _saveTheme(cfg.copyWith(readerToolbarColor: c));
          }),
        ),
      sliver(
        ListTile(
          title: Text('Global background'.tl),
          subtitle: Text(cfg.globalBackground.path ?? '-'),
          trailing: Wrap(
            children: [
              TextButton(
                onPressed: () async {
                  final f = await selectFile(
                    ext: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'mp4', 'webm'],
                  );
                  if (f != null) {
                    _saveTheme(
                      cfg.copyWith(
                        globalBackground: cfg.globalBackground.copyWith(
                          path: f.path,
                        ),
                      ),
                    );
                  }
                },
                child: Text('Import'.tl),
              ),
              TextButton(
                onPressed: () => _saveTheme(
                  cfg.copyWith(
                    globalBackground: cfg.globalBackground.copyWith(
                      clearPath: true,
                    ),
                  ),
                ),
                child: Text('Clear'.tl),
              ),
            ],
          ),
        ),
      ),
      sliver(
        ListTile(
          title: Text('Background opacity / blur'.tl),
          subtitle: Column(
            children: [
              Slider(
                value: cfg.globalBackground.opacity,
                onChanged: (v) => _saveTheme(
                  cfg.copyWith(
                    globalBackground: cfg.globalBackground.copyWith(opacity: v),
                  ),
                ),
              ),
              Slider(
                value: cfg.globalBackground.blur,
                max: 30,
                onChanged: (v) => _saveTheme(
                  cfg.copyWith(
                    globalBackground: cfg.globalBackground.copyWith(blur: v),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      sliver(
        ListTile(
          title: Text('Page background'.tl),
          subtitle: Text(cfg.pageBackgrounds[_themePageId]?.path ?? '-'),
          trailing: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              DropdownButton<String>(
                value: _themePageId,
                items: [
                  for (final id in [
                    'home',
                    'favorites',
                    'history',
                    'explore',
                    'settings',
                    'detail',
                  ])
                    DropdownMenuItem(value: id, child: Text(id.tl)),
                ],
                onChanged: (v) => setState(() => _themePageId = v ?? 'home'),
              ),
              TextButton(
                onPressed: () async {
                  final f = await selectFile(
                    ext: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'mp4', 'webm'],
                  );
                  if (f != null) {
                    final next = Map.of(cfg.pageBackgrounds);
                    next[_themePageId] = ThemeBackgroundConfig(path: f.path);
                    _saveTheme(cfg.copyWith(pageBackgrounds: next));
                  }
                },
                child: Text('Import'.tl),
              ),
              TextButton(
                onPressed: () {
                  final next = Map.of(cfg.pageBackgrounds)
                    ..remove(_themePageId);
                  _saveTheme(cfg.copyWith(pageBackgrounds: next));
                },
                child: Text('Clear'.tl),
              ),
            ],
          ),
        ),
      ),
      sliver(
        ListTile(
          title: Text('Loading images'.tl),
          subtitle: Text('${cfg.loadingImagePaths.length}'),
          trailing: Wrap(
            children: [
              TextButton(
                onPressed: () async {
                  final files = await selectMultipleFiles(
                    ext: ['png', 'jpg', 'jpeg', 'webp', 'gif'],
                  );
                  if (files.isNotEmpty) {
                    _saveTheme(
                      cfg.copyWith(
                        loadingImagePaths: [
                          ...cfg.loadingImagePaths,
                          ...files.map((e) => e.path),
                        ],
                      ),
                    );
                  }
                },
                child: Text('Import'.tl),
              ),
              TextButton(
                onPressed: () =>
                    _saveTheme(cfg.copyWith(loadingImagePaths: const [])),
                child: Text('Clear'.tl),
              ),
            ],
          ),
        ),
      ),
      sliver(
        SwitchListTile(
          title: Text('Random loading image'.tl),
          value: cfg.loadingRandom,
          onChanged: (v) => _saveTheme(cfg.copyWith(loadingRandom: v)),
        ),
      ),
      sliver(
        ListTile(
          title: Text('Loading carousel interval (seconds)'.tl),
          subtitle: Slider(
            value: cfg.loadingIntervalMs / 1000,
            min: 0.5,
            max: 10,
            divisions: 19,
            label: (cfg.loadingIntervalMs / 1000).toStringAsFixed(1),
            onChanged: (v) =>
                _saveTheme(cfg.copyWith(loadingIntervalMs: (v * 1000).round())),
          ),
        ),
      ),
      sliver(
        ListTile(
          leading: const CustomSlotIcon(
            slot: 'loading',
            fallback: Icons.hourglass_empty,
            size: 36,
          ),
          title: Text('Loading display'.tl),
          subtitle: Text('Loading icon'.tl),
          trailing: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton(
                onPressed: _importLoadingIcon,
                child: Text('Import'.tl),
              ),
              DropdownButton<LoadingDisplayMode>(
                value: cfg.loadingDisplayMode,
                items: [
                  DropdownMenuItem(
                    value: LoadingDisplayMode.image,
                    child: Text('Loading image background'.tl),
                  ),
                  DropdownMenuItem(
                    value: LoadingDisplayMode.icon,
                    child: Text('Loading icon only'.tl),
                  ),
                  DropdownMenuItem(
                    value: LoadingDisplayMode.imageWithIcon,
                    child: Text('Image + loading icon'.tl),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) {
                    _saveTheme(cfg.copyWith(loadingDisplayMode: v));
                  }
                },
              ),
            ],
          ),
        ),
      ),
      sliver(
        ListTile(
          title: Text('Loading icon animation'.tl),
          trailing: DropdownButton<LoadingIconAnimation>(
            value: cfg.loadingIconAnimation,
            items: [
              DropdownMenuItem(
                value: LoadingIconAnimation.none,
                child: Text('None'.tl),
              ),
              DropdownMenuItem(
                value: LoadingIconAnimation.spin,
                child: Text('Spin'.tl),
              ),
              DropdownMenuItem(
                value: LoadingIconAnimation.pulse,
                child: Text('Pulse'.tl),
              ),
              DropdownMenuItem(
                value: LoadingIconAnimation.bounce,
                child: Text('Bounce'.tl),
              ),
            ],
            onChanged: (v) {
              if (v != null) {
                _saveTheme(cfg.copyWith(loadingIconAnimation: v));
              }
            },
          ),
        ),
      ),
      sliver(
        ListTile(
          title: Text('Loading icon size'.tl),
          subtitle: Slider(
            value: cfg.loadingIconSize,
            min: 24,
            max: 160,
            divisions: 34,
            label: cfg.loadingIconSize.round().toString(),
            onChanged: (v) => _saveTheme(cfg.copyWith(loadingIconSize: v)),
          ),
        ),
      ),
      // ---- Theme Studio / Library ----
      sliver(ListTile(title: Text('Theme Studio'.tl))),
      sliver(
        ListTile(
          title: Text('Save current theme'.tl),
          subtitle: Text('${cfg.savedThemes.length}'),
          trailing: TextButton(
            onPressed: () => _saveTheme(
              cfg.saveCurrentAs(
                '${cfg.preset.labelKey} ${cfg.savedThemes.length + 1}',
              ),
            ),
            child: Text('Save'.tl),
          ),
        ),
      ),
      for (final t in cfg.savedThemes)
        sliver(
          ListTile(
            title: Text(t.name),
            trailing: Wrap(
              children: [
                TextButton(
                  onPressed: () {
                    final applied = cfg.applySavedTheme(t.name);
                    if (applied != null) _saveTheme(applied);
                  },
                  child: Text('Apply'.tl),
                ),
                TextButton(
                  onPressed: () => _saveTheme(cfg.deleteSavedTheme(t.name)),
                  child: Text('Delete'.tl),
                ),
              ],
            ),
          ),
        ),
      sliver(
        ListTile(
          title: Text('Theme package (clipboard JSON)'.tl),
          trailing: Wrap(
            children: [
              TextButton(
                onPressed: () {
                  final icons = loadCustomIconsConfig();
                  Clipboard.setData(
                    ClipboardData(
                      text: jsonEncode(
                        cfg.exportPackage(
                          'My Theme',
                          // Carry currently applied icons even when
                          // no scheme is active; embed small files,
                          // never leak local paths.
                          iconScheme: portableIconSchemePackage(
                            icons.exportCurrentScheme(),
                            icons,
                          ),
                        ),
                      ),
                    ),
                  );
                },
                child: Text('Export'.tl),
              ),
              TextButton(
                onPressed: () async {
                  final data = await Clipboard.getData('text/plain');
                  final text = data?.text ?? '';
                  if (text.length > 4 * 1024 * 1024) return;
                  try {
                    final imported = ThemeSystemConfig.importPackage(
                      jsonDecode(text),
                    );
                    if (imported != null) {
                      final iconScheme = ThemeSystemConfig.extractIconScheme(
                        jsonDecode(text),
                      );
                      if (iconScheme != null) {
                        final icons = loadCustomIconsConfig().importScheme(
                          await materializeIconSchemePackage(iconScheme),
                        );
                        if (icons != null) {
                          final name = (iconScheme['scheme'] as Map?)?['name'];
                          saveCustomIconsConfig(
                            name is String
                                ? (icons.applyScheme(name) ?? icons)
                                : icons,
                          );
                        }
                      }
                      _saveTheme(
                        imported.copyWith(
                          savedThemes: cfg.savedThemes,
                          comicAppearances: cfg.comicAppearances,
                        ),
                      );
                    }
                  } catch (_) {}
                },
                child: Text('Import'.tl),
              ),
            ],
          ),
        ),
      ),
      sliver(
        ListTile(
          title: Text('Wallpaper layers'.tl),
          subtitle: Text('${cfg.extraBackgroundPaths.length}'),
          trailing: Wrap(
            children: [
              TextButton(
                onPressed: () async {
                  final files = await selectMultipleFiles(
                    ext: ['png', 'jpg', 'jpeg', 'webp', 'gif'],
                  );
                  if (files.isNotEmpty) {
                    _saveTheme(
                      cfg.copyWith(
                        extraBackgroundPaths: [
                          ...cfg.extraBackgroundPaths,
                          ...files.map((e) => e.path),
                        ],
                      ),
                    );
                  }
                },
                child: Text('Import'.tl),
              ),
              TextButton(
                onPressed: () =>
                    _saveTheme(cfg.copyWith(extraBackgroundPaths: const [])),
                child: Text('Clear'.tl),
              ),
            ],
          ),
        ),
      ),
      sliver(
        SwitchListTile(
          title: Text('Gradient overlay'.tl),
          value: cfg.gradientOverlay,
          onChanged: (v) => _saveTheme(cfg.copyWith(gradientOverlay: v)),
        ),
      ),
      sliver(
        ListTile(
          title: Text('Custom font'.tl),
          subtitle: Text(cfg.customFontPath ?? '-'),
          trailing: Wrap(
            children: [
              TextButton(
                onPressed: () async {
                  final f = await selectFile(ext: ['ttf', 'otf']);
                  if (f != null) {
                    _saveTheme(cfg.copyWith(customFontPath: f.path));
                    await ensureThemeFontLoaded();
                    App.forceRebuild();
                  }
                },
                child: Text('Import'.tl),
              ),
              TextButton(
                onPressed: () => _saveTheme(cfg.copyWith(customFontPath: null)),
                child: Text('Clear'.tl),
              ),
            ],
          ),
        ),
      ),
      sliver(
        SwitchListTile(
          title: Text('Daily scheduled theme'.tl),
          subtitle: Text(
            '${cfg.scheduleStartHour}:00-${cfg.scheduleEndHour}:00 '
            '${cfg.schedulePreset.labelKey.tl}',
          ),
          value: cfg.scheduleEnabled,
          onChanged: (v) => _saveTheme(cfg.copyWith(scheduleEnabled: v)),
        ),
      ),
      sliver(
        ListTile(
          title: Text('Scheduled preset'.tl),
          trailing: DropdownButton<ThemePreset>(
            value: cfg.schedulePreset,
            items: [
              for (final p in ThemePreset.values)
                DropdownMenuItem(value: p, child: Text(p.labelKey.tl)),
            ],
            onChanged: (v) {
              if (v != null) _saveTheme(cfg.copyWith(schedulePreset: v));
            },
          ),
        ),
      ),
    ];
  }

  // ---- Custom icons (PNG / emoji / Material) + schemes ----

  void _saveIcons(CustomIconsConfig cfg) {
    saveCustomIconsConfig(cfg);
    App.forceRebuild();
    setState(() {});
  }

  Future<String?> _promptText(String title, {String initial = ''}) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel'.tl),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text('OK'.tl),
          ),
        ],
      ),
    );
    controller.dispose();
    return (result == null || result.isEmpty) ? null : result;
  }

  Future<void> _pickMaterialIcon(String slot) async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Material icon'.tl),
        content: SizedBox(
          width: 420,
          height: 420,
          child: GridView.count(
            crossAxisCount: 6,
            children: [
              for (final e in materialIconCatalog.entries)
                IconButton(
                  tooltip: e.key,
                  icon: Icon(e.value),
                  onPressed: () => Navigator.pop(context, e.key),
                ),
            ],
          ),
        ),
      ),
    );
    if (name != null) {
      _saveIcons(
        loadCustomIconsConfig().withSlot(
          slot,
          CustomIconSpec(kind: CustomIconKind.material, value: name),
        ),
      );
    }
  }

  Future<void> _pickEmojiIcon(String slot) async {
    const presets = [
      '🏠',
      '⭐',
      '❤️',
      '🔖',
      '🕘',
      '🧭',
      '🗂️',
      '🔍',
      '⚙️',
      '🧩',
      '📚',
      '🌸',
      '🐱',
      '🚀',
      '🎨',
      '🎵',
      '🎮',
      '🍀',
      '🔥',
      '🌙',
    ];
    final emoji = await showDialog<String>(
      context: context,
      builder: (context) {
        final controller = TextEditingController();
        return AlertDialog(
          title: Text('Emoji icon'.tl),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 4,
                  children: [
                    for (final e in presets)
                      IconButton(
                        icon: Text(e, style: const TextStyle(fontSize: 22)),
                        onPressed: () => Navigator.pop(context, e),
                      ),
                  ],
                ),
                TextField(
                  controller: controller,
                  decoration: InputDecoration(hintText: 'Emoji'.tl),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text('Cancel'.tl),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: Text('OK'.tl),
            ),
          ],
        );
      },
    );
    if (emoji != null && emoji.isNotEmpty) {
      _saveIcons(
        loadCustomIconsConfig().withSlot(
          slot,
          CustomIconSpec(kind: CustomIconKind.emoji, value: emoji),
        ),
      );
    }
  }

  List<Widget> _customIconSlivers() {
    final cfg = loadCustomIconsConfig();
    Widget sliver(Widget w) => SliverToBoxAdapter(child: w);
    const fallbacks = <String, IconData>{
      'nav_home': Icons.home_outlined,
      'nav_favorites': Icons.local_activity_outlined,
      'nav_records': Icons.timeline_outlined,
      'nav_explore': Icons.explore_outlined,
      'nav_categories': Icons.category_outlined,
      'nav_search': Icons.search,
      'nav_settings': Icons.settings,
      'overview': Icons.grid_view_rounded,
      'overview_close': Icons.close,
      'overview_create_group': Icons.create_new_folder_outlined,
      'overview_source': Icons.source_outlined,
      'overview_history': Icons.history_rounded,
      'overview_bookmarks': Icons.bookmark_outline_rounded,
      'reader_comment': Icons.comment,
      'reader_settings': Icons.settings,
      'reader_fullscreen': Icons.fullscreen,
      'menu_more': Icons.more_horiz,
      'gesture_up': Icons.keyboard_arrow_up,
      'gesture_down': Icons.keyboard_arrow_down,
      'gesture_read': Icons.auto_stories,
      'gesture_panel': Icons.view_column_outlined,
      'gesture_prev_tab': Icons.skip_previous,
      'gesture_next_tab': Icons.skip_next,
      'gesture_docked_up': Icons.keyboard_arrow_up,
      'gesture_docked_down': Icons.keyboard_arrow_down,
      'gesture_docked_read': Icons.auto_stories,
      'gesture_docked_panel': Icons.view_column_outlined,
      'gesture_docked_prev_tab': Icons.skip_previous,
      'gesture_docked_next_tab': Icons.skip_next,
      'gesture_floating_up': Icons.keyboard_arrow_up,
      'gesture_floating_down': Icons.keyboard_arrow_down,
      'gesture_floating_read': Icons.auto_stories,
      'gesture_floating_panel': Icons.view_column_outlined,
      'gesture_floating_prev_tab': Icons.skip_previous,
      'gesture_floating_next_tab': Icons.skip_next,
      'desktop_default': Icons.desktop_windows_outlined,
      'desktop_add': Icons.add,
      'desktop_overview': Icons.grid_view_rounded,
    };
    return [
      sliver(
        ListTile(
          title: Text('Custom icons'.tl),
          subtitle: Text(
            'Import PNG, use emoji or Material icons for navigation and buttons'
                .tl,
          ),
        ),
      ),
      // Style
      sliver(
        ListTile(
          title: Text('Icon size'.tl),
          subtitle: Slider(
            value: cfg.style.sizeScale,
            min: 0.6,
            max: 1.8,
            onChanged: (v) => _saveIcons(
              cfg.copyWith(style: cfg.style.copyWith(sizeScale: v)),
            ),
          ),
        ),
      ),
      sliver(
        ListTile(
          title: Text('Icon background shape'.tl),
          trailing: DropdownButton<CustomIconShape>(
            value: cfg.style.shape,
            items: [
              for (final s in CustomIconShape.values)
                DropdownMenuItem(value: s, child: Text(s.name.tl)),
            ],
            onChanged: (v) {
              if (v != null) {
                _saveIcons(cfg.copyWith(style: cfg.style.copyWith(shape: v)));
              }
            },
          ),
        ),
      ),
      if (cfg.style.shape != CustomIconShape.none)
        sliver(
          ListTile(
            title: Text('Icon background opacity'.tl),
            subtitle: Slider(
              value: cfg.style.backgroundOpacity,
              onChanged: (v) => _saveIcons(
                cfg.copyWith(style: cfg.style.copyWith(backgroundOpacity: v)),
              ),
            ),
          ),
        ),
      sliver(
        ListTile(
          title: Text('Active icon size'.tl),
          subtitle: Slider(
            value: cfg.style.activeSizeScale ?? cfg.style.sizeScale,
            min: 0.6,
            max: 1.8,
            onChanged: (v) => _saveIcons(
              cfg.copyWith(style: cfg.style.copyWith(activeSizeScale: v)),
            ),
          ),
        ),
      ),
      sliver(
        ListTile(
          title: Text('Hover background opacity'.tl),
          subtitle: Slider(
            value:
                cfg.style.hoverBackgroundOpacity ?? cfg.style.backgroundOpacity,
            onChanged: (v) => _saveIcons(
              cfg.copyWith(
                style: cfg.style.copyWith(
                  hoverBackgroundOpacity: v,
                  shape: cfg.style.shape == CustomIconShape.none
                      ? CustomIconShape.rounded
                      : cfg.style.shape,
                ),
              ),
            ),
          ),
        ),
      ),
      sliver(
        SwitchListTile(
          title: Text('Tint image icons'.tl),
          value: cfg.style.tintImage,
          onChanged: (v) =>
              _saveIcons(cfg.copyWith(style: cfg.style.copyWith(tintImage: v))),
        ),
      ),
      // Slots
      for (final slot in [
        ...customIconSlots.entries,
        for (final d in DesktopManager.instance.desktops)
          MapEntry(desktopIconSlot(d.desktopId), d.name),
      ])
        sliver(
          ListTile(
            leading: CustomSlotIcon(
              slot: slot.key,
              fallback: fallbacks[slot.key] ?? Icons.help_outline,
              config: cfg,
            ),
            title: Text(slot.value.tl),
            subtitle: Text(
              cfg.specFor(slot.key) == null
                  ? 'Default'.tl
                  : '${cfg.specFor(slot.key)!.kind.name}: '
                        '${cfg.specFor(slot.key)!.value}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Wrap(
              children: [
                TextButton(
                  onPressed: () async {
                    final f = await selectFile(
                      ext: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'svg'],
                    );
                    if (f != null) {
                      final isSvg = f.path.toLowerCase().endsWith('.svg');
                      final valid = isSvg
                          ? await isSafeSvgFile(f.path)
                          : await isValidIconImageFile(f.path);
                      if (!valid) return;
                      final stored = await importCustomIconImage(f.path);
                      _saveIcons(
                        loadCustomIconsConfig().withSlot(
                          slot.key,
                          CustomIconSpec(
                            kind: isSvg
                                ? CustomIconKind.svg
                                : CustomIconKind.image,
                            value: stored,
                          ),
                        ),
                      );
                      if (slot.key == 'loading') {
                        final themeCfg = loadThemeSystemConfig();
                        if (themeCfg.loadingDisplayMode ==
                            LoadingDisplayMode.image) {
                          _saveTheme(
                            themeCfg.copyWith(
                              loadingDisplayMode:
                                  themeCfg.loadingImagePaths.isEmpty
                                  ? LoadingDisplayMode.icon
                                  : LoadingDisplayMode.imageWithIcon,
                            ),
                          );
                        }
                      }
                    }
                  },
                  child: Text('Import'.tl),
                ),
                TextButton(
                  onPressed: () => _pickEmojiIcon(slot.key),
                  child: Text('Emoji'.tl),
                ),
                TextButton(
                  onPressed: () => _pickMaterialIcon(slot.key),
                  child: Text('Material'.tl),
                ),
                if (cfg.specFor(slot.key) != null)
                  TextButton(
                    onPressed: () => _saveIcons(cfg.withSlot(slot.key, null)),
                    child: Text('Clear'.tl),
                  ),
              ],
            ),
          ),
        ),
      // Schemes
      sliver(
        ListTile(
          title: Text('Icon schemes'.tl),
          subtitle: Text(cfg.activeScheme ?? '-'),
          trailing: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              DropdownButton<IconSchemeScope>(
                value: _iconSchemeScope,
                items: [
                  for (final s in IconSchemeScope.values)
                    DropdownMenuItem(value: s, child: Text(s.name.tl)),
                ],
                onChanged: (v) =>
                    setState(() => _iconSchemeScope = v ?? IconSchemeScope.all),
              ),
              TextButton(
                onPressed: () async {
                  final name = await _promptText(
                    'Save icon scheme'.tl,
                    initial: 'Scheme ${cfg.schemes.length + 1}',
                  );
                  if (name != null) {
                    _saveIcons(
                      loadCustomIconsConfig().saveSchemeAs(
                        name,
                        scope: _iconSchemeScope,
                      ),
                    );
                  }
                },
                child: Text('Save'.tl),
              ),
              TextButton(
                onPressed: () async {
                  final data = await Clipboard.getData('text/plain');
                  final text = data?.text ?? '';
                  if (text.length > 4 * 1024 * 1024) return;
                  try {
                    final decoded = jsonDecode(text);
                    final imported = loadCustomIconsConfig().importScheme(
                      decoded is Map
                          ? await materializeIconSchemePackage(
                              decoded.cast<String, dynamic>(),
                            )
                          : decoded,
                    );
                    if (imported != null) _saveIcons(imported);
                  } catch (_) {}
                },
                child: Text('Import'.tl),
              ),
              TextButton(
                onPressed: () => _saveIcons(cfg.resetAll()),
                child: Text('Reset'.tl),
              ),
            ],
          ),
        ),
      ),
      sliver(
        ListTile(
          title: Text(CustomIconsConfig.classicSchemeName),
          subtitle: Text('Default'.tl),
          trailing: TextButton(
            onPressed: () {
              final applied = cfg.applyScheme(
                CustomIconsConfig.classicSchemeName,
              );
              if (applied != null) _saveIcons(applied);
            },
            child: Text('Apply'.tl),
          ),
        ),
      ),
      for (final scheme in cfg.schemes)
        sliver(
          ListTile(
            title: Text(scheme.name),
            subtitle: Text('${scheme.scope.name} · ${scheme.icons.length}'),
            trailing: Wrap(
              children: [
                TextButton(
                  onPressed: () {
                    final applied = cfg.applyScheme(scheme.name);
                    if (applied != null) _saveIcons(applied);
                  },
                  child: Text('Apply'.tl),
                ),
                TextButton(
                  onPressed: () => _saveIcons(cfg.duplicateScheme(scheme.name)),
                  child: Text('Copy'.tl),
                ),
                TextButton(
                  onPressed: () {
                    final pkg = cfg.exportScheme(scheme.name);
                    if (pkg != null) {
                      Clipboard.setData(
                        ClipboardData(
                          text: jsonEncode(portableIconSchemePackage(pkg, cfg)),
                        ),
                      );
                    }
                  },
                  child: Text('Export'.tl),
                ),
                TextButton(
                  onPressed: () => _saveIcons(cfg.deleteScheme(scheme.name)),
                  child: Text('Delete'.tl),
                ),
              ],
            ),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    appdata.settings['enableComicDetailsArtBackground'] ??= true;
    appdata.settings['tabletDualPaneEnabled'] ??= false;
    appdata.settings['launcherHomeEnabled'] ??= false;
    appdata.settings['navPosition'] ??= 'original';
    appdata.settings['navBehavior'] ??= 'auto';
    appdata.settings['edgeSwipeEnabled'] ??= false;
    appdata.settings['edgeSwipeWidth'] ??= 24.0;
    final leftRatio = ((appdata.settings['tabletDualPaneRatio'] ?? 0.42) as num)
        .toDouble()
        .clamp(0.05, 0.95);
    final detailRatio = (1.0 - leftRatio).clamp(0.05, 0.95);
    final navBehavior = appdata.settings['navBehavior'] as String;
    final launcherConfig = _getLauncherConfig();

    return SmoothCustomScrollView(
      slivers: [
        SliverAppbar(
          title: Text(
            (widget.section == 'homeNav'
                    ? 'Home & Navigation'
                    : widget.section == 'iconStudio'
                    ? 'Icon Studio'
                    : 'Appearance & Theme')
                .tl,
          ),
        ),
        if (_showIconStudio || widget.section == 'iconStudio') ...[
          SliverToBoxAdapter(
            child: SettingsBreadcrumb(
              parts: ['Appearance & Theme'.tl, 'Icon Studio'.tl],
              onBack: () => setState(() => _showIconStudio = false),
            ),
          ),
          ..._customIconSlivers(),
        ] else ...[
          if (widget.section == null || widget.section == 'homeNav') ...[
            SettingsGroupHeading(title: 'Home & Navigation'.tl).toSliver(),
            SettingsGroupHeading(
              title: 'Panes & Tab Bar'.tl,
              subtitle: 'Dual panes, tab bar position and tab overview'.tl,
            ).toSliver(),
            _SwitchSetting(
              title: "Enable tab system".tl,
              settingKey: "tabsEnabled",
              onChanged: () {
                App.forceRebuild();
              },
            ).toSliver(),
            if (appdata.settings['tabsEnabled'] == true) ...[
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("Tablet tab display scope".tl),
                  subtitle: Text(switch (appdata.settings['tabletTabMode']) {
                    'bothPanes' => "Both panes".tl,
                    _ => "List pane only".tl,
                  }),
                  trailing: DropdownButton<String>(
                    value:
                        (appdata.settings['tabletTabMode'] ?? 'listPaneOnly')
                            as String,
                    items: [
                      DropdownMenuItem(
                        value: 'listPaneOnly',
                        child: Text('List pane only'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'bothPanes',
                        child: Text('Both panes'.tl),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      appdata.settings['tabletTabMode'] = value;
                      appdata.saveData();
                      setState(() {});
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("List result open mode".tl),
                  subtitle: Text(
                    switch (appdata.settings['listResultOpenMode']) {
                      'currentTab' => "Current Tab".tl,
                      _ => "New Tab".tl,
                    },
                  ),
                  trailing: DropdownButton<String>(
                    value:
                        (appdata.settings['listResultOpenMode'] ?? 'newTab')
                            as String,
                    items: [
                      DropdownMenuItem(
                        value: 'newTab',
                        child: Text('New Tab'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'currentTab',
                        child: Text('Current Tab'.tl),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      appdata.settings['listResultOpenMode'] = value;
                      appdata.saveData();
                      setState(() {});
                    },
                  ),
                ),
              ),
              if (appdata.settings['tabsEnabled'] == true)
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Comic details open mode".tl),
                    subtitle: Text(
                      switch (appdata.settings['comicDetailOpenMode']) {
                        'newTab' => "New Tab".tl,
                        _ => "Current Tab".tl,
                      },
                    ),
                    trailing: DropdownButton<String>(
                      value:
                          (appdata.settings['comicDetailOpenMode'] ??
                                  'currentTab')
                              as String,
                      items: [
                        DropdownMenuItem(
                          value: 'currentTab',
                          child: Text('Current Tab'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'newTab',
                          child: Text('New Tab'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        appdata.settings['comicDetailOpenMode'] = value;
                        appdata.saveData();
                        setState(() {});
                      },
                    ),
                  ),
                ),
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("Reader tab bar mode".tl),
                  subtitle: Text(switch (appdata.settings['readerTabBarMode']) {
                    'alwaysShow' => "Always Show".tl,
                    'hidden' => "Hidden".tl,
                    _ => "Auto Hide".tl,
                  }),
                  trailing: DropdownButton<String>(
                    value:
                        (appdata.settings['readerTabBarMode'] ?? 'autoHide')
                            as String,
                    items: [
                      DropdownMenuItem(
                        value: 'autoHide',
                        child: Text('Auto Hide'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'alwaysShow',
                        child: Text('Always Show'.tl),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      appdata.settings['readerTabBarMode'] = value;
                      appdata.saveData();
                      setState(() {});
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("Tab bar position".tl),
                  subtitle: Text(switch (appdata.settings['tabBarPosition']) {
                    'bottom' => "Bottom".tl,
                    'left' => "Left".tl,
                    'right' => "Right".tl,
                    _ => "Top".tl,
                  }),
                  trailing: DropdownButton<String>(
                    value: switch (appdata.settings['tabBarPosition']) {
                      'bottom' ||
                      'left' ||
                      'right' => appdata.settings['tabBarPosition'] as String,
                      _ => 'top',
                    },
                    items: [
                      DropdownMenuItem(value: 'top', child: Text('Top'.tl)),
                      DropdownMenuItem(
                        value: 'bottom',
                        child: Text('Bottom'.tl),
                      ),
                      DropdownMenuItem(value: 'left', child: Text('Left'.tl)),
                      DropdownMenuItem(value: 'right', child: Text('Right'.tl)),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      appdata.settings['tabBarPosition'] = value;
                      appdata.saveData(false);
                      App.forceRebuild();
                      setState(() {});
                    },
                  ),
                ),
              ),
              for (final (key, title) in [
                ('tabBarPositionLeft', 'First pane tab bar position'),
                ('tabBarPositionRight', 'Second pane tab bar position'),
              ])
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text(title.tl),
                    subtitle: Text(switch (appdata.settings[key]) {
                      'top' => 'Top'.tl,
                      'bottom' => 'Bottom'.tl,
                      'left' => 'Left'.tl,
                      'right' => 'Right'.tl,
                      _ => 'Follow global'.tl,
                    }),
                    trailing: DropdownButton<String>(
                      value: switch (appdata.settings[key]) {
                        'top' ||
                        'bottom' ||
                        'left' ||
                        'right' => appdata.settings[key] as String,
                        _ => 'follow',
                      },
                      items: [
                        DropdownMenuItem(
                          value: 'follow',
                          child: Text('Follow global'.tl),
                        ),
                        DropdownMenuItem(value: 'top', child: Text('Top'.tl)),
                        DropdownMenuItem(
                          value: 'bottom',
                          child: Text('Bottom'.tl),
                        ),
                        DropdownMenuItem(value: 'left', child: Text('Left'.tl)),
                        DropdownMenuItem(
                          value: 'right',
                          child: Text('Right'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        appdata.settings[key] = value;
                        appdata.saveData(false);
                        App.forceRebuild();
                        setState(() {});
                      },
                    ),
                  ),
                ),
              _SwitchSetting(
                title: "Restore previous workspace on launch".tl,
                settingKey: "tabRestoreSessionOnLaunch",
                onChanged: () => setState(() {}),
              ).toSliver(),
              _SwitchSetting(
                title: "Show page content preview".tl,
                subtitle:
                    "Display real page or comic cover previews in overview cards"
                        .tl,
                settingKey: "tabPreviewEnabled",
                onChanged: () => setState(() {}),
              ).toSliver(),
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("Tab overview card size".tl),
                  subtitle: Text(switch (appdata.settings['tabCardSize']) {
                    'compact' => "Compact".tl,
                    'large' => "Large".tl,
                    _ => "Adaptive".tl,
                  }),
                  trailing: DropdownButton<String>(
                    value:
                        (appdata.settings['tabCardSize'] ?? 'adaptive')
                            as String,
                    items: [
                      DropdownMenuItem(
                        value: 'compact',
                        child: Text('Compact'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'adaptive',
                        child: Text('Adaptive'.tl),
                      ),
                      DropdownMenuItem(value: 'large', child: Text('Large'.tl)),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      appdata.settings['tabCardSize'] = value;
                      appdata.saveData();
                      setState(() {});
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("Tab drag reorder mode".tl),
                  subtitle: Text(switch (appdata.settings['tabReorderMode']) {
                    'swapping' => "Swapping".tl,
                    _ => "Insertion".tl,
                  }),
                  trailing: DropdownButton<String>(
                    value:
                        (appdata.settings['tabReorderMode'] ?? 'insertion')
                            as String,
                    items: [
                      DropdownMenuItem(
                        value: 'insertion',
                        child: Text('Insertion'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'swapping',
                        child: Text('Swapping'.tl),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      appdata.settings['tabReorderMode'] = value;
                      appdata.saveData();
                      setState(() {});
                    },
                  ),
                ),
              ),
              _SwitchSetting(
                title: "Swipe left to close tab".tl,
                subtitle: "Fast swipe left on overview card to dismiss tab".tl,
                settingKey: "tabSwipeDismissEnabled",
                onChanged: () => setState(() {}),
              ).toSliver(),
              _SwitchSetting(
                title: "Enable tab history".tl,
                subtitle:
                    "Record recently visited tabs when tab mode is enabled".tl,
                settingKey: "tabHistoryEnabled",
                onChanged: () => setState(() {}),
              ).toSliver(),
              if ((appdata.settings['tabHistoryEnabled'] ?? true) == true) ...[
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Tab history max records".tl),
                    subtitle: Text(
                      "${appdata.settings['tabHistoryMaxCount'] ?? 100}",
                    ),
                    trailing: DropdownButton<int>(
                      value:
                          ((appdata.settings['tabHistoryMaxCount'] ?? 100)
                                  as num)
                              .toInt(),
                      items: const [
                        DropdownMenuItem(value: 50, child: Text('50')),
                        DropdownMenuItem(value: 100, child: Text('100')),
                        DropdownMenuItem(value: 200, child: Text('200')),
                        DropdownMenuItem(value: 500, child: Text('500')),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        appdata.settings['tabHistoryMaxCount'] = value;
                        appdata.saveData();
                        setState(() {});
                      },
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SwitchListTile(
                    key: const ValueKey('settings_tab_idle_enabled'),
                    title: Text('Enable idle tabs'.tl),
                    value: appdata.settings.tabIdleEnabled,
                    onChanged: (v) {
                      appdata.settings['tabIdleEnabled'] = v;
                      appdata.saveData();
                      setState(() {});
                    },
                  ),
                ),
                SliverToBoxAdapter(
                  child: TabIdleThresholdSettingTile(
                    enabled: appdata.settings.tabIdleEnabled,
                  ),
                ),
                if (appdata.settings.tabIdleEnabled) ...[
                  SliverToBoxAdapter(
                    child: SwitchListTile(
                      key: const ValueKey('settings_tab_bar_hide_idle'),
                      title: Text('Hide idle tabs in tab bar'.tl),
                      value: appdata.settings.tabBarHideIdleTabs,
                      onChanged: (v) {
                        appdata.settings['tabBarHideIdleTabs'] = v;
                        appdata.saveData();
                        setState(() {});
                      },
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: SwitchListTile(
                      key: const ValueKey(
                        'settings_tab_idle_apply_auto_groups',
                      ),
                      title: Text('Apply idle rules to auto source groups'.tl),
                      value: appdata.settings.tabIdleApplyToAutoGroups,
                      onChanged: (v) {
                        appdata.settings['tabIdleApplyToAutoGroups'] = v;
                        appdata.saveData();
                        setState(() {});
                      },
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: SwitchListTile(
                      key: const ValueKey(
                        'settings_tab_idle_apply_custom_groups',
                      ),
                      title: Text('Apply idle rules to custom groups'.tl),
                      value: appdata.settings.tabIdleApplyToCustomGroups,
                      onChanged: (v) {
                        appdata.settings['tabIdleApplyToCustomGroups'] = v;
                        appdata.saveData();
                        setState(() {});
                      },
                    ),
                  ),
                ],
                _SwitchSetting(
                  title: "Record reader progress in tab history".tl,
                  subtitle: "Save chapter and page number for reader tabs".tl,
                  settingKey: "tabHistoryRecordReader",
                  onChanged: () => setState(() {}),
                ).toSliver(),
              ],
            ],
            SettingsGroupHeading(title: 'Pane layout'.tl).toSliver(),
            SliverToBoxAdapter(
              child: ListTile(
                title: Text("Dual pane layout".tl),
                subtitle: Text(switch (appdata.settings['dualPaneLayoutMode']) {
                  'horizontal' => "Left-right panes".tl,
                  'vertical' => "Top-bottom panes".tl,
                  'auto' => "Auto".tl,
                  _ =>
                    appdata.settings['tabletDualPaneEnabled'] == true
                        ? "Left-right panes".tl
                        : "Original".tl,
                }),
                trailing: DropdownButton<String>(
                  value: switch (appdata.settings['dualPaneLayoutMode']
                      ?.toString()) {
                    'horizontal' => 'horizontal',
                    'vertical' => 'vertical',
                    'auto' => 'auto',
                    'original' => 'original',
                    _ =>
                      appdata.settings['tabletDualPaneEnabled'] == true
                          ? 'horizontal'
                          : 'original',
                  },
                  items: [
                    DropdownMenuItem(
                      value: 'original',
                      child: Text('Original'.tl),
                    ),
                    DropdownMenuItem(
                      value: 'horizontal',
                      child: Text('Left-right panes'.tl),
                    ),
                    DropdownMenuItem(
                      value: 'vertical',
                      child: Text('Top-bottom panes'.tl),
                    ),
                    DropdownMenuItem(value: 'auto', child: Text('Auto'.tl)),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    appdata.settings['dualPaneLayoutMode'] = value;
                    appdata.settings['tabletDualPaneEnabled'] =
                        value != 'original';
                    appdata.saveData(false);
                    App.forceRebuild();
                    setState(() {});
                  },
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: ListTile(
                title: Text("Smart top-bottom pane layout".tl),
                subtitle: Text(
                  "Wide-short panes arrange detail and home sections horizontally"
                      .tl,
                ),
                trailing: DropdownButton<String>(
                  value: switch (appdata.settings['smartDualPaneLayout']
                      ?.toString()) {
                    'off' || 'false' => 'off',
                    'force' => 'force',
                    _ => 'auto',
                  },
                  items: [
                    DropdownMenuItem(value: 'auto', child: Text('Auto'.tl)),
                    DropdownMenuItem(value: 'off', child: Text('Off'.tl)),
                    DropdownMenuItem(
                      value: 'force',
                      child: Text('Force on'.tl),
                    ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    appdata.settings['smartDualPaneLayout'] = value;
                    appdata.saveData(false);
                    App.forceRebuild();
                    setState(() {});
                  },
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: ListTile(
                title: Text("Smart left-right detail split".tl),
                subtitle: Text(
                  "Extremely wide detail panes in left-right layout split into two columns"
                      .tl,
                ),
                trailing: DropdownButton<String>(
                  value: switch (appdata.settings['smartLeftRightDetailLayout']
                      ?.toString()) {
                    'off' || 'false' => 'off',
                    'force' => 'force',
                    _ => 'auto',
                  },
                  items: [
                    DropdownMenuItem(value: 'auto', child: Text('Auto'.tl)),
                    DropdownMenuItem(value: 'off', child: Text('Off'.tl)),
                    DropdownMenuItem(value: 'force', child: Text('On'.tl)),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    appdata.settings['smartLeftRightDetailLayout'] = value;
                    appdata.saveData(false);
                    App.forceRebuild();
                    setState(() {});
                  },
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: SwitchListTile(
                title: Text("Interaction buttons above chapters".tl),
                subtitle: Text(
                  "In smart detail split, move continue/download/favorite/comment/share above the chapter list"
                      .tl,
                ),
                value:
                    appdata.settings['smartDetailActionsAboveChapters'] !=
                    false,
                onChanged: (value) {
                  appdata.settings['smartDetailActionsAboveChapters'] = value;
                  appdata.saveData(false);
                  App.forceRebuild();
                  setState(() {});
                },
              ),
            ),
            SliverToBoxAdapter(
              child: ListTile(
                title: Text("Detail pane position".tl),
                subtitle: Text(
                  appdata.settings['dualPaneDetailFirst'] == true
                      ? "First pane (left/top)".tl
                      : "Second pane (right/bottom)".tl,
                ),
                trailing: DropdownButton<String>(
                  value: appdata.settings['dualPaneDetailFirst'] == true
                      ? 'first'
                      : 'second',
                  items: [
                    DropdownMenuItem(
                      value: 'second',
                      child: Text('Second pane (right/bottom)'.tl),
                    ),
                    DropdownMenuItem(
                      value: 'first',
                      child: Text('First pane (left/top)'.tl),
                    ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    appdata.settings['dualPaneDetailFirst'] = value == 'first';
                    appdata.settings['tabletDefaultDetailSide'] =
                        value == 'first' ? 'left' : 'right';
                    appdata.saveData(false);
                    App.forceRebuild();
                    setState(() {});
                  },
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: ListTile(
                title: Text("Open detail in".tl),
                subtitle: Text(
                  appdata.settings['dualPaneDetailTarget'] == 'opposite'
                      ? "Opposite pane".tl
                      : "Detail pane".tl,
                ),
                trailing: DropdownButton<String>(
                  value: appdata.settings['dualPaneDetailTarget'] == 'opposite'
                      ? 'opposite'
                      : 'fixed',
                  items: [
                    DropdownMenuItem(
                      value: 'fixed',
                      child: Text('Detail pane'.tl),
                    ),
                    DropdownMenuItem(
                      value: 'opposite',
                      child: Text('Opposite pane'.tl),
                    ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    appdata.settings['dualPaneDetailTarget'] = value;
                    appdata.saveData(false);
                    setState(() {});
                  },
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final sliderWidth = (constraints.maxWidth * 0.42).clamp(
                    110.0,
                    140.0,
                  );
                  return ListTile(
                    title: Text("Detail pane width".tl),
                    subtitle: Text("${(detailRatio * 100).round()}%"),
                    trailing: SizedBox(
                      width: sliderWidth,
                      child: Slider(
                        value: detailRatio.clamp(0.05, 0.95),
                        min: 0.05,
                        max: 0.95,
                        divisions: 45,
                        label: "${(detailRatio * 100).round()}%",
                        onChanged: (value) {
                          final newLeftRatio = (1.0 - value).clamp(0.05, 0.95);
                          appdata.settings['tabletDualPaneRatio'] =
                              newLeftRatio;
                          setState(() {});
                        },
                        onChangeEnd: (value) {
                          appdata.saveData(false);
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
            if (App.isMobile)
              _SwitchSetting(
                title: "Fullscreen mode".tl,
                subtitle: "Hide system status bar".tl,
                settingKey: "fullscreenMode",
                onChanged: () {
                  SystemUiController.applyAppMode();
                },
              ).toSliver(),
            SelectSetting(
              title: "Initial Page".tl,
              settingKey: "initialPage",
              optionTranslation: {
                '0': "Home Page".tl,
                '1': "Favorites Page".tl,
                '2': "Explore Page".tl,
                '3': "Categories Page".tl,
              },
            ).toSliver(),
            _SwitchSetting(
              title: "Launcher Home layout preview".tl,
              settingKey: "launcherHomeEnabled",
              onChanged: () {
                App.forceRebuild();
              },
            ).toSliver(),
            if (appdata.settings['launcherHomeEnabled'] == true) ...[
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("Launcher home style".tl),
                  subtitle: Text(switch (launcherConfig.homeStyle) {
                    LauncherHomeStyle.original => "Original Venera Home".tl,
                    LauncherHomeStyle.eInkLauncher => "E-Ink Launcher Home".tl,
                  }),
                  trailing: DropdownButton<String>(
                    value: launcherConfig.homeStyle.toValue(),
                    items: [
                      DropdownMenuItem(
                        value: 'original',
                        child: Text('Original Home'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'eInkLauncher',
                        child: Text('E-Ink Launcher Home'.tl),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      _saveLauncherConfig(
                        launcherConfig.copyWith(
                          homeStyle: LauncherHomeStyle.fromString(value),
                        ),
                      );
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SwitchListTile(
                  title: Text("Show Recent Reading / Hero card".tl),
                  subtitle: Text(
                    "Display top recommendation / continue reading card".tl,
                  ),
                  value: launcherConfig.showHeroCard,
                  onChanged: (value) {
                    _saveLauncherConfig(
                      launcherConfig.copyWith(showHeroCard: value),
                    );
                  },
                ),
              ),
              SliverToBoxAdapter(
                child: SwitchListTile(
                  title: Text("Show Topics shelf".tl),
                  value: launcherConfig.showTopicsShelf,
                  onChanged: (value) {
                    _saveLauncherConfig(
                      launcherConfig.copyWith(showTopicsShelf: value),
                    );
                  },
                ),
              ),
              if (launcherConfig.showTopicsShelf) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "Follow center entry".tl,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final (style, label) in [
                              (LauncherFollowEntryStyle.bar, "Info bar".tl),
                              (
                                LauncherFollowEntryStyle.badge,
                                "Compact badge".tl,
                              ),
                              (LauncherFollowEntryStyle.hidden, "Hidden".tl),
                            ])
                              ChoiceChip(
                                key: ValueKey(
                                  'launcher_follow_entry_style_${style.name}',
                                ),
                                label: Text(label),
                                selected:
                                    launcherConfig.followEntryStyle == style,
                                onSelected: (_) {
                                  _saveLauncherConfig(
                                    launcherConfig.copyWith(
                                      followEntryStyle: style,
                                    ),
                                  );
                                },
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                if (launcherConfig.followEntryStyle !=
                    LauncherFollowEntryStyle.hidden)
                  SliverToBoxAdapter(
                    child: SwitchListTile(
                      key: const ValueKey(
                        'launcher_follow_entry_persistent_switch',
                      ),
                      title: Text("Always show when up to date".tl),
                      value: launcherConfig.followEntryPersistent,
                      onChanged: (value) {
                        _saveLauncherConfig(
                          launcherConfig.copyWith(followEntryPersistent: value),
                        );
                      },
                    ),
                  ),
                if (launcherConfig.followEntryStyle ==
                    LauncherFollowEntryStyle.bar)
                  SliverToBoxAdapter(
                    child: SwitchListTile(
                      key: const ValueKey(
                        'launcher_follow_entry_show_time_switch',
                      ),
                      title: Text("Show last check time".tl),
                      value: launcherConfig.followEntryShowCheckTime,
                      onChanged: (value) {
                        _saveLauncherConfig(
                          launcherConfig.copyWith(
                            followEntryShowCheckTime: value,
                          ),
                        );
                      },
                    ),
                  ),
              ],
              SliverToBoxAdapter(
                child: ListTile(
                  key: const ValueKey('hero_height_tier_setting'),
                  title: Text("Hero height".tl),
                  trailing: DropdownButton<String>(
                    value: launcherConfig.heroHeightTier.toValue(),
                    items: [
                      DropdownMenuItem(
                        value: 'compact',
                        child: Text('Compact'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'standard',
                        child: Text('Standard'.tl),
                      ),
                      DropdownMenuItem(value: 'tall', child: Text('Tall'.tl)),
                      DropdownMenuItem(value: 'large', child: Text('Large'.tl)),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      _saveLauncherConfig(
                        launcherConfig.copyWith(
                          heroHeightTier: HeroHeightTier.fromString(value),
                        ),
                      );
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SwitchListTile(
                  key: const ValueKey('launcher_hero_show_topic_capsule'),
                  title: Text('Show topic button on Core Reading'.tl),
                  value: launcherConfig.heroShowTopicActionCapsule,
                  onChanged: (value) {
                    _saveLauncherConfig(
                      launcherConfig.copyWith(
                        heroShowTopicActionCapsule: value,
                      ),
                    );
                  },
                ),
              ),
              SliverToBoxAdapter(
                child: ListTile(
                  key: const ValueKey('launcher_hero_topic_card_style'),
                  title: Text('Topic & follow hero style'.tl),
                  trailing: DropdownButton<String>(
                    value: launcherConfig.heroTopicCardStyle.toValue(),
                    items: [
                      DropdownMenuItem(value: 'auto', child: Text('Auto'.tl)),
                      DropdownMenuItem(
                        value: 'classic',
                        child: Text('Classic'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'magazineSlanted',
                        child: Text('Magazine slanted'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'verticalSliceStrip',
                        child: Text('Vertical slices'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'splitInfo',
                        child: Text('Split cover & info'.tl),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      _saveLauncherConfig(
                        launcherConfig.copyWith(
                          heroTopicCardStyle: HeroTopicCardStyle.fromString(
                            value,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ListTile(
                  key: const ValueKey('auxiliary_info_mode_setting'),
                  title: Text("Auxiliary info".tl),
                  trailing: DropdownButton<String>(
                    value: launcherConfig.auxiliaryInfoMode.toValue(),
                    items: [
                      DropdownMenuItem(
                        value: 'expanded',
                        child: Text('Expanded'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'folded',
                        child: Text('Folded'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'hidden',
                        child: Text('Hidden'.tl),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      _saveLauncherConfig(
                        launcherConfig.copyWith(
                          auxiliaryInfoMode: AuxiliaryInfoMode.fromString(
                            value,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              if (launcherConfig.showTopicsShelf)
                SliverToBoxAdapter(
                  child: ListTile(
                    key: const ValueKey('topics_shelf_style_setting'),
                    title: Text("Topics shelf style".tl),
                    trailing: DropdownButton<String>(
                      value: launcherConfig.topicsShelfStyle.toValue(),
                      items: [
                        DropdownMenuItem(
                          value: 'compactGrid',
                          child: Text('Compact grid'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'compactStrip',
                          child: Text('Compact strip'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'classic',
                          child: Text('Classic'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'slanted',
                          child: Text('Slanted'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'verticalSlice',
                          child: Text('Vertical slice'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'immersive',
                          child: Text('Immersive'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(
                            topicsShelfStyle: TopicsShelfStyle.fromString(
                              value,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              SliverToBoxAdapter(
                child: ListTile(
                  key: const ValueKey('title_cleaning_entry'),
                  title: Text("Title cleaning".tl),
                  subtitle: Text(() {
                    final c = TopicRepository().loadScope().titleClean;
                    final n =
                        c.customStripTerms.length + c.customKeepTerms.length;
                    return '${c.enabled ? 'On'.tl : 'Off'.tl} · $n ${'custom rules'.tl}';
                  }()),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await showTitleCleanConfigDialog(context);
                    if (mounted) setState(() {});
                  },
                ),
              ),
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("Core Reading metadata display".tl),
                  trailing: DropdownButton<String>(
                    value: launcherConfig.heroMetaPlacement.toValue(),
                    items: [
                      DropdownMenuItem(value: 'off', child: Text('Off'.tl)),
                      DropdownMenuItem(
                        value: 'overlayTopLeft',
                        child: Text('Top left'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'overlayTopCenter',
                        child: Text('Top center'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'overlayTopRight',
                        child: Text('Top right'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'overlayCenterLeft',
                        child: Text('Center left'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'overlayCenter',
                        child: Text('Center'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'overlayCenterRight',
                        child: Text('Center right'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'aboveCard',
                        child: Text('Above cover card'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'belowCard',
                        child: Text('Below cover card'.tl),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      _saveLauncherConfig(
                        launcherConfig.copyWith(
                          heroMetaPlacement: HeroMetaPlacement.fromString(
                            value,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              if (launcherConfig.heroMetaPlacement !=
                  HeroMetaPlacement.off) ...[
                SliverToBoxAdapter(
                  child: SwitchListTile(
                    title: Text("Show author".tl),
                    value: launcherConfig.heroMetaShowAuthor,
                    onChanged: (v) => _saveLauncherConfig(
                      launcherConfig.copyWith(heroMetaShowAuthor: v),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SwitchListTile(
                    title: Text("Show tags".tl),
                    value: launcherConfig.heroMetaShowTags,
                    onChanged: (v) => _saveLauncherConfig(
                      launcherConfig.copyWith(heroMetaShowTags: v),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SwitchListTile(
                    title: Text("Show description".tl),
                    value: launcherConfig.heroMetaShowDescription,
                    onChanged: (v) => _saveLauncherConfig(
                      launcherConfig.copyWith(heroMetaShowDescription: v),
                    ),
                  ),
                ),
              ],
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("Launcher Hero content".tl),
                  subtitle: Text(switch (launcherConfig.heroSource) {
                    LauncherHeroSource.lastRead => "Last read".tl,
                    LauncherHeroSource.favoriteRecommend =>
                      "Favorite recommend".tl,
                    LauncherHeroSource.recentFavoriteGroups =>
                      "Recent favorite groups".tl,
                    LauncherHeroSource.randomFavorites => "Random favorites".tl,
                    LauncherHeroSource.randomHistory => "Random history".tl,
                    LauncherHeroSource.randomLocal => "Random local".tl,
                    LauncherHeroSource.randomMixed => "Random mixed".tl,
                    LauncherHeroSource.randomTopic => "Random topic".tl,
                  }),
                  trailing: DropdownButton<String>(
                    value: launcherConfig.heroSource.toValue(),
                    items: [
                      DropdownMenuItem(
                        value: 'lastRead',
                        child: Text('Last read'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'favoriteRecommend',
                        child: Text('Favorite recommend'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'recentFavoriteGroups',
                        child: Text('Recent favorite groups'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'randomFavorites',
                        child: Text('Random favorites'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'randomHistory',
                        child: Text('Random history'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'randomLocal',
                        child: Text('Random local'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'randomMixed',
                        child: Text('Random mixed'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'randomTopic',
                        child: Text('Random topic'.tl),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      _topicAlbumsCache = null;
                      _saveLauncherConfig(
                        launcherConfig.copyWith(
                          heroSource: LauncherHeroSource.fromString(value),
                        ),
                      );
                    },
                  ),
                ),
              ),
              if (launcherConfig.heroSource.isRandom) ...[
                if (launcherConfig.heroSource == LauncherHeroSource.randomTopic)
                  SliverToBoxAdapter(
                    child: ListTile(
                      title: Text("Target topic".tl),
                      trailing: DropdownButton<String?>(
                        value: launcherConfig.heroRandomTopicId,
                        items: [
                          DropdownMenuItem<String?>(
                            value: null,
                            child: Text('Auto (random topic)'.tl),
                          ),
                          for (final album in _topicAlbums())
                            DropdownMenuItem<String?>(
                              value: album.id,
                              child: Text(localizedTopicAlbumTitle(album)),
                            ),
                          if (launcherConfig.heroRandomTopicId != null &&
                              !_topicAlbums().any(
                                (a) => a.id == launcherConfig.heroRandomTopicId,
                              ))
                            DropdownMenuItem<String?>(
                              value: launcherConfig.heroRandomTopicId,
                              child: Text(launcherConfig.heroRandomTopicId!),
                            ),
                        ],
                        onChanged: (value) => _saveLauncherConfig(
                          value == null
                              ? launcherConfig.copyWith(
                                  clearHeroRandomTopicId: true,
                                )
                              : launcherConfig.copyWith(
                                  heroRandomTopicId: value,
                                ),
                        ),
                      ),
                    ),
                  ),
                if (launcherConfig.heroSource ==
                    LauncherHeroSource.randomMixed) ...[
                  SliverToBoxAdapter(
                    child: SwitchListTile(
                      title: Text("Include favorites".tl),
                      value: launcherConfig.heroRandomIncludeFavorites,
                      onChanged: (v) => _saveLauncherConfig(
                        launcherConfig.copyWith(heroRandomIncludeFavorites: v),
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: SwitchListTile(
                      title: Text("Include history".tl),
                      value: launcherConfig.heroRandomIncludeHistory,
                      onChanged: (v) => _saveLauncherConfig(
                        launcherConfig.copyWith(heroRandomIncludeHistory: v),
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: SwitchListTile(
                      title: Text("Include local".tl),
                      value: launcherConfig.heroRandomIncludeLocal,
                      onChanged: (v) => _saveLauncherConfig(
                        launcherConfig.copyWith(heroRandomIncludeLocal: v),
                      ),
                    ),
                  ),
                ],
                if (launcherConfig.heroSource ==
                        LauncherHeroSource.randomFavorites ||
                    (launcherConfig.heroSource ==
                            LauncherHeroSource.randomMixed &&
                        launcherConfig.heroRandomIncludeFavorites))
                  SliverToBoxAdapter(
                    child: ListTile(
                      title: Text("Random favorite groups".tl),
                      subtitle: Text(
                        launcherConfig.heroRandomFavoriteGroups.isEmpty
                            ? "All".tl
                            : launcherConfig.heroRandomFavoriteGroups.join(
                                ', ',
                              ),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _pickMultiSelect(
                        title: "Random favorite groups".tl,
                        options: [
                          for (final folder in _favoriteFolderNames())
                            (folder, folder),
                        ],
                        selected: launcherConfig.heroRandomFavoriteGroups,
                        onChanged: (values) => _saveLauncherConfig(
                          launcherConfig.copyWith(
                            heroRandomFavoriteGroups: values,
                          ),
                        ),
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Random comic sources".tl),
                    subtitle: Text(
                      launcherConfig.heroRandomSourceKeys.isEmpty
                          ? "All".tl
                          : launcherConfig.heroRandomSourceKeys
                                .map(
                                  (k) => k == 'local'
                                      ? "Local".tl
                                      : ComicSource.find(k)?.name ?? k,
                                )
                                .join(', '),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _pickMultiSelect(
                      title: "Random comic sources".tl,
                      options: [
                        ('local', "Local".tl),
                        for (final source in ComicSource.all())
                          (source.key, source.name),
                      ],
                      selected: launcherConfig.heroRandomSourceKeys,
                      onChanged: (values) => _saveLauncherConfig(
                        launcherConfig.copyWith(heroRandomSourceKeys: values),
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Random weight preset".tl),
                    trailing: DropdownButton<_HeroRandomWeightPreset>(
                      value: _expandRandomCustom
                          ? _HeroRandomWeightPreset.custom
                          : _matchedRandomWeightPreset(launcherConfig),
                      items: [
                        DropdownMenuItem(
                          value: _HeroRandomWeightPreset.dormantInProgress,
                          child: Text("Dormant in-progress (Default)".tl),
                        ),
                        DropdownMenuItem(
                          value: _HeroRandomWeightPreset.balancedExplore,
                          child: Text("Balanced explore".tl),
                        ),
                        DropdownMenuItem(
                          value: _HeroRandomWeightPreset.resumePriority,
                          child: Text("Resume priority".tl),
                        ),
                        DropdownMenuItem(
                          value: _HeroRandomWeightPreset.longReadsFirst,
                          child: Text("Long reads first".tl),
                        ),
                        DropdownMenuItem(
                          value: _HeroRandomWeightPreset.deepBacklog,
                          child: Text("Deep backlog".tl),
                        ),
                        DropdownMenuItem(
                          value: _HeroRandomWeightPreset.custom,
                          child: Text("Custom".tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        if (value == _HeroRandomWeightPreset.custom) {
                          setState(() => _expandRandomCustom = true);
                          return;
                        }
                        _expandRandomCustom = false;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(
                            heroRandomProgressWeight: switch (value) {
                              _HeroRandomWeightPreset.dormantInProgress ||
                              _HeroRandomWeightPreset.resumePriority =>
                                HeroRandomProgressWeight.boostInProgress,
                              _HeroRandomWeightPreset.deepBacklog =>
                                HeroRandomProgressWeight.boostUnread,
                              _ => HeroRandomProgressWeight.neutral,
                            },
                            heroRandomRecencyWeight: switch (value) {
                              _HeroRandomWeightPreset.dormantInProgress ||
                              _HeroRandomWeightPreset.deepBacklog =>
                                HeroRandomRecencyWeight.preferDormant,
                              _HeroRandomWeightPreset.longReadsFirst =>
                                HeroRandomRecencyWeight.cooldownRecent,
                              _ => HeroRandomRecencyWeight.neutral,
                            },
                            heroRandomDurationWeight: switch (value) {
                              _HeroRandomWeightPreset.longReadsFirst =>
                                HeroRandomDurationWeight.boostHigh,
                              _HeroRandomWeightPreset.deepBacklog =>
                                HeroRandomDurationWeight.boostLow,
                              _ => HeroRandomDurationWeight.neutral,
                            },
                          ),
                        );
                      },
                    ),
                  ),
                ),
                if (_expandRandomCustom ||
                    _matchedRandomWeightPreset(launcherConfig) ==
                        _HeroRandomWeightPreset.custom) ...[
                  SliverToBoxAdapter(
                    child: ListTile(
                      title: Text("Progress weight".tl),
                      trailing: DropdownButton<HeroRandomProgressWeight>(
                        value: launcherConfig.heroRandomProgressWeight,
                        items: [
                          DropdownMenuItem(
                            value: HeroRandomProgressWeight.neutral,
                            child: Text("Neutral".tl),
                          ),
                          DropdownMenuItem(
                            value: HeroRandomProgressWeight.boostInProgress,
                            child: Text("Boost in-progress".tl),
                          ),
                          DropdownMenuItem(
                            value: HeroRandomProgressWeight.boostUnread,
                            child: Text("Boost unread".tl),
                          ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          _saveLauncherConfig(
                            launcherConfig.copyWith(
                              heroRandomProgressWeight: value,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: ListTile(
                      title: Text("Recency weight".tl),
                      trailing: DropdownButton<HeroRandomRecencyWeight>(
                        value: launcherConfig.heroRandomRecencyWeight,
                        items: [
                          DropdownMenuItem(
                            value: HeroRandomRecencyWeight.neutral,
                            child: Text("Neutral".tl),
                          ),
                          DropdownMenuItem(
                            value: HeroRandomRecencyWeight.preferDormant,
                            child: Text("Prefer dormant".tl),
                          ),
                          DropdownMenuItem(
                            value: HeroRandomRecencyWeight.cooldownRecent,
                            child: Text("Cooldown recent".tl),
                          ),
                          DropdownMenuItem(
                            value: HeroRandomRecencyWeight.preferRecent,
                            child: Text("Prefer recent".tl),
                          ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          _saveLauncherConfig(
                            launcherConfig.copyWith(
                              heroRandomRecencyWeight: value,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: ListTile(
                      title: Text("Reading duration weight".tl),
                      trailing: DropdownButton<HeroRandomDurationWeight>(
                        value: launcherConfig.heroRandomDurationWeight,
                        items: [
                          DropdownMenuItem(
                            value: HeroRandomDurationWeight.neutral,
                            child: Text("Neutral".tl),
                          ),
                          DropdownMenuItem(
                            value: HeroRandomDurationWeight.boostHigh,
                            child: Text("Boost long reads".tl),
                          ),
                          DropdownMenuItem(
                            value: HeroRandomDurationWeight.boostLow,
                            child: Text("Boost short reads".tl),
                          ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          _saveLauncherConfig(
                            launcherConfig.copyWith(
                              heroRandomDurationWeight: value,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ],
                SliverToBoxAdapter(
                  child: SwitchListTile(
                    title: Text("Cross-source diversity".tl),
                    value: launcherConfig.heroRandomSourceDiversity,
                    onChanged: (v) => _saveLauncherConfig(
                      launcherConfig.copyWith(heroRandomSourceDiversity: v),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SwitchListTile(
                    title: Text("Allow repeat comics".tl),
                    value: launcherConfig.heroRandomAllowRepeat,
                    onChanged: (v) => _saveLauncherConfig(
                      launcherConfig.copyWith(heroRandomAllowRepeat: v),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Repeat weight factor".tl),
                    subtitle: Text(
                      "Also applies when the unshown pool runs out".tl,
                    ),
                    trailing: DropdownButton<double>(
                      value: launcherConfig.heroRandomRepeatWeightFactor,
                      items: [
                        for (final f in [
                          0.1,
                          0.2,
                          0.35,
                          0.5,
                          0.75,
                          1.0,
                          1.25,
                          1.5,
                          2.0,
                        ])
                          DropdownMenuItem(value: f, child: Text('$f×')),
                        if (![
                          0.1,
                          0.2,
                          0.35,
                          0.5,
                          0.75,
                          1.0,
                          1.25,
                          1.5,
                          2.0,
                        ].contains(launcherConfig.heroRandomRepeatWeightFactor))
                          DropdownMenuItem(
                            value: launcherConfig.heroRandomRepeatWeightFactor,
                            child: Text(
                              '${launcherConfig.heroRandomRepeatWeightFactor}×',
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(
                            heroRandomRepeatWeightFactor: value,
                          ),
                        );
                      },
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Random history limit".tl),
                    trailing: DropdownButton<int>(
                      value: launcherConfig.heroRandomHistoryLimit,
                      items: [
                        for (final n in [10, 20, 30, 50, 100, 200])
                          DropdownMenuItem(value: n, child: Text('$n')),
                        if (![
                          10,
                          20,
                          30,
                          50,
                          100,
                          200,
                        ].contains(launcherConfig.heroRandomHistoryLimit))
                          DropdownMenuItem(
                            value: launcherConfig.heroRandomHistoryLimit,
                            child: Text(
                              '${launcherConfig.heroRandomHistoryLimit}',
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(
                            heroRandomHistoryLimit: value,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
              if (launcherConfig.heroSource != LauncherHeroSource.lastRead) ...[
                if (launcherConfig.heroSource ==
                        LauncherHeroSource.favoriteRecommend ||
                    launcherConfig.heroSource ==
                        LauncherHeroSource.recentFavoriteGroups)
                  SliverToBoxAdapter(
                    child: ListTile(
                      title: Text("Core Reading favorite group".tl),
                      trailing: DropdownButton<String?>(
                        value: launcherConfig.heroFavoriteGroup,
                        items: [
                          DropdownMenuItem<String?>(
                            value: null,
                            child: Text('All favorites'.tl),
                          ),
                          for (final folder in _favoriteFolderNames())
                            DropdownMenuItem<String?>(
                              value: folder,
                              child: Text(folder),
                            ),
                          if (launcherConfig.heroFavoriteGroup != null &&
                              !_favoriteFolderNames().contains(
                                launcherConfig.heroFavoriteGroup,
                              ))
                            DropdownMenuItem<String?>(
                              value: launcherConfig.heroFavoriteGroup,
                              child: Text(launcherConfig.heroFavoriteGroup!),
                            ),
                        ],
                        onChanged: (value) => _saveLauncherConfig(
                          value == null
                              ? launcherConfig.copyWith(
                                  clearHeroFavoriteGroup: true,
                                )
                              : launcherConfig.copyWith(
                                  heroFavoriteGroup: value,
                                ),
                        ),
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Core Reading carousel count".tl),
                    trailing: DropdownButton<int>(
                      value: launcherConfig.heroCarouselCount,
                      items: [
                        for (final n in [3, 5, 8, 10])
                          DropdownMenuItem(value: n, child: Text('$n')),
                        DropdownMenuItem(value: 0, child: Text('All'.tl)),
                        if (![
                          0,
                          3,
                          5,
                          8,
                          10,
                        ].contains(launcherConfig.heroCarouselCount))
                          DropdownMenuItem(
                            value: launcherConfig.heroCarouselCount,
                            child: Text('${launcherConfig.heroCarouselCount}'),
                          ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(heroCarouselCount: value),
                        );
                      },
                    ),
                  ),
                ),
              ],
              SliverToBoxAdapter(
                child: SwitchListTile(
                  title: Text("Hero carousel auto advance".tl),
                  value: launcherConfig.heroCarouselAuto,
                  onChanged: (v) => _saveLauncherConfig(
                    launcherConfig.copyWith(heroCarouselAuto: v),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SwitchListTile(
                  title: Text("Hero cover Ken Burns motion".tl),
                  subtitle: Text("Slow zoom and pan, off by default".tl),
                  value: launcherConfig.heroKenBurns,
                  onChanged: (v) => _saveLauncherConfig(
                    launcherConfig.copyWith(heroKenBurns: v),
                  ),
                ),
              ),
              if (launcherConfig.heroCarouselAuto) ...[
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Core Reading carousel timing".tl),
                    subtitle: Text(
                      launcherConfig.heroCarouselTiming ==
                              LauncherHeroCarouselTiming.auto
                          ? "Switch after the Ken Burns sweep finishes".tl
                          : (launcherConfig.heroMultiCover &&
                                launcherConfig.heroKenBurns)
                          ? "Manual: fixed interval sets the cycle".tl
                          : "Fixed interval switches on schedule; speed only moves the camera"
                                .tl,
                    ),
                    trailing: DropdownButton<String>(
                      value: launcherConfig.heroCarouselTiming.toValue(),
                      items: [
                        DropdownMenuItem(
                          value: 'auto',
                          child: Text('Auto (after sweep)'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'manual',
                          child: Text('Manual fixed interval'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(
                            heroCarouselTiming:
                                LauncherHeroCarouselTiming.fromString(value),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                // Interval stays visible in both timing modes: it is
                // the manual interval and the auto-mode fallback when
                // Ken Burns is off, and switching timing must not
                // hide or lose the chosen value (incl. the 6s default).
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Core Reading auto interval".tl),
                    subtitle:
                        launcherConfig.heroCarouselTiming ==
                            LauncherHeroCarouselTiming.auto
                        ? Text(
                            launcherConfig.heroKenBurns
                                ? "Auto: interval unused; switches after sweep"
                                      .tl
                                : "Auto needs Ken Burns on; otherwise interval"
                                      .tl,
                          )
                        : null,
                    trailing: DropdownButton<int>(
                      value: launcherConfig.heroCarouselIntervalSec,
                      items: [
                        for (final n in [6, 30, 60, 180, 300])
                          DropdownMenuItem(value: n, child: Text('${n}s')),
                        if (![
                          6,
                          30,
                          60,
                          180,
                          300,
                        ].contains(launcherConfig.heroCarouselIntervalSec))
                          DropdownMenuItem(
                            value: launcherConfig.heroCarouselIntervalSec,
                            child: Text(
                              '${launcherConfig.heroCarouselIntervalSec}s',
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(
                            heroCarouselIntervalSec: value,
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
              SliverToBoxAdapter(
                child: SwitchListTile(
                  title: Text("High resolution hero cover".tl),
                  subtitle: Text(
                    "Try original-resolution cover for Ken Burns".tl,
                  ),
                  value: launcherConfig.heroHighResCover,
                  onChanged: (v) => _saveLauncherConfig(
                    launcherConfig.copyWith(heroHighResCover: v),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SwitchListTile(
                  title: Text("Use first chapter image as cover".tl),
                  subtitle: Text(
                    "First image is often the cover; falls back to cover".tl,
                  ),
                  value: launcherConfig.heroFirstChapterImage,
                  onChanged: (v) => _saveLauncherConfig(
                    launcherConfig.copyWith(heroFirstChapterImage: v),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SwitchListTile(
                  title: Text("Multi-Cover Cinematic".tl),
                  subtitle: Text(
                    "2-3 covers, one canvas, sweep into the next comic".tl,
                  ),
                  value: launcherConfig.heroMultiCover,
                  onChanged: (v) => _saveLauncherConfig(
                    launcherConfig.copyWith(heroMultiCover: v),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("Single-cover layout".tl),
                  subtitle: Text(
                    "Applied when showing a single cover (Multi-Cover off or single comic)"
                        .tl,
                  ),
                  trailing: DropdownButton<String>(
                    value: launcherConfig.heroSingleCoverLayout.toValue(),
                    items: [
                      DropdownMenuItem(
                        value: 'classicBanner',
                        child: Text('Classic banner'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'portraitSplit',
                        child: Text('Portrait split'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'centeredPoster',
                        child: Text('Centered poster'.tl),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      _saveLauncherConfig(
                        launcherConfig.copyWith(
                          heroSingleCoverLayout:
                              HeroSingleCoverLayout.fromString(value),
                        ),
                      );
                    },
                  ),
                ),
              ),
              if (launcherConfig.heroMultiCover)
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Multi-cover count".tl),
                    trailing: DropdownButton<int>(
                      value: launcherConfig.heroMultiCoverCount,
                      items: const [
                        DropdownMenuItem(value: 2, child: Text('2')),
                        DropdownMenuItem(value: 3, child: Text('3')),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(heroMultiCoverCount: value),
                        );
                      },
                    ),
                  ),
                ),
              if (launcherConfig.heroMultiCover && launcherConfig.heroKenBurns)
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Multi-cover rhythm".tl),
                    trailing: DropdownButton<MultiCoverRhythmPreset>(
                      value: launcherConfig.heroMultiCoverRhythm,
                      items: [
                        DropdownMenuItem(
                          value: MultiCoverRhythmPreset.classic7b,
                          child: Text("Classic 7b (Smooth)".tl),
                        ),
                        DropdownMenuItem(
                          value: MultiCoverRhythmPreset.longDisplay,
                          child: Text("Long Display".tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(heroMultiCoverRhythm: value),
                        );
                      },
                    ),
                  ),
                ),
              if (launcherConfig.heroMultiCover &&
                  launcherConfig.heroKenBurns) ...[
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Multi-cover display preset".tl),
                    trailing: DropdownButton<_MultiCoverDisplayPreset>(
                      value: _expandMultiCoverCustom
                          ? _MultiCoverDisplayPreset.custom
                          : _matchedMultiCoverPreset(launcherConfig),
                      items: [
                        DropdownMenuItem(
                          value: _MultiCoverDisplayPreset.classic7b,
                          child: Text("Classic 7b".tl),
                        ),
                        DropdownMenuItem(
                          value: _MultiCoverDisplayPreset.centeredGallery,
                          child: Text("Centered Gallery".tl),
                        ),
                        DropdownMenuItem(
                          value: _MultiCoverDisplayPreset.strongCinema,
                          child: Text("Strong Focus Cinema".tl),
                        ),
                        DropdownMenuItem(
                          value: _MultiCoverDisplayPreset.custom,
                          child: Text("Custom".tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        if (value == _MultiCoverDisplayPreset.custom) {
                          // Unlock sub-configs in place; do not
                          // bounce back to the matched preset.
                          setState(() => _expandMultiCoverCustom = true);
                          return;
                        }
                        _expandMultiCoverCustom = false;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(
                            heroMultiCoverLayout: switch (value) {
                              _MultiCoverDisplayPreset.classic7b =>
                                MultiCoverLayoutMode.leftAligned,
                              _ => MultiCoverLayoutMode.centeredPeek,
                            },
                            heroMultiCoverBreathingIntensity: switch (value) {
                              _MultiCoverDisplayPreset.strongCinema =>
                                MultiCoverBreathingIntensity.strong,
                              _ => MultiCoverBreathingIntensity.standard,
                            },
                            heroMultiCoverSideDim: switch (value) {
                              _MultiCoverDisplayPreset.classic7b =>
                                MultiCoverSideDim.off,
                              _ => MultiCoverSideDim.soft,
                            },
                          ),
                        );
                      },
                    ),
                  ),
                ),
                if (_expandMultiCoverCustom ||
                    _matchedMultiCoverPreset(launcherConfig) ==
                        _MultiCoverDisplayPreset.custom) ...[
                  SliverToBoxAdapter(
                    child: ListTile(
                      title: Text("Multi-cover layout".tl),
                      trailing: DropdownButton<MultiCoverLayoutMode>(
                        value: launcherConfig.heroMultiCoverLayout,
                        items: [
                          DropdownMenuItem(
                            value: MultiCoverLayoutMode.leftAligned,
                            child: Text("Left-aligned (Classic 7b)".tl),
                          ),
                          DropdownMenuItem(
                            value: MultiCoverLayoutMode.centeredPeek,
                            child: Text("Centered (Prev/Next Peek)".tl),
                          ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          _saveLauncherConfig(
                            launcherConfig.copyWith(
                              heroMultiCoverLayout: value,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  // Depth is inert while breathing is off;
                  // hide without touching the saved value.
                  if (launcherConfig.heroKenBurnsBreathing)
                    SliverToBoxAdapter(
                      child: ListTile(
                        title: Text("Multi-cover breathing depth".tl),
                        trailing: DropdownButton<MultiCoverBreathingIntensity>(
                          value:
                              launcherConfig.heroMultiCoverBreathingIntensity,
                          items: [
                            DropdownMenuItem(
                              value: MultiCoverBreathingIntensity.standard,
                              child: Text("Standard".tl),
                            ),
                            DropdownMenuItem(
                              value: MultiCoverBreathingIntensity.strong,
                              child: Text("Strong".tl),
                            ),
                          ],
                          onChanged: (value) {
                            if (value == null) return;
                            _saveLauncherConfig(
                              launcherConfig.copyWith(
                                heroMultiCoverBreathingIntensity: value,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  SliverToBoxAdapter(
                    child: ListTile(
                      title: Text("Side-cover dim".tl),
                      trailing: DropdownButton<MultiCoverSideDim>(
                        value: launcherConfig.heroMultiCoverSideDim,
                        items: [
                          DropdownMenuItem(
                            value: MultiCoverSideDim.off,
                            child: Text("Off".tl),
                          ),
                          DropdownMenuItem(
                            value: MultiCoverSideDim.soft,
                            child: Text("Soft (22%)".tl),
                          ),
                          DropdownMenuItem(
                            value: MultiCoverSideDim.medium,
                            child: Text("Medium (32%)".tl),
                          ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          _saveLauncherConfig(
                            launcherConfig.copyWith(
                              heroMultiCoverSideDim: value,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ],
              if (launcherConfig.heroKenBurns) ...[
                // Style is inert while multi-cover runs (band
                // motion ignores it); hide without touching
                // the saved heroKenBurnsStyle value.
                if (!launcherConfig.heroMultiCover)
                  SliverToBoxAdapter(
                    child: ListTile(
                      title: Text("Ken Burns style".tl),
                      trailing: DropdownButton<String>(
                        value: launcherConfig.heroKenBurnsStyle.toValue(),
                        items: [
                          for (final style in LauncherKenBurnsStyle.values)
                            DropdownMenuItem(
                              value: style.toValue(),
                              child: Text(style.name),
                            ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          _saveLauncherConfig(
                            launcherConfig.copyWith(
                              heroKenBurnsStyle:
                                  LauncherKenBurnsStyle.fromString(value),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Ken Burns speed".tl),
                    subtitle:
                        (launcherConfig.heroMultiCover &&
                            launcherConfig.heroCarouselTiming !=
                                LauncherHeroCarouselTiming.auto)
                        ? Text(
                            "Multi-Cover manual: interval sets the cycle; speed unused"
                                .tl,
                          )
                        : null,
                    trailing: DropdownButton<String>(
                      value: launcherConfig.heroKenBurnsSpeed.toValue(),
                      items: [
                        for (final speed in LauncherKenBurnsSpeed.values)
                          DropdownMenuItem(
                            value: speed.toValue(),
                            child: Text('${speed.name} (${speed.seconds}s)'),
                          ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(
                            heroKenBurnsSpeed: LauncherKenBurnsSpeed.fromString(
                              value,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SwitchListTile(
                    title: Text("Ken Burns breathing zoom".tl),
                    subtitle: Text(
                      "Off: pan only at constant scale, no zoom in/out".tl,
                    ),
                    value: launcherConfig.heroKenBurnsBreathing,
                    onChanged: (v) => _saveLauncherConfig(
                      launcherConfig.copyWith(heroKenBurnsBreathing: v),
                    ),
                  ),
                ),
              ],
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("Recent reading count".tl),
                  trailing: DropdownButton<int>(
                    value: launcherConfig.recentReadingCount,
                    items: const [
                      DropdownMenuItem(value: 4, child: Text('4')),
                      DropdownMenuItem(value: 6, child: Text('6')),
                      DropdownMenuItem(value: 10, child: Text('10')),
                      DropdownMenuItem(value: 15, child: Text('15')),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      _saveLauncherConfig(
                        launcherConfig.copyWith(recentReadingCount: value),
                      );
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SwitchListTile(
                  title: Text(
                    "Allow horizontal scrolling for recent reading".tl,
                  ),
                  value: launcherConfig.recentReadingScrollable,
                  onChanged: (value) {
                    _saveLauncherConfig(
                      launcherConfig.copyWith(recentReadingScrollable: value),
                    );
                  },
                ),
              ),
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("Local comics count".tl),
                  trailing: DropdownButton<int>(
                    value: launcherConfig.localComicsCount,
                    items: const [
                      DropdownMenuItem(value: 4, child: Text('4')),
                      DropdownMenuItem(value: 6, child: Text('6')),
                      DropdownMenuItem(value: 10, child: Text('10')),
                      DropdownMenuItem(value: 15, child: Text('15')),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      _saveLauncherConfig(
                        launcherConfig.copyWith(localComicsCount: value),
                      );
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("Local comics density".tl),
                  subtitle: Text(switch (launcherConfig.localComicsDensity) {
                    LauncherLocalDensity.standard => "Standard".tl,
                    LauncherLocalDensity.compact => "Compact".tl,
                  }),
                  trailing: DropdownButton<String>(
                    value: launcherConfig.localComicsDensity.toValue(),
                    items: [
                      DropdownMenuItem(
                        value: 'standard',
                        child: Text('Standard'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'compact',
                        child: Text('Compact'.tl),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      _saveLauncherConfig(
                        launcherConfig.copyWith(
                          localComicsDensity: LauncherLocalDensity.fromString(
                            value,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ExpansionTile(
                  title: Text('Not effective (compatibility only)'.tl),
                  subtitle: Text(
                    'Launcher layout / performance / image mode are kept for compatibility and do not affect the UI.'
                        .tl,
                  ),
                  children: [
                    ListTile(
                      title: Text("Launcher layout rule".tl),
                      subtitle: Text(switch (launcherConfig.layoutMode) {
                        LauncherLayoutMode.hybrid =>
                          "Hybrid (Core preferred, auxiliary auto)".tl,
                        LauncherLayoutMode.auto =>
                          "Auto (All flexible widgets auto-allocated)".tl,
                        LauncherLayoutMode.manual =>
                          "Manual (User specified placement)".tl,
                      }),
                      trailing: DropdownButton<String>(
                        value: launcherConfig.layoutMode.toValue(),
                        items: [
                          DropdownMenuItem(
                            value: 'hybrid',
                            child: Text('Hybrid'.tl),
                          ),
                          DropdownMenuItem(
                            value: 'auto',
                            child: Text('Auto'.tl),
                          ),
                          DropdownMenuItem(
                            value: 'manual',
                            child: Text('Manual'.tl),
                          ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          _saveLauncherConfig(
                            launcherConfig.copyWith(
                              layoutMode: LauncherLayoutMode.fromString(value),
                            ),
                          );
                        },
                      ),
                    ),
                    ListTile(
                      title: Text("Launcher performance profile".tl),
                      subtitle: Text(
                        switch (launcherConfig.performanceProfile) {
                          LauncherHomePerformanceProfile.staticPowerSave =>
                            "Static Power Save".tl,
                          LauncherHomePerformanceProfile.balanced =>
                            "Balanced".tl,
                          LauncherHomePerformanceProfile.responsive =>
                            "Responsive".tl,
                          LauncherHomePerformanceProfile.custom => "Custom".tl,
                        },
                      ),
                      trailing: DropdownButton<String>(
                        value: launcherConfig.performanceProfile.toValue(),
                        items: [
                          DropdownMenuItem(
                            value: 'staticPowerSave',
                            child: Text('Static Power Save'.tl),
                          ),
                          DropdownMenuItem(
                            value: 'balanced',
                            child: Text('Balanced'.tl),
                          ),
                          DropdownMenuItem(
                            value: 'responsive',
                            child: Text('Responsive'.tl),
                          ),
                          DropdownMenuItem(
                            value: 'custom',
                            child: Text('Custom'.tl),
                          ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          _saveLauncherConfig(
                            launcherConfig.copyWith(
                              performanceProfile:
                                  LauncherHomePerformanceProfile.fromString(
                                    value,
                                  ),
                            ),
                          );
                        },
                      ),
                    ),
                    ListTile(
                      title: Text("Launcher image display mode".tl),
                      subtitle: Text(switch (launcherConfig.imageMode) {
                        LauncherImageMode.textOnly =>
                          "Text Only (Default compact list)".tl,
                        LauncherImageMode.thumbnail => "Small Thumbnail".tl,
                        LauncherImageMode.cover => "Standard Cover".tl,
                      }),
                      trailing: DropdownButton<String>(
                        value: launcherConfig.imageMode.toValue(),
                        items: [
                          DropdownMenuItem(
                            value: 'textOnly',
                            child: Text('Text Only'.tl),
                          ),
                          DropdownMenuItem(
                            value: 'thumbnail',
                            child: Text('Small Thumbnail'.tl),
                          ),
                          DropdownMenuItem(
                            value: 'cover',
                            child: Text('Standard Cover'.tl),
                          ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          _saveLauncherConfig(
                            launcherConfig.copyWith(
                              imageMode: LauncherImageMode.fromString(value),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              SwitchListTile.adaptive(
                title: Text("Status Cluster (Global Status Info)".tl),
                value: launcherConfig.statusCluster.enabled,
                onChanged: (value) {
                  _saveLauncherConfig(
                    launcherConfig.copyWith(
                      statusCluster: launcherConfig.statusCluster.copyWith(
                        enabled: value,
                      ),
                    ),
                  );
                },
              ).toSliver(),
              if (launcherConfig.statusCluster.enabled) ...[
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Status Cluster default slot".tl),
                    subtitle: Text(switch (launcherConfig
                        .statusCluster
                        .defaultSlot) {
                      StatusSlotPreference.auto =>
                        "Auto (TabBar Right when tabs on, else NavBar Top)".tl,
                      StatusSlotPreference.navBarTop => "Navigation Bar Top".tl,
                      StatusSlotPreference.tabBarRight =>
                        "TabBar Right (Fallback to NavBar Top)".tl,
                    }),
                    trailing: DropdownButton<String>(
                      value: launcherConfig.statusCluster.defaultSlot.toValue(),
                      items: [
                        DropdownMenuItem(value: 'auto', child: Text('Auto'.tl)),
                        DropdownMenuItem(
                          value: 'navBarTop',
                          child: Text('Navigation Bar Top'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'tabBarRight',
                          child: Text('TabBar Right'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(
                            statusCluster: launcherConfig.statusCluster
                                .copyWith(
                                  defaultSlot: StatusSlotPreference.fromString(
                                    value,
                                  ),
                                ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                CheckboxListTile(
                  title: Text("Show Time".tl),
                  value:
                      launcherConfig.statusCluster.time.visibility !=
                      StatusItemVisibility.hidden,
                  onChanged: (v) {
                    if (v == null) return;
                    _saveLauncherConfig(
                      launcherConfig.copyWith(
                        statusCluster: launcherConfig.statusCluster.copyWith(
                          time: launcherConfig.statusCluster.time.copyWith(
                            visibility: v
                                ? StatusItemVisibility.always
                                : StatusItemVisibility.hidden,
                          ),
                        ),
                      ),
                    );
                  },
                ).toSliver(),
                CheckboxListTile(
                  title: Text("Show Date".tl),
                  value:
                      launcherConfig.statusCluster.date.visibility !=
                      StatusItemVisibility.hidden,
                  onChanged: (v) {
                    if (v == null) return;
                    _saveLauncherConfig(
                      launcherConfig.copyWith(
                        statusCluster: launcherConfig.statusCluster.copyWith(
                          date: launcherConfig.statusCluster.date.copyWith(
                            visibility: v
                                ? StatusItemVisibility.always
                                : StatusItemVisibility.hidden,
                          ),
                        ),
                      ),
                    );
                  },
                ).toSliver(),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Battery Icon".tl),
                    trailing: DropdownButton<String>(
                      value: launcherConfig.statusCluster.battery.visibility
                          .toValue(),
                      items: [
                        DropdownMenuItem(
                          value: 'always',
                          child: Text('Always'.tl),
                        ),
                        DropdownMenuItem(value: 'auto', child: Text('Auto'.tl)),
                        DropdownMenuItem(
                          value: 'hidden',
                          child: Text('Hidden'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(
                            statusCluster: launcherConfig.statusCluster
                                .copyWith(
                                  battery: launcherConfig.statusCluster.battery
                                      .copyWith(
                                        visibility:
                                            StatusItemVisibility.fromString(
                                              value,
                                            ),
                                      ),
                                ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Download Icon".tl),
                    trailing: DropdownButton<String>(
                      value: launcherConfig.statusCluster.download.visibility
                          .toValue(),
                      items: [
                        DropdownMenuItem(
                          value: 'always',
                          child: Text('Always'.tl),
                        ),
                        DropdownMenuItem(value: 'auto', child: Text('Auto'.tl)),
                        DropdownMenuItem(
                          value: 'hidden',
                          child: Text('Hidden'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(
                            statusCluster: launcherConfig.statusCluster
                                .copyWith(
                                  download: launcherConfig
                                      .statusCluster
                                      .download
                                      .copyWith(
                                        visibility:
                                            StatusItemVisibility.fromString(
                                              value,
                                            ),
                                      ),
                                ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Wi-Fi Icon".tl),
                    trailing: DropdownButton<String>(
                      value: launcherConfig.statusCluster.wifi.visibility
                          .toValue(),
                      items: [
                        DropdownMenuItem(
                          value: 'always',
                          child: Text('Always'.tl),
                        ),
                        DropdownMenuItem(value: 'auto', child: Text('Auto'.tl)),
                        DropdownMenuItem(
                          value: 'hidden',
                          child: Text('Hidden'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(
                            statusCluster: launcherConfig.statusCluster
                                .copyWith(
                                  wifi: launcherConfig.statusCluster.wifi
                                      .copyWith(
                                        visibility:
                                            StatusItemVisibility.fromString(
                                              value,
                                            ),
                                      ),
                                ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Bluetooth Icon".tl),
                    trailing: DropdownButton<String>(
                      value: launcherConfig.statusCluster.bluetooth.visibility
                          .toValue(),
                      items: [
                        DropdownMenuItem(
                          value: 'always',
                          child: Text('Always'.tl),
                        ),
                        DropdownMenuItem(value: 'auto', child: Text('Auto'.tl)),
                        DropdownMenuItem(
                          value: 'hidden',
                          child: Text('Hidden'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(
                            statusCluster: launcherConfig.statusCluster
                                .copyWith(
                                  bluetooth: launcherConfig
                                      .statusCluster
                                      .bluetooth
                                      .copyWith(
                                        visibility:
                                            StatusItemVisibility.fromString(
                                              value,
                                            ),
                                      ),
                                ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Storage Icon".tl),
                    trailing: DropdownButton<String>(
                      value: launcherConfig.statusCluster.storage.visibility
                          .toValue(),
                      items: [
                        DropdownMenuItem(
                          value: 'always',
                          child: Text('Always'.tl),
                        ),
                        DropdownMenuItem(value: 'auto', child: Text('Auto'.tl)),
                        DropdownMenuItem(
                          value: 'hidden',
                          child: Text('Hidden'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _saveLauncherConfig(
                          launcherConfig.copyWith(
                            statusCluster: launcherConfig.statusCluster
                                .copyWith(
                                  storage: launcherConfig.statusCluster.storage
                                      .copyWith(
                                        visibility:
                                            StatusItemVisibility.fromString(
                                              value,
                                            ),
                                      ),
                                ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],

              SettingsGroupHeading(title: 'Navigation & Status'.tl).toSliver(),
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("Main navigation position".tl),
                  subtitle: Text(switch (appdata.settings['navPosition']) {
                    'left' => "Left".tl,
                    'right' => "Right".tl,
                    _ => "Original".tl,
                  }),
                  trailing: DropdownButton<String>(
                    value: appdata.settings['navPosition'] as String,
                    items: [
                      DropdownMenuItem(
                        value: 'original',
                        child: Text('Original'.tl),
                      ),
                      DropdownMenuItem(value: 'left', child: Text('Left'.tl)),
                      DropdownMenuItem(value: 'right', child: Text('Right'.tl)),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      appdata.settings['navPosition'] = value;
                      appdata.saveData();
                      NavConfigNotifier.instance.notifyChange();
                      setState(() {});
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("Main navigation behavior".tl),
                  subtitle: Text(switch (appdata.settings['navBehavior']) {
                    'compact' => "Compact".tl,
                    'labeled' => "Labeled".tl,
                    'auto' => "Auto".tl,
                    'overlay' => "Overlay".tl,
                    _ => "Original".tl,
                  }),
                  trailing: DropdownButton<String>(
                    value: appdata.settings['navBehavior'] as String,
                    items: [
                      DropdownMenuItem(
                        value: 'original',
                        child: Text('Original'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'compact',
                        child: Text('Compact'.tl),
                      ),
                      DropdownMenuItem(
                        value: 'labeled',
                        child: Text('Labeled'.tl),
                      ),
                      DropdownMenuItem(value: 'auto', child: Text('Auto'.tl)),
                      DropdownMenuItem(
                        value: 'overlay',
                        child: Text('Overlay'.tl),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      appdata.settings['navBehavior'] = value;
                      appdata.saveData();
                      NavConfigNotifier.instance.notifyChange();
                      setState(() {});
                    },
                  ),
                ),
              ),
              if (navBehavior == 'overlay')
                _SwitchSetting(
                  title: "Edge swipe to open nav".tl,
                  settingKey: "edgeSwipeEnabled",
                ).toSliver(),
              if (navBehavior == 'overlay' &&
                  appdata.settings['edgeSwipeEnabled'] == true)
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Edge swipe width".tl),
                    subtitle: Text("${appdata.settings['edgeSwipeWidth']}dp"),
                    trailing: SizedBox(
                      width: 160,
                      child: Slider(
                        value: (appdata.settings['edgeSwipeWidth'] as num)
                            .toDouble(),
                        min: 8.0,
                        max: 48.0,
                        divisions: 40,
                        label: "${appdata.settings['edgeSwipeWidth']}dp",
                        onChanged: (value) {
                          appdata.settings['edgeSwipeWidth'] = value;
                          appdata.saveData();
                          NavConfigNotifier.instance.notifyChange();
                          setState(() {});
                        },
                      ),
                    ),
                  ),
                ),
              _SwitchSetting(
                title: "Enable navigation shortcut buttons".tl,
                settingKey: "quickNavEnabled",
                onChanged: () {
                  NavConfigNotifier.instance.notifyChange();
                  setState(() {});
                },
              ).toSliver(),
              if (appdata.settings['quickNavEnabled'] != false)
                _SwitchSetting(
                  title: "Page through panel reader with buttons".tl,
                  settingKey: "quickNavReaderPagingEnabled",
                  onChanged: () {
                    QuickNavController.instance.notifyListeners();
                  },
                ).toSliver(),
              if (appdata.settings['quickNavEnabled'] != false)
                _SwitchSetting(
                  title:
                      "Keep sidebar when entering reader with read button".tl,
                  settingKey: "quickNavReadKeepSidebar",
                  onChanged: () {
                    QuickNavController.instance.notifyListeners();
                  },
                ).toSliver(),
              if (appdata.settings['quickNavEnabled'] != false)
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Scroll preload range".tl),
                    trailing: DropdownButton<int>(
                      value:
                          switch (appdata.settings['quickNavPreloadScreens']) {
                            1 => 1,
                            2 => 2,
                            3 => 3,
                            _ => 0,
                          },
                      onChanged: (value) {
                        if (value != null) {
                          appdata.settings['quickNavPreloadScreens'] = value;
                          appdata.saveData();
                          setState(() {});
                        }
                      },
                      items: [
                        DropdownMenuItem(value: 0, child: Text("Off".tl)),
                        DropdownMenuItem(value: 1, child: Text("1 screen".tl)),
                        DropdownMenuItem(value: 2, child: Text("2 screens".tl)),
                        DropdownMenuItem(value: 3, child: Text("3 screens".tl)),
                      ],
                    ),
                  ),
                ),
              if (appdata.settings['quickNavEnabled'] != false)
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Prefetch amount".tl),
                    subtitle: Text(
                      "Continuous mode: keep at least N+1 screens of content loaded below; Paging mode: prefetch upcoming N pages. Image sources with rate limits may throttle requests, 1 recommended."
                          .tl,
                    ),
                    trailing: DropdownButton<int>(
                      value:
                          switch (appdata.settings['quickNavPrefetchPages']) {
                            1 => 1,
                            2 => 2,
                            3 => 3,
                            _ => 0,
                          },
                      onChanged: (value) {
                        if (value != null) {
                          appdata.settings['quickNavPrefetchPages'] = value;
                          appdata.saveData();
                          setState(() {});
                        }
                      },
                      items: [
                        DropdownMenuItem(value: 0, child: Text("Off".tl)),
                        DropdownMenuItem(value: 1, child: Text("1 page".tl)),
                        DropdownMenuItem(value: 2, child: Text("2 pages".tl)),
                        DropdownMenuItem(value: 3, child: Text("3 pages".tl)),
                      ],
                    ),
                  ),
                ),
              // --- Navigation Bar Top Status Settings ---
              _SwitchSetting(
                title: "Navigation bar top time".tl,
                settingKey: "navStatusShowTime",
              ).toSliver(),
              if (appdata.settings['navStatusShowTime'] != false)
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Time refresh rate".tl),
                    subtitle: Text(
                      switch (appdata.settings['navStatusTimeRefreshMode']) {
                        'second' => "Every second (High precision)".tl,
                        'fiveMinute' => "Every 5 minutes (Power save)".tl,
                        _ => "Every minute (Balanced)".tl,
                      },
                    ),
                    trailing: DropdownButton<String>(
                      value:
                          (appdata.settings['navStatusTimeRefreshMode']
                              as String?) ??
                          'minute',
                      items: [
                        DropdownMenuItem(
                          value: 'minute',
                          child: Text('Every minute (Balanced)'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'second',
                          child: Text('Every second (High precision)'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'fiveMinute',
                          child: Text('Every 5 minutes (Power save)'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        appdata.settings['navStatusTimeRefreshMode'] = value;
                        appdata.settings['navStatusPerformanceProfile'] =
                            'custom';
                        appdata.saveData();
                        SystemStatusService.instance.reconfigureFromSettings();
                        setState(() {});
                      },
                    ),
                  ),
                ),
              _SwitchSetting(
                title: "Navigation bar status button".tl,
                settingKey: "navStatusButtonEnabled",
              ).toSliver(),
              if (appdata.settings['navStatusButtonEnabled'] == true) ...[
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Status button layout".tl),
                    subtitle: Text(
                      switch (appdata.settings['navStatusLayout']) {
                        'horizontal' => "Horizontal (Side by Side)".tl,
                        'vertical' => "Vertical (Top & Bottom)".tl,
                        _ => "Auto".tl,
                      },
                    ),
                    trailing: DropdownButton<String>(
                      value:
                          (appdata.settings['navStatusLayout'] as String?) ??
                          'auto',
                      items: [
                        DropdownMenuItem(value: 'auto', child: Text('Auto'.tl)),
                        DropdownMenuItem(
                          value: 'vertical',
                          child: Text('Vertical'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'horizontal',
                          child: Text('Horizontal'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        appdata.settings['navStatusLayout'] = value;
                        appdata.saveData();
                        setState(() {});
                      },
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Status display mode".tl),
                    subtitle: Text(switch (appdata
                        .settings['navStatusDisplayMode']) {
                      'singleRingBattery' => "Single Ring: Battery Priority".tl,
                      'singleRingDownload' =>
                        "Single Ring: Download Priority".tl,
                      _ => "Dual Ring (Outer Battery + Inner Download)".tl,
                    }),
                    trailing: DropdownButton<String>(
                      value:
                          (appdata.settings['navStatusDisplayMode']
                              as String?) ??
                          'dualRing',
                      items: [
                        DropdownMenuItem(
                          value: 'dualRing',
                          child: Text('Dual Ring'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'singleRingBattery',
                          child: Text('Battery Priority'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'singleRingDownload',
                          child: Text('Download Priority'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        appdata.settings['navStatusDisplayMode'] = value;
                        appdata.saveData();
                        setState(() {});
                      },
                    ),
                  ),
                ),
                if ((appdata.settings['navStatusDisplayMode'] ?? 'dualRing') ==
                    'dualRing')
                  _SwitchSetting(
                    title: "Hide idle inner ring".tl,
                    settingKey: "navStatusHideIdleInnerRing",
                  ).toSliver(),
                _SwitchSetting(
                  title: "Show battery status".tl,
                  settingKey: "navStatusShowBattery",
                ).toSliver(),
                _SwitchSetting(
                  title: "Show charging badge".tl,
                  settingKey: "navStatusShowCharging",
                ).toSliver(),
                _SwitchSetting(
                  title: "Show low battery alert".tl,
                  settingKey: "navStatusShowLowBatteryAlert",
                ).toSliver(),
                _SwitchSetting(
                  title: "Show download status".tl,
                  settingKey: "navStatusShowDownloads",
                ).toSliver(),
                _SwitchSetting(
                  title: "Show download pause and error alerts".tl,
                  settingKey: "navStatusShowDownloadAlerts",
                ).toSliver(),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Performance profile".tl),
                    subtitle: Text(
                      switch (appdata.settings['navStatusPerformanceProfile']) {
                        'staticPowerSave' => "Static / E-Ink Power Save".tl,
                        'responsive' => "High Performance / Realtime".tl,
                        'custom' => "Custom".tl,
                        _ => "Balanced (Recommended)".tl,
                      },
                    ),
                    trailing: DropdownButton<String>(
                      value:
                          (appdata.settings['navStatusPerformanceProfile']
                              as String?) ??
                          'balanced',
                      items: [
                        DropdownMenuItem(
                          value: 'staticPowerSave',
                          child: Text('Static / E-Ink Power Save'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'balanced',
                          child: Text('Balanced (Recommended)'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'responsive',
                          child: Text('High Performance / Realtime'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'custom',
                          child: Text('Custom'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _applyPerformanceProfile(value);
                      },
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Battery monitoring mode".tl),
                    subtitle: Text(
                      switch (appdata.settings['navStatusBatteryListenMode']) {
                        'realtime' => "Realtime system stream".tl,
                        'onVisible' => "When navigation bar is visible".tl,
                        'disabled' => "Disabled".tl,
                        _ => "Periodic (Every 60s)".tl,
                      },
                    ),
                    trailing: DropdownButton<String>(
                      value:
                          (appdata.settings['navStatusBatteryListenMode']
                              as String?) ??
                          'periodic',
                      items: [
                        DropdownMenuItem(
                          value: 'periodic',
                          child: Text('Periodic (Every 60s)'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'realtime',
                          child: Text('Realtime system stream'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'onVisible',
                          child: Text('When navigation bar is visible'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'disabled',
                          child: Text('Disabled'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        appdata.settings['navStatusBatteryListenMode'] = value;
                        appdata.settings['navStatusPerformanceProfile'] =
                            'custom';
                        appdata.saveData();
                        SystemStatusService.instance.reconfigureFromSettings();
                        setState(() {});
                      },
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Download monitoring mode".tl),
                    subtitle: Text(
                      switch (appdata.settings['navStatusDownloadListenMode']) {
                        'onVisible' => "When visible".tl,
                        'disabled' => "Disabled".tl,
                        _ => "Realtime queue listening".tl,
                      },
                    ),
                    trailing: DropdownButton<String>(
                      value:
                          (appdata.settings['navStatusDownloadListenMode']
                              as String?) ??
                          'realtime',
                      items: [
                        DropdownMenuItem(
                          value: 'realtime',
                          child: Text('Realtime queue listening'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'onVisible',
                          child: Text('When visible'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'disabled',
                          child: Text('Disabled'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        appdata.settings['navStatusDownloadListenMode'] = value;
                        appdata.settings['navStatusPerformanceProfile'] =
                            'custom';
                        appdata.saveData();
                        SystemStatusService.instance.reconfigureFromSettings();
                        setState(() {});
                      },
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: ListTile(
                    title: Text("Refresh strategy".tl),
                    subtitle: Text(
                      switch (appdata.settings['navStatusRefreshMode']) {
                        'realtime' => "Every 1% update".tl,
                        'onStateChange' => "Only on critical state changes".tl,
                        _ => "Step Threshold Filtering".tl,
                      },
                    ),
                    trailing: DropdownButton<String>(
                      value:
                          (appdata.settings['navStatusRefreshMode']
                              as String?) ??
                          'threshold',
                      items: [
                        DropdownMenuItem(
                          value: 'threshold',
                          child: Text('Step Threshold Filtering'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'realtime',
                          child: Text('Every 1% update'.tl),
                        ),
                        DropdownMenuItem(
                          value: 'onStateChange',
                          child: Text('Only on critical state changes'.tl),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        appdata.settings['navStatusRefreshMode'] = value;
                        appdata.settings['navStatusPerformanceProfile'] =
                            'custom';
                        appdata.saveData();
                        setState(() {});
                      },
                    ),
                  ),
                ),
                if ((appdata.settings['navStatusRefreshMode'] ?? 'threshold') ==
                    'threshold')
                  SliverToBoxAdapter(
                    child: ListTile(
                      title: Text("Battery step threshold".tl),
                      subtitle: Text(
                        "${appdata.settings['navStatusBatteryStepThreshold'] ?? 2}%",
                      ),
                      trailing: DropdownButton<int>(
                        value:
                            ((appdata.settings['navStatusBatteryStepThreshold']
                                    as num?)
                                ?.toInt() ??
                            2),
                        items: const [
                          DropdownMenuItem(value: 1, child: Text('1%')),
                          DropdownMenuItem(value: 2, child: Text('2%')),
                          DropdownMenuItem(value: 5, child: Text('5%')),
                          DropdownMenuItem(value: 10, child: Text('10%')),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          appdata.settings['navStatusBatteryStepThreshold'] =
                              value;
                          appdata.settings['navStatusPerformanceProfile'] =
                              'custom';
                          appdata.saveData();
                          setState(() {});
                        },
                      ),
                    ),
                  ),
                _SwitchSetting(
                  title: "Enable UI animations".tl,
                  settingKey: "navStatusAnimationEnabled",
                  onChanged: () {
                    appdata.settings['navStatusPerformanceProfile'] = 'custom';
                    setState(() {});
                  },
                ).toSliver(),
                if (appdata.settings['navStatusAnimationEnabled'] != false) ...[
                  _SwitchSetting(
                    title: "Battery move animation".tl,
                    settingKey: "navStatusBatteryMoveAnimation",
                    onChanged: () {
                      appdata.settings['navStatusPerformanceProfile'] =
                          'custom';
                      setState(() {});
                    },
                  ).toSliver(),
                  _SwitchSetting(
                    title: "Ring progress animation".tl,
                    settingKey: "navStatusRingProgressAnimation",
                    onChanged: () {
                      appdata.settings['navStatusPerformanceProfile'] =
                          'custom';
                      setState(() {});
                    },
                  ).toSliver(),
                  _SwitchSetting(
                    title: "Badge fade animation".tl,
                    settingKey: "navStatusBadgeAnimation",
                    onChanged: () {
                      appdata.settings['navStatusPerformanceProfile'] =
                          'custom';
                      setState(() {});
                    },
                  ).toSliver(),
                  _SwitchSetting(
                    title: "Time transition animation".tl,
                    settingKey: "navStatusTimeAnimationEnabled",
                    onChanged: () {
                      appdata.settings['navStatusPerformanceProfile'] =
                          'custom';
                      setState(() {});
                    },
                  ).toSliver(),
                  SliverToBoxAdapter(
                    child: Builder(
                      builder: (context) {
                        const allowedDurations = [150, 200, 250, 300, 500];
                        final rawDuration =
                            (appdata.settings['navStatusAnimationDuration']
                                    as num?)
                                ?.toInt() ??
                            250;
                        final effectiveDuration =
                            allowedDurations.contains(rawDuration)
                            ? rawDuration
                            : allowedDurations.reduce(
                                (a, b) =>
                                    (a - rawDuration).abs() <
                                        (b - rawDuration).abs()
                                    ? a
                                    : b,
                              );
                        return ListTile(
                          title: Text("Animation duration".tl),
                          subtitle: Text("${rawDuration}ms"),
                          trailing: DropdownButton<int>(
                            value: effectiveDuration,
                            items: const [
                              DropdownMenuItem(
                                value: 150,
                                child: Text('150ms'),
                              ),
                              DropdownMenuItem(
                                value: 200,
                                child: Text('200ms'),
                              ),
                              DropdownMenuItem(
                                value: 250,
                                child: Text('250ms'),
                              ),
                              DropdownMenuItem(
                                value: 300,
                                child: Text('300ms'),
                              ),
                              DropdownMenuItem(
                                value: 500,
                                child: Text('500ms'),
                              ),
                            ],
                            onChanged: (value) {
                              if (value == null) return;
                              appdata.settings['navStatusAnimationDuration'] =
                                  value;
                              appdata.settings['navStatusPerformanceProfile'] =
                                  'custom';
                              appdata.saveData();
                              setState(() {});
                            },
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ],
          ],
          if (widget.section == null || widget.section == 'appearance') ...[
            SettingsGroupHeading(title: 'Theme'.tl).toSliver(),
            ..._themeSystemSlivers(),
            ListTile(
              key: const ValueKey('appearance-icon-studio-entry'),
              leading: const Icon(Icons.palette_outlined),
              title: Text('Icon Studio'.tl),
              subtitle: Text('Custom icons'.tl),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => setState(() => _showIconStudio = true),
            ).toSliver(),
            SettingsGroupHeading(title: 'Backgrounds'.tl).toSliver(),
            _SwitchSetting(
              title: "Comic details art background".tl,
              settingKey: "enableComicDetailsArtBackground",
              onChanged: () {
                App.forceRebuild();
              },
            ).toSliver(),
            _SwitchSetting(
              title: "Comic detail background Ken Burns motion".tl,
              subtitle: "Slow zoom and pan, off by default".tl,
              settingKey: "detailKenBurns",
              onChanged: () => setState(() {}),
            ).toSliver(),
            if (appdata.settings['detailKenBurns'] == true) ...[
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("Ken Burns style".tl),
                  trailing: DropdownButton<String>(
                    value: LauncherKenBurnsStyle.fromString(
                      appdata.settings['detailKenBurnsStyle'],
                    ).toValue(),
                    items: [
                      for (final style in LauncherKenBurnsStyle.values)
                        DropdownMenuItem(
                          value: style.toValue(),
                          child: Text(style.name),
                        ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      appdata.settings['detailKenBurnsStyle'] = value;
                      appdata.saveData();
                      setState(() {});
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ListTile(
                  title: Text("Ken Burns speed".tl),
                  trailing: DropdownButton<String>(
                    value: LauncherKenBurnsSpeed.fromString(
                      appdata.settings['detailKenBurnsSpeed'],
                    ).toValue(),
                    items: [
                      for (final speed in LauncherKenBurnsSpeed.values)
                        DropdownMenuItem(
                          value: speed.toValue(),
                          child: Text('${speed.name} (${speed.seconds}s)'),
                        ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      appdata.settings['detailKenBurnsSpeed'] = value;
                      appdata.saveData();
                      setState(() {});
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SwitchListTile(
                  title: Text("Ken Burns breathing zoom".tl),
                  subtitle: Text(
                    "Off: pan only at constant scale, no zoom in/out".tl,
                  ),
                  value: appdata.settings['detailKenBurnsBreathing'] != false,
                  onChanged: (v) {
                    appdata.settings['detailKenBurnsBreathing'] = v;
                    appdata.saveData();
                    setState(() {});
                  },
                ),
              ),
            ],
          ],
        ],
      ],
    );
  }
}

class TabIdleThresholdDialog extends StatefulWidget {
  const TabIdleThresholdDialog({super.key});

  @override
  State<TabIdleThresholdDialog> createState() => _TabIdleThresholdDialogState();
}

class _TabIdleThresholdDialogState extends State<TabIdleThresholdDialog> {
  late final TextEditingController _controller;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: '${appdata.settings.tabIdleThresholdDays}',
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    final parsed = RegExp(r'^[0-9]+$').hasMatch(text)
        ? int.tryParse(text)
        : null;
    if (parsed == null || parsed < 1 || parsed > 365) {
      setState(() => _errorText = 'Enter a whole number from 1 to 365'.tl);
      return;
    }
    Navigator.pop(context, parsed);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text("Idle tab threshold (days)".tl),
      content: TextField(
        key: const ValueKey('tab_idle_threshold_input'),
        controller: _controller,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(hintText: '1-365', errorText: _errorText),
        onChanged: (_) {
          if (_errorText != null) setState(() => _errorText = null);
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text("Cancel".tl),
        ),
        TextButton(onPressed: _submit, child: Text("OK".tl)),
      ],
    );
  }
}

class TabIdleThresholdSettingTile extends StatefulWidget {
  const TabIdleThresholdSettingTile({super.key, this.enabled = true});

  final bool enabled;

  @override
  State<TabIdleThresholdSettingTile> createState() =>
      _TabIdleThresholdSettingTileState();
}

class _TabIdleThresholdSettingTileState
    extends State<TabIdleThresholdSettingTile> {
  @override
  Widget build(BuildContext context) {
    return ListTile(
      key: const ValueKey('tab_idle_threshold_tile'),
      enabled: widget.enabled,
      title: Text("Idle tab threshold (days)".tl),
      subtitle: Text("${appdata.settings.tabIdleThresholdDays}"),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        final value = await showDialog<int>(
          context: context,
          builder: (context) => const TabIdleThresholdDialog(),
        );
        if (value == null) return;
        appdata.settings['tabIdleThresholdDays'] = value;
        appdata.saveData();
        if (!mounted) return;
        setState(() {});
      },
    );
  }
}
