part of 'settings_page.dart';


class ReaderSettings extends StatefulWidget {
  const ReaderSettings({
    super.key,
    this.onChanged,
    this.comicId,
    this.comicSource,
    this.useSectionNavigation = false,
    this.initialSection,
    this.chainIndex = false,
  });

  final void Function(String key)? onChanged;
  final String? comicId;
  final String? comicSource;

  /// In-sidebar (width 400) / settings-page L2 section navigation with
  /// back + breadcrumb. Flat grouped form otherwise; same components
  /// and keys either way.
  final bool useSectionNavigation;
  final String? initialSection;
  /// Sidebar host: index bottom chains into detailed sections.
  final bool chainIndex;

  @override
  State<ReaderSettings> createState() => _ReaderSettingsState();
}

class _ReaderSettingsState extends State<ReaderSettings> {
  bool _isChapterCommentsAtEndSupported() {
    String? readerMode;
    bool? showChapterComments;

    if (widget.comicId != null &&
        widget.comicSource != null &&
        appdata.settings.isComicSpecificSettingsEnabled(
          widget.comicId,
          widget.comicSource,
        )) {
      readerMode = appdata.settings.getReaderSetting(
        widget.comicId!,
        widget.comicSource!,
        'readerMode',
      );
      showChapterComments = appdata.settings.getReaderSetting(
        widget.comicId!,
        widget.comicSource!,
        'showChapterComments',
      );
    } else {
      readerMode = appdata.settings['readerMode'] as String?;
      showChapterComments = appdata.settings['showChapterComments'] as bool?;
    }

    // Must have showChapterComments enabled and be in gallery mode
    if (showChapterComments != true) return false;

    return readerMode == 'galleryLeftToRight' ||
        readerMode == 'galleryRightToLeft';
  }

  void _onShowChapterCommentsChanged() {
    // When showChapterComments is turned off, also turn off showChapterCommentsAtEnd
    bool? showChapterComments;

    if (widget.comicId != null &&
        widget.comicSource != null &&
        appdata.settings.isComicSpecificSettingsEnabled(
          widget.comicId,
          widget.comicSource,
        )) {
      showChapterComments = appdata.settings.getReaderSetting(
        widget.comicId!,
        widget.comicSource!,
        'showChapterComments',
      );
      if (showChapterComments != true) {
        appdata.settings.setReaderSetting(
          widget.comicId!,
          widget.comicSource!,
          'showChapterCommentsAtEnd',
          false,
        );
      }
    } else {
      showChapterComments = appdata.settings['showChapterComments'] as bool?;
      if (showChapterComments != true) {
        appdata.settings['showChapterCommentsAtEnd'] = false;
      }
    }

    setState(() {});
    widget.onChanged?.call("showChapterComments");
  }

  dynamic _readSetting(String key) {
    if (widget.comicId != null &&
        widget.comicSource != null &&
        appdata.settings.isComicSpecificSettingsEnabled(
          widget.comicId,
          widget.comicSource,
        )) {
      return appdata.settings.getReaderSetting(
        widget.comicId!,
        widget.comicSource!,
        key,
      );
    }
    if (appdata.settings.isDeviceSpecificSettingsEnabled()) {
      return appdata.settings.getDeviceReaderSetting(key);
    }
    return appdata.settings[key];
  }

  int _readIntSetting(String key, int fallback) {
    final val = _readSetting(key);
    return val is num ? val.toInt() : fallback;
  }

  double _readDoubleSetting(String key, double fallback) {
    final val = _readSetting(key);
    return val is num && val.isFinite ? val.toDouble() : fallback;
  }

  void _writeSetting(String key, dynamic value) {
    final comicId = widget.comicId;
    final sourceKey = widget.comicSource;
    final isComicSpecific =
        comicId != null &&
        sourceKey != null &&
        appdata.settings.isComicSpecificSettingsEnabled(comicId, sourceKey);
    final isDeviceSpecific =
        !isComicSpecific && appdata.settings.isDeviceSpecificSettingsEnabled();
    if (isComicSpecific) {
      appdata.settings.setReaderSetting(comicId, sourceKey, key, value);
    } else if (isDeviceSpecific) {
      appdata.settings.setDeviceReaderSetting(key, value);
    } else {
      appdata.settings[key] = value;
    }
    appdata.saveData();
  }

  bool get _scopedWrite => _isEnabledSpecific || _useDevice;

  bool _hasNullableOverride(String key) => _isEnabledSpecific
      ? appdata.settings.hasComicReaderSettingOverride(
          widget.comicId!,
          widget.comicSource!,
          key,
        )
      : _useDevice
      ? appdata.settings.hasDeviceReaderSettingOverride(key)
      : false;

  /// -2 = inherit (scoped, no override), otherwise [valueCode].
  int _nullableCode(String key, int valueCode) =>
      (_scopedWrite && !_hasNullableOverride(key)) ? -2 : valueCode;

  Map<int, String> _nullableOptions(Map<int, String> base) => {
    if (_scopedWrite) -2: 'Inherit'.tl,
    ...base,
  };

  void _writeOcrNullable(
    String key, {
    required bool inherit,
    required bool system,
    dynamic value,
  }) {
    if (inherit) {
      if (_isEnabledSpecific) {
        appdata.settings.removeComicReaderSetting(
          widget.comicId!,
          widget.comicSource!,
          key,
        );
      } else if (_useDevice) {
        appdata.settings.removeDeviceReaderSetting(key);
      } else {
        appdata.settings[key] = null;
      }
      appdata.saveData();
    } else if (system) {
      _writeSetting(
        key,
        _scopedWrite ? Settings.ocrSystemDefaultSentinel : null,
      );
    } else {
      _writeSetting(key, value);
    }
  }

  String? _section;
  bool _sectionStartBottom = false;
  bool _ocrExpanded = false;
  bool _collabExpanded = false;

  @override
  void initState() {
    super.initState();
    _section = widget.initialSection;
  }

  bool get _isEnabledSpecific =>
      widget.comicId != null &&
      appdata.settings.isComicSpecificSettingsEnabled(
        widget.comicId,
        widget.comicSource,
      );

  bool get _useDevice =>
      !_isEnabledSpecific && appdata.settings.isDeviceSpecificSettingsEnabled();

  List<Widget> _scopeSlivers(BuildContext context) {
    final comicId = widget.comicId;
    final sourceKey = widget.comicSource;
    final key = "$comicId@$sourceKey";
    final isEnabledSpecificSettings = _isEnabledSpecific;
    final useDeviceSpecificSettings = _useDevice;
    return [
      if (comicId != null && sourceKey != null)
        SliverMainAxisGroup(
          slivers: [
            SwitchListTile(
              title: Text("Enable comic specific settings".tl),
              value: isEnabledSpecificSettings,
              onChanged: (b) async {
                setState(() {
                  appdata.settings.setEnabledComicSpecificSettings(
                    comicId,
                    sourceKey,
                    b,
                  );
                });
                await appdata.saveData();
                widget.onChanged?.call("comicSpecificSettings");
              },
            ).toSliver(),
            if (appdata.settings.hasAnyComicReaderSettings(comicId, sourceKey))
              Center(
                child: TextButton(
                  key: const ValueKey('reader-clear-comic-settings'),
                  onPressed: () async {
                    setState(() {
                      appdata.settings
                          .clearComicReaderSettingsPreservingPageFilter(key);
                    });
                    await appdata.saveData();
                    widget.onChanged?.call("comicSpecificSettings");
                  },
                  child: Text(
                    "Clear specific reader settings for this comic".tl,
                  ),
                ),
              ).toSliver(),
            Divider().toSliver(),
          ],
        ),
      if (comicId == null)
        SliverMainAxisGroup(
          slivers: [
            SwitchListTile(
              title: Text("Enable device specific settings".tl),
              value: useDeviceSpecificSettings,
              onChanged: (b) async {
                setState(() {
                  appdata.settings.setEnabledDeviceSpecificSettings(b);
                });
                await appdata.saveData();
              },
            ).toSliver(),
            if (appdata.settings.hasAnyDeviceReaderSettings())
              Center(
                child: TextButton(
                  onPressed: () {
                    setState(() {
                      appdata.settings.resetDeviceReaderSettings();
                    });
                    appdata.saveData();
                  },
                  child: Text(
                    "Clear specific reader settings for this device".tl,
                  ),
                ),
              ).toSliver(),
            Divider().toSliver(),
          ],
        ),
    ];
  }

  List<Widget> _sectionSlivers(BuildContext context, String section,
      {bool expandedIndex = false}) {
    final isEnabledSpecificSettings = _isEnabledSpecific;
    final useDeviceSpecificSettings = _useDevice;
    switch (section) {
      case 'reading':
        return [
          if (!expandedIndex) ...[
          _SwitchSetting(
            title: "Tap to turn Pages".tl,
            settingKey: "enableTapToTurnPages",
            onChanged: () {
              widget.onChanged?.call("enableTapToTurnPages");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          _SwitchSetting(
            title: "Reverse tap to turn Pages".tl,
            settingKey: "reverseTapToTurnPages",
            onChanged: () {
              widget.onChanged?.call("reverseTapToTurnPages");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          _SwitchSetting(
            title: "Page animation".tl,
            settingKey: "enablePageAnimation",
            onChanged: () {
              widget.onChanged?.call("enablePageAnimation");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SelectSetting(
            title: "Reading mode".tl,
            settingKey: "readerMode",
            optionTranslation: {
              "galleryLeftToRight": "Gallery (Left to Right)".tl,
              "galleryRightToLeft": "Gallery (Right to Left)".tl,
              "galleryTopToBottom": "Gallery (Top to Bottom)".tl,
              "continuousLeftToRight": "Continuous (Left to Right)".tl,
              "continuousRightToLeft": "Continuous (Right to Left)".tl,
              "continuousTopToBottom": "Continuous (Top to Bottom)".tl,
            },
            onChanged: () {
              setState(() {});
              var readerMode = _readSetting('readerMode') as String?;
              if (readerMode?.toLowerCase().startsWith('continuous') ?? false) {
                _writeSetting('readerScreenPicNumberForLandscape', 1);
                widget.onChanged?.call('readerScreenPicNumberForLandscape');
                _writeSetting('readerScreenPicNumberForPortrait', 1);
                widget.onChanged?.call('readerScreenPicNumberForPortrait');
              }
              widget.onChanged?.call("readerMode");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          ],
          _SliderSetting(
            title: "Auto page turning interval".tl,
            settingsIndex: "autoPageTurningInterval",
            interval: 1,
            min: 1,
            max: 20,
            onChanged: () {
              setState(() {});
              widget.onChanged?.call("autoPageTurningInterval");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          _SwitchSetting(
            title: "Continuous chapter transition".tl,
            settingKey: "continuousChapterTransition",
            onChanged: () {
              widget.onChanged?.call("continuousChapterTransition");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          if (App.isAndroid)
            _SwitchSetting(
              title: 'Turn page by volume keys'.tl,
              settingKey: 'enableTurnPageByVolumeKey',
              onChanged: () {
                widget.onChanged?.call('enableTurnPageByVolumeKey');
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
          _SwitchSetting(
            title: "Show Chapter Comments".tl,
            settingKey: "showChapterComments",
            onChanged: _onShowChapterCommentsChanged,
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SliverAnimatedVisibility(
            visible: _isChapterCommentsAtEndSupported(),
            child: _SwitchSetting(
              title: "Show Comments at Chapter End".tl,
              settingKey: "showChapterCommentsAtEnd",
              onChanged: () {
                widget.onChanged?.call("showChapterCommentsAtEnd");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
        ];
      case 'layout':
        return [
          if (!expandedIndex) ...[
          SliverAnimatedVisibility(
            visible: (_readSetting('readerMode') as String? ?? '').startsWith(
              'gallery',
            ),
            child: _SliderSetting(
              title:
                  "The number of pic in screen for landscape (Only Gallery Mode)"
                      .tl,
              settingsIndex: "readerScreenPicNumberForLandscape",
              interval: 1,
              min: 1,
              max: 5,
              onChanged: () {
                setState(() {});
                widget.onChanged?.call("readerScreenPicNumberForLandscape");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          SliverAnimatedVisibility(
            visible: (_readSetting('readerMode') as String? ?? '').startsWith(
              'gallery',
            ),
            child: _SliderSetting(
              title:
                  "The number of pic in screen for portrait (Only Gallery Mode)"
                      .tl,
              settingsIndex: "readerScreenPicNumberForPortrait",
              interval: 1,
              min: 1,
              max: 5,
              onChanged: () {
                widget.onChanged?.call("readerScreenPicNumberForPortrait");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          SliverAnimatedVisibility(
            visible:
                (_readSetting('readerMode') as String? ?? '').startsWith(
                  'gallery',
                ) &&
                (_readIntSetting('readerScreenPicNumberForLandscape', 1) > 1 ||
                    _readIntSetting('readerScreenPicNumberForPortrait', 1) > 1),
            child: _SwitchSetting(
              title: "Show single image on first page".tl,
              settingKey: "showSingleImageOnFirstPage",
              onChanged: () {
                widget.onChanged?.call("showSingleImageOnFirstPage");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          ],
          _SpreadIntSelectSetting(
            title: "Auto split double page".tl,
            value: _readIntSetting("spreadSplitStrategy", 0),
            options: {
              0: "Off (Original)".tl,
              1: "Fixed Ratio Split".tl,
              2: "Vertical Anchor Split".tl,
              3: "Smart Split".tl,
            },
            onSelected: (value) {
              setState(() {
                _writeSetting("spreadSplitStrategy", value);
              });
              widget.onChanged?.call("spreadSplitStrategy");
            },
          ).toSliver(),
          SliverAnimatedVisibility(
            visible: _readIntSetting("spreadSplitStrategy", 0) != 0,
            child: _SpreadIntSelectSetting(
              title: "Split reading order".tl,
              value: _readIntSetting("spreadSplitOrder", 0),
              options: {
                0: "Auto".tl,
                1: "Right to Left".tl,
                2: "Left to Right".tl,
              },
              onSelected: (value) {
                setState(() {
                  _writeSetting("spreadSplitOrder", value);
                });
                widget.onChanged?.call("spreadSplitOrder");
              },
            ),
          ),
          SliverAnimatedVisibility(
            visible: _readIntSetting("spreadSplitStrategy", 0) == 1,
            child: _SpreadOffsetSliderSetting(
              title: "Split seam offset".tl,
              value: _readDoubleSetting(
                "spreadSplitOffset",
                0.0,
              ).clamp(-0.15, 0.15),
              onChanged: (value) {
                setState(() {
                  _writeSetting("spreadSplitOffset", value);
                });
                widget.onChanged?.call("spreadSplitOffset");
              },
            ),
          ),
          SliverAnimatedVisibility(
            visible: _readIntSetting("spreadSplitStrategy", 0) != 0,
            child: _SpreadInsetSliderSetting(
              title: "Left inner inset".tl,
              value: _readDoubleSetting(
                "spreadSplitLeftInset",
                0.0,
              ).clamp(0.0, 0.05),
              onChanged: (value) {
                setState(() {
                  _writeSetting("spreadSplitLeftInset", value);
                });
                widget.onChanged?.call("spreadSplitLeftInset");
              },
            ),
          ),
          SliverAnimatedVisibility(
            visible: _readIntSetting("spreadSplitStrategy", 0) != 0,
            child: _SpreadInsetSliderSetting(
              title: "Right inner inset".tl,
              value: _readDoubleSetting(
                "spreadSplitRightInset",
                0.0,
              ).clamp(0.0, 0.05),
              onChanged: (value) {
                setState(() {
                  _writeSetting("spreadSplitRightInset", value);
                });
                widget.onChanged?.call("spreadSplitRightInset");
              },
            ),
          ),
          SliverAnimatedVisibility(
            visible: (_readSetting('readerMode') as String? ?? '').startsWith(
              'continuous',
            ),
            child: _SliderSetting(
              title: "Mouse scroll speed".tl,
              settingsIndex: "readerScrollSpeed",
              interval: 0.1,
              min: 0.5,
              max: 3,
              onChanged: () {
                widget.onChanged?.call("readerScrollSpeed");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          _SwitchSetting(
            title: 'Limit image width'.tl,
            subtitle: 'When using Continuous(Top to Bottom) mode'.tl,
            settingKey: 'limitImageWidth',
            onChanged: () {
              widget.onChanged?.call('limitImageWidth');
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SliverToBoxAdapter(
            child: ExpansionTile(
              title: Text('Not effective (compatibility only)'.tl),
              children: [
                _SwitchSetting(
                  title: "Align page margins".tl,
                  subtitle: "Not effective (compatibility only)".tl,
                  settingKey: "enableMarginAlign",
                  onChanged: () {
                    widget.onChanged?.call("enableMarginAlign");
                  },
                  comicId: isEnabledSpecificSettings ? widget.comicId : null,
                  comicSource: isEnabledSpecificSettings
                      ? widget.comicSource
                      : null,
                  useDeviceSettings: useDeviceSpecificSettings,
                ),
              ],
            ),
          ),
        ];
      case 'gesture':
        return [
          for (final tile in gestureButtonSettingTiles(
            onChanged: () => setState(() {}),
          ))
            tile.toSliver(),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: const SettingSyncBadge(
                  settingKey: 'gestureButtonsPrefs',
                ),
              ),
            ),
          ),
          _SwitchSetting(
            title: 'Double tap to zoom'.tl,
            settingKey: 'enableDoubleTapToZoom',
            onChanged: () {
              setState(() {});
              widget.onChanged?.call('enableDoubleTapToZoom');
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          _SwitchSetting(
            title: 'Long press to zoom'.tl,
            settingKey: 'enableLongPressToZoom',
            onChanged: () {
              setState(() {});
              widget.onChanged?.call('enableLongPressToZoom');
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SliverAnimatedVisibility(
            visible: _readSetting('enableLongPressToZoom') == true,
            child: SelectSetting(
              title: "Long press zoom position".tl,
              settingKey: "longPressZoomPosition",
              optionTranslation: {
                "press": "Press position".tl,
                "center": "Screen center".tl,
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          SelectSetting(
            title: "Quick collect image".tl,
            settingKey: "quickCollectImage",
            optionTranslation: {
              "No": "Not enable".tl,
              "DoubleTap": "Double Tap".tl,
              "Swipe": "Swipe".tl,
            },
            onChanged: () {
              widget.onChanged?.call("quickCollectImage");
            },
            help:
                "On the image browsing page, you can quickly collect images by sliding horizontally or vertically according to your reading mode"
                    .tl,
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
        ];
      case 'display':
        return [
          // Background fill first: badge tiles are long and buried it.
          _SpreadIntSelectSetting(
            title: "Reader background color".tl,
            value: _readIntSetting("readerBackgroundMode", 0),
            options: {
              0: "Off (Theme default)".tl,
              1: "Follow current page".tl,
              2: "Unified chapter paper".tl,
            },
            onSelected: (value) {
              setState(() {
                _writeSetting("readerBackgroundMode", value);
              });
              widget.onChanged?.call("readerBackgroundMode");
            },
          ).toSliver(),
          _SwitchSetting(
            title: "Show system status bar".tl,
            settingKey: "showSystemStatusBar",
            onChanged: () {
              widget.onChanged?.call("showSystemStatusBar");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          for (final tile in readerBadgeSettingTiles(
            onChanged: () => setState(() {}),
          ))
            tile.toSliver(),
        ];
      case 'image':
        return [
          _CallbackSetting(
            title: "Custom Image Processing".tl,
            callback: () {
              if (widget.useSectionNavigation) {
                setState(() => _section = 'customImage');
              } else {
                context.to(() => const _CustomImageProcessing());
              }
            },
            actionTitle: "Edit".tl,
          ).toSliver(),
          // Expanded index already shows preload in the reading-mode
          // group; a second same-key slider here displayed stale.
          if (!expandedIndex)
            _SliderSetting(
            title: "Number of images preloaded".tl,
            settingsIndex: "preloadImageCount",
            interval: 1,
            min: 1,
            max: 16,
            onChanged: () {
              widget.onChanged?.call("preloadImageCount");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          Builder(
            builder: (context) {
              final recipe = ImageProcessingRecipe.fromJson(
                _readSetting("imageProcessingRecipe"),
              );
              final capability = appdata.settings.getProcessingCapabilityTier();
              final resolved = resolveEffectiveRecipe(
                recipe,
                capability,
                recipe.qualityTier,
                recipe.allowExceedCapability,
                isLocalExecution: true,
              );
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    title: Text("Image Processing Engine".tl),
                    subtitle: Text(
                      recipe.enabled ? "Enabled".tl : "Disabled".tl,
                    ),
                    trailing: TextButton(
                      onPressed: () async {
                        final current = ImageProcessingRecipe.fromJson(
                          _readSetting("imageProcessingRecipe"),
                        );
                        await Navigator.of(context).push<ImageProcessingRecipe>(
                          MaterialPageRoute(
                            builder: (_) => ImageProcessingPreviewPage(
                              initialRecipe: current,
                              initialCapabilityTier: appdata.settings
                                  .getProcessingCapabilityTier(),
                              onCapabilityTierChanged: (tier) {
                                appdata.settings.setProcessingCapabilityTier(
                                  tier,
                                );
                                appdata.saveData();
                                if (mounted) setState(() {});
                                widget.onChanged?.call(
                                  "processingCapabilityTier",
                                );
                              },
                              collabButtonBuilder: (btnContext) =>
                                  TextButton.icon(
                                    onPressed: () => CollabSettingsDialog.show(
                                      btnContext,
                                      comicId: widget.comicId,
                                      sourceKey: widget.comicSource,
                                      onConfigChanged: (k) {
                                        if (mounted) setState(() {});
                                        widget.onChanged?.call(k);
                                      },
                                    ),
                                    icon: const Icon(Icons.lan_outlined),
                                    label: Text('LAN Collab'.tl),
                                  ),
                              onSaveRecipe: (updated) {
                                setState(() {
                                  _writeSetting(
                                    "imageProcessingRecipe",
                                    updated.toJson(),
                                  );
                                });
                                CollabServer.instance.updateActiveRecipe(
                                  updated,
                                );
                                widget.onChanged?.call("imageProcessingRecipe");
                              },
                            ),
                          ),
                        );
                      },
                      child: Text("Preview & Tune".tl),
                    ),
                  ),
                  _SpreadIntSelectSetting(
                    title: "Device Capability Tier".tl,
                    subtitle:
                        '${appdata.settings.isProcessingCapabilityTierAuto ? 'Auto (platform default)'.tl : translateCostTierLabel(capability)} · ${'Resolved'.tl}: ${translateCostTierLabel(capability)}',
                    value: appdata.settings.isProcessingCapabilityTierAuto
                        ? -1
                        : capability.index,
                    options: {
                      -1: 'Auto (platform default)'.tl,
                      for (final t in kSelectableProcessingTiers)
                        t.index: translateCostTierLabel(t),
                    },
                    onSelected: (value) {
                      if (value == -1) {
                        setState(() {
                          appdata.settings.setProcessingCapabilityTier(null);
                          appdata.saveData();
                        });
                        widget.onChanged?.call("processingCapabilityTier");
                        return;
                      }
                      final nextCap = AlgorithmCostTier
                          .values[value.clamp(0, AlgorithmCostTier.fine.index)];
                      setState(() {
                        appdata.settings.setProcessingCapabilityTier(nextCap);
                        if (recipe.qualityTier.rank <= nextCap.rank &&
                            recipe.allowExceedCapability) {
                          final cleaned = recipe.copyWith(
                            allowExceedCapability: false,
                          );
                          _writeSetting(
                            "imageProcessingRecipe",
                            cleaned.toJson(),
                          );
                          CollabServer.instance.updateActiveRecipe(cleaned);
                        } else {
                          appdata.saveData();
                        }
                      });
                      widget.onChanged?.call("processingCapabilityTier");
                    },
                  ),
                  _SpreadIntSelectSetting(
                    title: "Processing Quality Tier".tl,
                    value: recipe.qualityTier.index,
                    options: {
                      for (final t in kSelectableProcessingTiers)
                        t.index: translateCostTierLabel(t),
                    },
                    onSelected: (value) async {
                      final nextQuality = AlgorithmCostTier
                          .values[value.clamp(0, AlgorithmCostTier.fine.index)];
                      final exceed = nextQuality.rank > capability.rank;
                      if (exceed) {
                        final confirmed =
                            await confirmExceedCapabilityTierDialog(context);
                        if (!mounted || !confirmed) return;
                      }
                      final updated = recipe.copyWith(
                        qualityTier: nextQuality,
                        allowExceedCapability: exceed,
                      );
                      setState(() {
                        _writeSetting(
                          "imageProcessingRecipe",
                          updated.toJson(),
                        );
                      });
                      CollabServer.instance.updateActiveRecipe(updated);
                      widget.onChanged?.call("imageProcessingRecipe");
                    },
                  ),
                  ListTile(
                    title: Text("Last Processing Time".tl),
                    trailing: Text(
                      formatLastProcessingTimeLabel(
                        ImageProcessingEngine.instance.lastProcessingElapsedMs,
                      ),
                    ),
                  ),
                  if (resolved.isTierClamped)
                    ListTile(
                      leading: const Icon(Icons.info_outline),
                      title: Text(formatEffectiveTierClampedMessage(resolved)),
                    ),
                  if (recipe.ditherAlgorithm ==
                          DitherAlgorithm.blueNoise64x64 ||
                      resolved.actualAlgorithm ==
                          DitherAlgorithm.blueNoise64x64)
                    ListTile(
                      leading: const Icon(Icons.warning_amber_rounded),
                      subtitle: Text(
                        'Experimental: Blue noise combined with other settings may not produce expected results (for example, when limited by tier or scaled on display). Switch to another dithering algorithm if issues occur.'
                            .tl,
                      ),
                    ),
                ],
              );
            },
          ).toSliver(),
          _SpreadIntSelectSetting(
            title: "Processing Execution Mode".tl,
            value: ProcessingExecutionMode.fromWireName(
              _readSetting("processingExecutionMode"),
            ).index,
            options: {
              ProcessingExecutionMode.localOnly.index: "Local Standalone".tl,
              ProcessingExecutionMode.remoteAssisted.index:
                  "LAN Server Assisted (Auto Fallback)".tl,
              ProcessingExecutionMode.hybrid.index: "Hybrid Mode".tl,
            },
            onSelected: (value) {
              final mode =
                  ProcessingExecutionMode.values[value.clamp(
                    0,
                    ProcessingExecutionMode.values.length - 1,
                  )];
              setState(() {
                _writeSetting("processingExecutionMode", mode.wireName);
              });
              widget.onChanged?.call("processingExecutionMode");
            },
          ).toSliver(),
        ];
      case 'ocr':
        return [
          _SpreadStringSelectSetting(
            title: "Auto-recognize OCR on page view".tl,
            value: appdata.settings
                .getOcrAutoRecognizeMode(
                  comicId: isEnabledSpecificSettings ? widget.comicId : null,
                  sourceKey: isEnabledSpecificSettings
                      ? widget.comicSource
                      : null,
                )
                .wireName,
            options: {
              OcrAutoRecognizeMode.off.wireName: "Off (Manual only)".tl,
              OcrAutoRecognizeMode.visibleOnly.wireName:
                  "Current visible pages".tl,
              OcrAutoRecognizeMode.visibleAndPreload.wireName:
                  "Current visible + preloaded pages".tl,
            },
            onSelected: (value) {
              setState(() {
                appdata.settings.setOcrAutoRecognizeMode(
                  OcrAutoRecognizeMode.fromWireName(value),
                  comicId: isEnabledSpecificSettings ? widget.comicId : null,
                  sourceKey: isEnabledSpecificSettings
                      ? widget.comicSource
                      : null,
                  useDeviceSettings: useDeviceSpecificSettings,
                );
              });
              appdata.saveData();
              widget.onChanged?.call("ocrAutoRecognizeMode");
            },
          ).toSliver(),
          SelectSetting(
            title: "OCR Source Language".tl,
            settingKey: "ocrSourceLanguage",
            optionTranslation: const {
              'en-US': 'English (en-US)',
              'ja-JP': 'Japanese (ja-JP)',
              'zh-Hans': 'Chinese Simplified (zh-Hans)',
              'zh-Hant': 'Chinese Traditional (zh-Hant)',
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
            onChanged: () {
              notifyOcrOverlayChanged();
              widget.onChanged?.call("ocrSourceLanguage");
            },
          ).toSliver(),
          _SwitchSetting(
            title: "OCR Language Correction".tl,
            settingKey: "ocrUsesLanguageCorrection",
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
            onChanged: () {
              notifyOcrOverlayChanged();
              widget.onChanged?.call("ocrUsesLanguageCorrection");
            },
          ).toSliver(),
          _SpreadIntSelectSetting(
            title: "OCR Overlay".tl,
            value: _readIntSetting("ocrOverlayMode", 0),
            options: {
              0: "Hidden".tl,
              1: "Outline".tl,
              2: "Outline + translucent background".tl,
            },
            onSelected: (value) async {
              await writeEffectiveOcrOverlayMode(
                isEnabledSpecificSettings ? widget.comicId : null,
                isEnabledSpecificSettings ? widget.comicSource : null,
                value,
              );
              if (mounted) setState(() {});
              widget.onChanged?.call("ocrOverlayMode");
            },
          ).toSliver(),
          SwitchListTile(
            title: Text("Show translation coverage regions".tl),
            value: readShowTranslationCoverageRegions(),
            onChanged: (enabled) async {
              await writeShowTranslationCoverageRegions(enabled);
              if (mounted) setState(() {});
              widget.onChanged?.call("showTranslationCoverageRegions");
            },
          ).toSliver(),
          _SpreadIntSelectSetting(
            title: "Translation Text Orientation".tl,
            value: _readIntSetting("translationTextOrientationMode", 0),
            options: {
              0: "Auto".tl,
              1: "Force Horizontal".tl,
              2: "Force Vertical".tl,
            },
            onSelected: (value) async {
              await writeTranslationTextOrientationMode(
                isEnabledSpecificSettings ? widget.comicId : null,
                isEnabledSpecificSettings ? widget.comicSource : null,
                value,
              );
              if (mounted) setState(() {});
              widget.onChanged?.call("translationTextOrientationMode");
            },
          ).toSliver(),
          _SwitchSetting(
            title: "OCR Debug Mode".tl,
            settingKey: "ocrDebugMode",
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
            onChanged: () {
              widget.onChanged?.call("ocrDebugMode");
            },
          ).toSliver(),
          SliverAnimatedVisibility(
            visible: _readSetting('ocrDebugMode') == true,
            child: _SwitchSetting(
              title: "OCR Debug Include Raw Text".tl,
              settingKey: "ocrDebugIncludeText",
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
              onChanged: () {
                widget.onChanged?.call("ocrDebugIncludeText");
              },
            ),
          ),
          _OcrLanguageSetting(
            title: 'OCR Recognition Languages'.tl,
            current: (() {
              final raw = _readSetting('ocrRecognitionLanguages');
              if (raw is! List) return const <String>[];
              return normalizeOcrRecognitionLanguages(
                raw,
                _readSetting('ocrSourceLanguage')?.toString() ?? '',
              );
            })(),
            onChanged: (languages) {
              setState(() {
                _writeSetting('ocrRecognitionLanguages', languages);
              });
              notifyOcrOverlayChanged();
              widget.onChanged?.call('ocrRecognitionLanguages');
            },
          ).toSliver(),
          _SpreadStringSelectSetting(
            title: 'OCR Recognition Level'.tl,
            value: normalizeOcrRecognitionLevel(
              _readSetting('ocrRecognitionLevel')?.toString() ?? 'accurate',
            ),
            options: {'accurate': 'Accurate'.tl, 'fast': 'Fast'.tl},
            onSelected: (value) {
              setState(() {
                _writeSetting('ocrRecognitionLevel', value);
              });
              notifyOcrOverlayChanged();
              widget.onChanged?.call('ocrRecognitionLevel');
            },
          ).toSliver(),
          _SwitchSetting(
            title: 'OCR Automatically Detects Language'.tl,
            settingKey: 'ocrAutomaticallyDetectsLanguage',
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
            onChanged: () {
              notifyOcrOverlayChanged();
              widget.onChanged?.call('ocrAutomaticallyDetectsLanguage');
            },
          ).toSliver(),
          _SpreadIntSelectSetting(
            title: 'OCR Minimum Text Height'.tl,
            value: _nullableCode(
              'ocrMinimumTextHeight',
              (() {
                final value = normalizeOcrMinimumTextHeight(
                  _readSetting('ocrMinimumTextHeight'),
                );
                if (value == null) return 0;
                if (value == 0.0) return 1;
                if (value == 0.005) return 2;
                if (value == 0.01) return 3;
                if (value == 0.02) return 4;
                if (value == 0.03) return 5;
                return 0;
              })(),
            ),
            options: _nullableOptions({
              0: 'System default (1/32)',
              1: '0.0 (No minimum filter)',
              2: '0.005',
              3: '0.01',
              4: '0.02',
              5: '0.03',
            }),
            onSelected: (value) {
              const presets = <int, double>{
                1: 0.0,
                2: 0.005,
                3: 0.01,
                4: 0.02,
                5: 0.03,
              };
              setState(() {
                _writeOcrNullable(
                  'ocrMinimumTextHeight',
                  inherit: value == -2,
                  system: value == 0,
                  value: presets[value],
                );
              });
              notifyOcrOverlayChanged();
              widget.onChanged?.call('ocrMinimumTextHeight');
            },
          ).toSliver(),
          _SpreadIntSelectSetting(
            title: 'OCR Region of Interest'.tl,
            value: _nullableCode(
              'ocrRegionOfInterest',
              (() {
                final roi = normalizeOcrRegionOfInterest(
                  _readSetting('ocrRegionOfInterest'),
                );
                if (roi == null) return 0;
                if (roi['x'] == 0.1 &&
                    roi['y'] == 0.1 &&
                    roi['width'] == 0.8 &&
                    roi['height'] == 0.8)
                  return 1;
                if (roi['x'] == 0.05 &&
                    roi['y'] == 0.05 &&
                    roi['width'] == 0.9 &&
                    roi['height'] == 0.9)
                  return 2;
                return 0;
              })(),
            ),
            options: _nullableOptions({
              0: 'System default (full image)',
              1: 'Center 80% (Vision left-bottom origin)',
              2: 'Center 90% (Vision left-bottom origin)',
            }),
            onSelected: (value) {
              setState(() {
                _writeOcrNullable(
                  'ocrRegionOfInterest',
                  inherit: value == -2,
                  system: value == 0,
                  value: value == 1
                      ? const {'x': 0.1, 'y': 0.1, 'width': 0.8, 'height': 0.8}
                      : const {
                          'x': 0.05,
                          'y': 0.05,
                          'width': 0.9,
                          'height': 0.9,
                        },
                );
              });
              notifyOcrOverlayChanged();
              widget.onChanged?.call('ocrRegionOfInterest');
            },
          ).toSliver(),
          _SpreadIntSelectSetting(
            title: 'OCR Vision Revision'.tl,
            value: _nullableCode(
              'ocrRevision',
              normalizeOcrRevision(_readSetting('ocrRevision')) ?? -1,
            ),
            options: _nullableOptions({
              -1: 'System default',
              1: 'Revision 1',
              2: 'Revision 2',
              3: 'Revision 3',
            }),
            onSelected: (value) {
              setState(() {
                _writeOcrNullable(
                  'ocrRevision',
                  inherit: value == -2,
                  system: value == -1,
                  value: value,
                );
              });
              notifyOcrOverlayChanged();
              widget.onChanged?.call('ocrRevision');
            },
          ).toSliver(),
          _SpreadIntSelectSetting(
            title: 'OCR Orientation Override'.tl,
            value: _nullableCode(
              'ocrOrientationOverride',
              normalizeOcrOrientationOverride(
                    _readSetting('ocrOrientationOverride'),
                  ) ??
                  0,
            ),
            options: _nullableOptions({
              0: 'Automatic EXIF',
              1: '1: Up',
              2: '2: Up Mirrored',
              3: '3: Down',
              4: '4: Down Mirrored',
              5: '5: Left Mirrored',
              6: '6: Right',
              7: '7: Left',
              8: '8: Right Mirrored',
            }),
            onSelected: (value) {
              setState(() {
                _writeOcrNullable(
                  'ocrOrientationOverride',
                  inherit: value == -2,
                  system: value == 0,
                  value: value,
                );
              });
              notifyOcrOverlayChanged();
              widget.onChanged?.call('ocrOrientationOverride');
            },
          ).toSliver(),
          _OcrCustomWordsSetting(
            title: 'OCR Custom Words'.tl,
            current: normalizeOcrCustomWords(
              _readSetting('ocrCustomWords') is List
                  ? (_readSetting('ocrCustomWords') as List)
                  : const <dynamic>[],
            ),
            onChanged: (words) {
              setState(() {
                _writeSetting('ocrCustomWords', words);
              });
              notifyOcrOverlayChanged();
              widget.onChanged?.call('ocrCustomWords');
            },
          ).toSliver(),
          _TranslationSettingsEntryTile(
            comicId: widget.comicId,
            comicSource: widget.comicSource,
            onOpenInSidebar: widget.useSectionNavigation
                ? () => setState(() => _section = 'translation')
                : null,
            onReturned: () {
              if (mounted) setState(() {});
              widget.onChanged?.call('translationSettings');
            },
          ).toSliver(),
        ];
      case 'collab':
        return [
          ListTile(
            title: Text("LAN Collaboration".tl),
            subtitle: Text("Server / Client / Profile Sync".tl),
            trailing: TextButton(
              onPressed: () => CollabSettingsDialog.show(
                context,
                comicId: widget.comicId,
                sourceKey: widget.comicSource,
                onConfigChanged: (k) {
                  if (mounted) setState(() {});
                  widget.onChanged?.call(k);
                },
              ),
              child: Text("Configure".tl),
            ),
          ).toSliver(),
        ];

      case 'pageFilter':
        return _pageFilterSlivers(context);
      default:
        return const [];
    }
  }

  List<Widget> _pageFilterSlivers(BuildContext context) {
    final comicId = widget.comicId;
    final sourceKey = widget.comicSource;
    if (comicId == null || sourceKey == null) {
      return [
        SliverToBoxAdapter(
          child: ListTile(
            title: Text('Page Filter'.tl),
            subtitle: Text(
              'Page filter is per comic. Open a comic in the reader to edit it.'
                  .tl,
            ),
          ),
        ),
      ];
    }
    final s = appdata.settings;
    Future<void> save({
      int? skipFront,
      int? skipEnd,
      bool? hide,
      String? mode,
    }) async {
      await s.saveComicFilterConfig(
        comicId: comicId,
        sourceKey: sourceKey,
        skipFront: skipFront ?? s.getSkipFrontPages(comicId, sourceKey),
        skipEnd: skipEnd ?? s.getSkipEndPages(comicId, sourceKey),
        hideFilteredInMultiPage:
            hide ?? s.getHideFilteredInMultiPage(comicId, sourceKey),
        combinationFilterMode:
            mode ?? s.getCombinationFilterMode(comicId, sourceKey),
      );
      if (mounted) setState(() {});
      widget.onChanged?.call('pageFilter');
    }

    Widget stepper(String title, int value, ValueChanged<int> onChanged) {
      return ListTile(
        title: Text(title),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.remove),
              onPressed: value > 0 ? () => onChanged(value - 1) : null,
            ),
            Text('$value'),
            IconButton(
              icon: const Icon(Icons.add),
              onPressed: () => onChanged(value + 1),
            ),
          ],
        ),
      );
    }

    return [
      SliverToBoxAdapter(
        child: ListTile(
          subtitle: Text(
            'Always applies to this comic, independent of comic-specific settings.'
                .tl,
          ),
        ),
      ),
      stepper(
        'Skip front pages'.tl,
        s.getSkipFrontPages(comicId, sourceKey),
        (v) => save(skipFront: v),
      ).toSliver(),
      stepper(
        'Skip end pages'.tl,
        s.getSkipEndPages(comicId, sourceKey),
        (v) => save(skipEnd: v),
      ).toSliver(),
      SwitchListTile(
        title: Text('Hide filtered pages in multi-page mode'.tl),
        value: s.getHideFilteredInMultiPage(comicId, sourceKey),
        onChanged: (v) => save(hide: v),
      ).toSliver(),
      _SpreadStringSelectSetting(
        title: 'Combination filter mode'.tl,
        value: s.getCombinationFilterMode(comicId, sourceKey),
        options: {'strict': 'Strict'.tl, 'loose': 'Loose'.tl},
        onSelected: (v) => save(mode: v),
      ).toSliver(),
      if (s.hasComicPageFilter(comicId, sourceKey))
        Center(
          child: TextButton(
            key: const ValueKey('reader-clear-page-filter'),
            onPressed: () async {
              s.clearComicPageFilter(comicId, sourceKey);
              await appdata.saveData();
              if (mounted) setState(() {});
              widget.onChanged?.call('pageFilter');
            },
            child: Text('Clear page filter for this comic'.tl),
          ),
        ).toSliver(),
    ];
  }


  List<Widget> _collapsedCollabSlivers(BuildContext context) {
    return [
      ListTile(
        key: const ValueKey('reader_collab_expand_toggle'),
        leading: const Icon(Icons.lan_outlined),
        title: Text('Collaboration'.tl),
        subtitle: Text(
          _collabExpanded
              ? 'Collapse advanced settings'.tl
              : 'Expand advanced settings'.tl,
        ),
        trailing: AnimatedRotation(
          turns: _collabExpanded ? 0.5 : 0,
          duration: const Duration(milliseconds: 250),
          child: const Icon(Icons.expand_more),
        ),
        onTap: () => setState(() => _collabExpanded = !_collabExpanded),
      ).toSliver(),
      SliverToBoxAdapter(
        child: AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: _collabExpanded
              ? CustomScrollView(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  slivers: _sectionSlivers(context, 'collab'),
                )
              : const SizedBox.shrink(),
        ),
      ),
    ];
  }

  /// OCR & translation is a low-frequency auxiliary feature: in the
  /// combined reader-settings list it sits at the very bottom,
  /// collapsed by default. Expanding reveals the unchanged section
  /// slivers in place (same keys, controls and persistence).
  List<Widget> _collapsedOcrSlivers(BuildContext context) {
    return [
      ListTile(
        key: const ValueKey('reader_ocr_expand_toggle'),
        leading: const Icon(Icons.document_scanner_outlined),
        title: Text('OCR & Translation'.tl),
        subtitle: Text(
          _ocrExpanded
              ? 'Collapse advanced settings'.tl
              : 'Expand advanced settings'.tl,
        ),
        trailing: AnimatedRotation(
          turns: _ocrExpanded ? 0.5 : 0,
          duration: const Duration(milliseconds: 250),
          child: const Icon(Icons.expand_more),
        ),
        onTap: () => setState(() => _ocrExpanded = !_ocrExpanded),
      ).toSliver(),
      SliverToBoxAdapter(
        child: AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: _ocrExpanded
              ? CustomScrollView(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  slivers: _sectionSlivers(context, 'ocr'),
                )
              : const SizedBox.shrink(),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    GestureButtonsController.instance.ensureLoaded();
    if (widget.useSectionNavigation) {
      return _buildSectionNavigation(context);
    }
    // Flat page form (global / legacy hosts): same sections, grouped.
    return SmoothCustomScrollView(
      slivers: [
        SliverAppbar(title: Text("Reader".tl)),
        ..._scopeSlivers(context),
        for (final def in readerSections.where((d) => d.id != 'ocr' && d.id != 'collab')) ...[
          SettingsGroupHeading(title: def.titleKey.tl).toSliver(),
          ..._sectionSlivers(context, def.id),
        ],
        ..._collapsedOcrSlivers(context),
        ..._collapsedCollabSlivers(context),
      ],
    );
  }

  Widget _chipRow(String title, Map<dynamic,String> options, dynamic current, void Function(dynamic) onPick) {
    return Padding(padding: const EdgeInsets.fromLTRB(16,8,16,8), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final e in options.entries)
          ChoiceChip(label: Text(e.value), selected: current == e.key, onSelected: (_) { setState(() => onPick(e.key)); }),
      ]),
    ]));
  }

  /// Default-expanded merged groups (no separate frequent module):
  /// reading mode + pagination + interaction switches are directly
  /// operable; complex sections remain as detailed entries below.
  List<Widget> _expandedGroupSlivers(BuildContext context) {
    final isEnabledSpecificSettings = _isEnabledSpecific;
    final useDeviceSpecificSettings = _useDevice;
    Widget sw(String title, String key) => _SwitchSetting(
          title: title.tl, settingKey: key,
          onChanged: () { setState(() {}); widget.onChanged?.call(key); },
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        );
    final mode = _readSetting('readerMode') as String? ?? 'galleryLeftToRight';
    return [
      SettingsGroupHeading(title: 'Reading mode'.tl).toSliver(),
      _chipRow('Reading mode'.tl, {
        'galleryLeftToRight': 'Gallery (Left to Right)'.tl,
        'galleryRightToLeft': 'Gallery (Right to Left)'.tl,
        'galleryTopToBottom': 'Gallery (Top to Bottom)'.tl,
        'continuousLeftToRight': 'Continuous (Left to Right)'.tl,
        'continuousRightToLeft': 'Continuous (Right to Left)'.tl,
        'continuousTopToBottom': 'Continuous (Top to Bottom)'.tl,
      }, mode, (v) {
        _writeSetting('readerMode', v);
        if ((v as String).startsWith('continuous')) {
          _writeSetting('readerScreenPicNumberForLandscape', 1);
          _writeSetting('readerScreenPicNumberForPortrait', 1);
        }
        widget.onChanged?.call('readerMode');
      }).toSliver(),
      if (mode.startsWith('gallery')) ...[
        _SliderSetting(
          title: 'Landscape pages per screen'.tl,
          settingsIndex: 'readerScreenPicNumberForLandscape',
          interval: 1, min: 1, max: 5,
          onChanged: () { setState(() {}); widget.onChanged?.call('readerScreenPicNumberForLandscape'); },
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ).toSliver(),
        _SliderSetting(
          title: 'Portrait pages per screen'.tl,
          settingsIndex: 'readerScreenPicNumberForPortrait',
          interval: 1, min: 1, max: 5,
          onChanged: () { setState(() {}); widget.onChanged?.call('readerScreenPicNumberForPortrait'); },
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ).toSliver(),
        sw('Show single image on first page','showSingleImageOnFirstPage').toSliver(),
      ],
      _SliderSetting(
        title: "Number of images preloaded".tl, settingsIndex: "preloadImageCount",
        interval: 1, min: 1, max: 16,
        onChanged: () => widget.onChanged?.call("preloadImageCount"),
        comicId: isEnabledSpecificSettings ? widget.comicId : null,
        comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
        useDeviceSettings: useDeviceSpecificSettings,
      ).toSliver(),
      SettingsGroupHeading(title: 'Page Layout'.tl).toSliver(),
      ..._sectionSlivers(context, 'layout', expandedIndex: true),
      SettingsGroupHeading(title: 'Tap & interaction'.tl).toSliver(),
      sw('Tap to turn Pages','enableTapToTurnPages').toSliver(),
      if (_readSetting('enableTapToTurnPages') == true)
        sw('Reverse tap to turn Pages','reverseTapToTurnPages').toSliver(),
      sw('Page animation','enablePageAnimation').toSliver(),
      ..._sectionSlivers(context, 'reading', expandedIndex: true),
      SettingsGroupHeading(title: 'Gestures & Controls'.tl).toSliver(),
      ..._sectionSlivers(context, 'gesture'),
    ];
  }

  Widget _buildSectionNavigation(BuildContext context) {
    final section = _section;
    if (section == 'customImage') {
      // Sub-page: boundary scrolling must not be hijacked by the
      // outer global category chain.
      return SettingsScrollChaining(
        consume: true,
        onChain: (_) {},
        child: Column(
        children: [
          SettingsBreadcrumb(
            parts: [
              'Reader'.tl,
              'Image Processing'.tl,
              'Custom Image Processing'.tl,
            ],
            onBack: () => setState(() => _section = 'image'),
          ),
          const Expanded(child: _CustomImageProcessing(embedded: true)),
        ],
        ),
      );
    }
    if (section == 'translation') {
      return SettingsScrollChaining(
        consume: true,
        onChain: (_) {},
        child: Column(
        children: [
          SettingsBreadcrumb(
            parts: [
              'Reader'.tl,
              'OCR & Translation'.tl,
              'Translation Settings'.tl,
            ],
            onBack: () {
              setState(() => _section = 'ocr');
              widget.onChanged?.call('translationSettings');
            },
          ),
          Expanded(
            child: TranslationSettingsPage(
              comicId: widget.comicId,
              comicSource: widget.comicSource,
            ),
          ),
        ],
        ),
      );
    }
    if (section == null) {
      final index = SmoothCustomScrollView(
        slivers: [
          SliverAppbar(title: Text("Reader".tl)),
          ..._scopeSlivers(context),
          ..._expandedGroupSlivers(context),
          SettingsGroupHeading(title: 'Display & Status'.tl).toSliver(),
          ..._sectionSlivers(context, 'display'),
          SettingsGroupHeading(title: 'Page Filter'.tl).toSliver(),
          ..._sectionSlivers(context, 'pageFilter'),
          SettingsGroupHeading(title: 'Image Processing'.tl).toSliver(),
          ..._sectionSlivers(context, 'image', expandedIndex: true),
          ..._collapsedOcrSlivers(context),
          ..._collapsedCollabSlivers(context),
        ],
      );
      // The index already contains every reader section (image
      // processing included), so boundary scrolling here must never
      // chain into a section page: reaching the bottom is just the
      // bottom. No inner chaining wrapper: an outer global category
      // chain (settings page host) still receives boundary scrolls
      // and can switch categories, while explicit entries
      // (image-processing tile, search deep links) open sections.
      return index;
    }
    final def = readerSections.firstWhere(
      (d) => d.id == section,
      orElse: () => readerSections.first,
    );
    return Column(
      children: [
        SafeArea(
          bottom: false,
          child: SettingsBreadcrumb(
            parts: ['Reader'.tl, def.titleKey.tl],
            onBack: () => setState(() => _section = null),
          ),
        ),
        Expanded(
          child: SettingsScrollChaining(
            key: ValueKey('reader-chain-$section'),
            startAtBottom: _sectionStartBottom,
            consume: true,
            canChain: (dir) {
              const seq = <String?>[null, 'image', 'ocr', 'collab'];
              final j = seq.indexOf(section) + dir;
              return j >= 0 && j < seq.length;
            },
            onChain: (dir) {
              const seq = <String?>[null, 'image', 'ocr', 'collab'];
              final i = seq.indexOf(section);
              final j = i + dir;
              if (i < 0 || j < 0 || j >= seq.length) return;
              setState(() {
                _section = seq[j];
                _sectionStartBottom = dir < 0;
              });
            },
            child: SmoothCustomScrollView(
              slivers: _sectionSlivers(context, section),
            ),
          ),
        ),
      ],
    );
  }
}

class _TranslationSettingsEntryTile extends StatelessWidget {
  const _TranslationSettingsEntryTile({
    this.comicId,
    this.comicSource,
    this.onReturned,
    this.onOpenInSidebar,
  });

  final String? comicId;
  final String? comicSource;
  final VoidCallback? onReturned;
  final VoidCallback? onOpenInSidebar;

  String _buildSummary() {
    final prefs = TranslationPreferencesStore().load();
    final activeId =
        appdata.settings['activeTranslationProviderId'] as String? ?? '';
    String providerLabel = 'No active provider'.tl;
    if (activeId.trim().isNotEmpty) {
      final rawProviders = appdata.settings['translationProviders'];
      if (rawProviders is List) {
        for (final item in rawProviders) {
          if (item is Map && item['providerId'] == activeId) {
            final displayName = item['displayName'] as String?;
            if (displayName != null && displayName.trim().isNotEmpty) {
              providerLabel = displayName.trim();
            } else {
              providerLabel = activeId;
            }
            break;
          }
        }
      }
    }
    final targetsText = prefs.targetLanguages.join(', ');
    return '$providerLabel · ${prefs.sourceLanguage} → $targetsText';
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      key: const Key('reader_translation_settings_entry'),
      leading: const Icon(Icons.translate),
      title: Text('Translation Settings'.tl),
      subtitle: Text(
        _buildSummary(),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.arrow_right),
      onTap: () async {
        if (onOpenInSidebar != null) {
          onOpenInSidebar!();
          return;
        }
        await context.to(
          () => TranslationSettingsPage(
            comicId: comicId,
            comicSource: comicSource,
          ),
        );
        onReturned?.call();
      },
    );
  }
}

class _CustomImageProcessing extends StatefulWidget {
  const _CustomImageProcessing({this.embedded = false});
  final bool embedded;

  @override
  State<_CustomImageProcessing> createState() => __CustomImageProcessingState();
}

class __CustomImageProcessingState extends State<_CustomImageProcessing> {
  var current = '';

  @override
  void initState() {
    super.initState();
    current = appdata.settings['customImageProcessing'];
  }

  @override
  void dispose() {
    appdata.settings['customImageProcessing'] = current;
    appdata.saveData();
    super.dispose();
  }

  int resetKey = 0;

  @override
  Widget build(BuildContext context) {
    final body = Column(
      children: [
        _SwitchSetting(
          title: "Enable".tl,
          settingKey: "enableCustomImageProcessing",
        ),
        Expanded(
          child: Container(
            margin: EdgeInsets.all(8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: context.colorScheme.outlineVariant),
            ),
            child: SizedBox.expand(
              child: CodeEditor(
                key: ValueKey(resetKey),
                initialValue: appdata.settings['customImageProcessing'],
                onChanged: (value) {
                  current = value;
                },
              ),
            ),
          ),
        ),
      ],
    );
    if (widget.embedded) {
      return Column(
        children: [
          ListTile(
            title: Text("Custom Image Processing".tl),
            trailing: TextButton(
              onPressed: () {
                current = defaultCustomImageProcessing;
                appdata.settings['customImageProcessing'] = current;
                resetKey++;
                setState(() {});
              },
              child: Text("Reset".tl),
            ),
          ),
          Expanded(child: body),
        ],
      );
    }
    return Scaffold(
      appBar: Appbar(
        title: Text("Custom Image Processing".tl),
        actions: [
          TextButton(
            onPressed: () {
              current = defaultCustomImageProcessing;
              appdata.settings['customImageProcessing'] = current;
              resetKey++;
              setState(() {});
            },
            child: Text("Reset".tl),
          ),
        ],
      ),
      body: body,
    );
  }
}

class _SpreadIntSelectSetting extends StatelessWidget {
  const _SpreadIntSelectSetting({
    required this.title,
    required this.value,
    required this.options,
    required this.onSelected,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final int value;
  final Map<int, String> options;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final safeValue = options.containsKey(value) ? value : options.keys.first;
    return ListTile(
      title: Text(title),
      subtitle: Text(subtitle ?? options[safeValue] ?? ''),
      trailing: const Icon(Icons.arrow_drop_down),
      onTap: () {
        final renderBox = context.findRenderObject() as RenderBox;
        final offset = renderBox.localToGlobal(Offset.zero);
        final rect = offset & renderBox.size;
        showMenu<int>(
          elevation: 3,
          color: context.brightness == Brightness.light
              ? const Color(0xFFF6F6F6)
              : const Color(0xFF1E1E1E),
          context: context,
          position: RelativeRect.fromRect(
            rect,
            Offset.zero & MediaQuery.of(context).size,
          ),
          items: options.entries
              .map(
                (entry) => PopupMenuItem<int>(
                  value: entry.key,
                  child: Text(entry.value),
                ),
              )
              .toList(),
        ).then((selected) {
          if (selected != null && selected != value) {
            onSelected(selected);
          }
        });
      },
    );
  }
}

class _SpreadInsetSliderSetting extends StatelessWidget {
  const _SpreadInsetSliderSetting({
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final clamped = value.clamp(0.0, 0.05);
    final formatted = '${(clamped * 100).toStringAsFixed(2)}%';
    return ListTile(
      title: Text(title, softWrap: true, maxLines: 2),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(formatted, style: ts.s12),
          if (clamped.abs() > 1e-6)
            IconButton(
              icon: const Icon(Icons.restart_alt, size: 18),
              tooltip: 'Reset'.tl,
              onPressed: () => onChanged(0.0),
            ),
        ],
      ),
      subtitle: Slider(
        value: clamped,
        min: 0.0,
        max: 0.05,
        divisions: 20,
        onChanged: (next) {
          final rounded = (next * 400).round() / 400.0;
          onChanged(rounded.clamp(0.0, 0.05));
        },
      ),
    );
  }
}

class _SpreadOffsetSliderSetting extends StatelessWidget {
  const _SpreadOffsetSliderSetting({
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final clamped = value.clamp(-0.15, 0.15);
    final formatted = '${clamped > 0 ? '+' : ''}${clamped.toStringAsFixed(2)}';
    return ListTile(
      title: Text(title, softWrap: true, maxLines: 2),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(formatted, style: ts.s12),
          if (clamped.abs() > 1e-4)
            IconButton(
              icon: const Icon(Icons.restart_alt, size: 18),
              tooltip: 'Reset'.tl,
              onPressed: () => onChanged(0.0),
            ),
        ],
      ),
      subtitle: Slider(
        value: clamped,
        min: -0.15,
        max: 0.15,
        divisions: 30,
        onChanged: (next) {
          final rounded = (next * 100).round() / 100.0;
          onChanged(rounded);
        },
      ),
    );
  }
}

class _SpreadStringSelectSetting extends StatelessWidget {
  const _SpreadStringSelectSetting({
    required this.title,
    required this.value,
    required this.options,
    required this.onSelected,
  });

  final String title;
  final String value;
  final Map<String, String> options;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(title),
      subtitle: Text(options[value] ?? value),
      trailing: const Icon(Icons.arrow_drop_down),
      onTap: () {
        final renderBox = context.findRenderObject() as RenderBox;
        final offset = renderBox.localToGlobal(Offset.zero);
        showMenu<String>(
          context: context,
          position: RelativeRect.fromRect(
            offset & renderBox.size,
            Offset.zero & MediaQuery.of(context).size,
          ),
          items: options.entries
              .map(
                (entry) => PopupMenuItem<String>(
                  value: entry.key,
                  child: Text(entry.value),
                ),
              )
              .toList(),
        ).then((selected) {
          if (selected != null && selected != value) onSelected(selected);
        });
      },
    );
  }
}

class _OcrLanguageSetting extends StatelessWidget {
  const _OcrLanguageSetting({
    required this.title,
    required this.current,
    required this.onChanged,
  });

  final String title;
  final List<String> current;
  final ValueChanged<List<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    final display = current.isEmpty
        ? 'System fallback (ocrSourceLanguage)'
        : current.join(' → ');
    return ListTile(
      title: Text(title),
      subtitle: Text(display),
      trailing: const Icon(Icons.arrow_drop_down),
      onTap: () async {
        var selected = List<String>.from(current);
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => StatefulBuilder(
            builder: (context, setDialogState) {
              final common = const ['ja-JP', 'zh-Hans', 'zh-Hant', 'en-US'];
              void addPreset(List<String> preset) {
                setDialogState(() {
                  selected = normalizeOcrRecognitionLanguages(preset, '');
                });
              }

              return AlertDialog(
                title: Text(title),
                content: SizedBox(
                  width: 420,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          children: [
                            TextButton(
                              onPressed: () => addPreset(const ['ja-JP']),
                              child: Text('Japanese'.tl),
                            ),
                            TextButton(
                              onPressed: () => addPreset(const ['zh-Hans']),
                              child: Text('Chinese Simplified'.tl),
                            ),
                            TextButton(
                              onPressed: () => addPreset(const ['zh-Hant']),
                              child: Text('Chinese Traditional'.tl),
                            ),
                            TextButton(
                              onPressed: () => addPreset(const ['en-US']),
                              child: Text('English'.tl),
                            ),
                            TextButton(
                              onPressed: () =>
                                  addPreset(const ['zh-Hans', 'zh-Hant']),
                              child: Text(
                                'Chinese (Simplified + Traditional)'.tl,
                              ),
                            ),
                            TextButton(
                              onPressed: () => addPreset(const [
                                'ja-JP',
                                'zh-Hans',
                                'zh-Hant',
                                'en-US',
                              ]),
                              child: Text('Japanese + Chinese + English'.tl),
                            ),
                            TextButton(
                              onPressed: () => addPreset(const [
                                'ja-JP',
                                'zh-Hant',
                                'en-US',
                              ]),
                              child: Text(
                                'Japanese / Traditional / English'.tl,
                              ),
                            ),
                          ],
                        ),
                        const Divider(),
                        for (final language in common)
                          CheckboxListTile(
                            dense: true,
                            title: Text(language),
                            value: selected.contains(language),
                            onChanged: (enabled) {
                              setDialogState(() {
                                if (enabled == true) {
                                  if (!selected.contains(language))
                                    selected.add(language);
                                } else {
                                  selected.remove(language);
                                }
                              });
                            },
                          ),
                        const Divider(),
                        if (selected.isEmpty)
                          Text(
                            'Empty = restore existing OCR source-language fallback'
                                .tl,
                          ),
                        for (var i = 0; i < selected.length; i++)
                          Row(
                            children: [
                              Expanded(child: Text('${i + 1}. ${selected[i]}')),
                              IconButton(
                                tooltip: 'Move up'.tl,
                                onPressed: i == 0
                                    ? null
                                    : () => setDialogState(() {
                                        final item = selected.removeAt(i);
                                        selected.insert(i - 1, item);
                                      }),
                                icon: const Icon(Icons.arrow_upward),
                              ),
                              IconButton(
                                tooltip: 'Move down'.tl,
                                onPressed: i == selected.length - 1
                                    ? null
                                    : () => setDialogState(() {
                                        final item = selected.removeAt(i);
                                        selected.insert(i + 1, item);
                                      }),
                                icon: const Icon(Icons.arrow_downward),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () {
                      setDialogState(() => selected = <String>[]);
                    },
                    child: Text('Restore default'.tl),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: Text('Cancel'.tl),
                  ),
                  FilledButton(
                    onPressed: () {
                      Navigator.pop(dialogContext);
                      onChanged(normalizeOcrRecognitionLanguages(selected, ''));
                    },
                    child: const Text('OK'),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _OcrCustomWordsSetting extends StatelessWidget {
  const _OcrCustomWordsSetting({
    required this.title,
    required this.current,
    required this.onChanged,
  });

  final String title;
  final List<String> current;
  final ValueChanged<List<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(title),
      subtitle: Text(
        current.isEmpty
            ? 'No custom words (ignored by Vision when language correction is disabled)'
            : '${current.join(', ')} (ignored when language correction is disabled)',
      ),
      trailing: const Icon(Icons.edit),
      onTap: () async {
        final controller = TextEditingController(text: current.join('\n'));
        final result = await showDialog<String>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(title),
            content: TextField(
              controller: controller,
              minLines: 3,
              maxLines: 8,
              decoration: InputDecoration(
                hintText: 'Separate words with commas or newlines'.tl,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text('Cancel'.tl),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, controller.text),
                child: const Text('OK'),
              ),
            ],
          ),
        );
        if (result == null) return;
        final parts = result.split(RegExp(r'[,\n]'));
        onChanged(normalizeOcrCustomWords(parts));
      },
    );
  }
}
