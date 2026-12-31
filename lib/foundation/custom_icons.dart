import 'package:flutter/material.dart';

/// Custom icon system: user-imported PNG/JPG/WebP/GIF images, emoji,
/// or Flutter Material icons assigned per UI slot (navigation items,
/// pane actions, tab-overview trigger/close and header buttons),
/// with a shared button style and named schemes (profiles) that can
/// be saved/applied/deleted. Pure model; persistence lives in
/// `lib/components/custom_icon.dart` under [customIconsPrefsKey]
/// (local-only, never synced: image paths are device-local).
const customIconsPrefsKey = 'customIconsPrefs';

enum CustomIconKind { material, emoji, image, svg }

/// Scheme scope: which slot group a scheme covers.
enum IconSchemeScope { all, nav, tab, reader, menu, gesture, desktop, loading }

enum CustomIconShape { none, circle, rounded, square }

/// Assignable slots: key -> English label (translation key).
const customIconSlots = <String, String>{
  'nav_home': 'Home',
  'nav_favorites': 'Favorites',
  'nav_records': 'Records',
  'nav_explore': 'Explore',
  'nav_categories': 'Categories',
  'nav_search': 'Search',
  'nav_settings': 'Settings',
  'overview': 'Tabs Overview',
  'overview_close': 'Close overview',
  'overview_create_group': 'New group',
  'overview_source': 'Group by source',
  'overview_history': 'History',
  'overview_bookmarks': 'Bookmarks',
  'reader_comment': 'Chapter Comments',
  'reader_settings': 'Reader settings',
  'reader_fullscreen': 'Full Screen',
  'menu_more': 'More options',
  'gesture_up': 'Gesture up',
  'gesture_down': 'Gesture down',
  'gesture_read': 'Gesture read',
  'gesture_panel': 'Gesture switch pane',
  'gesture_prev_tab': 'Gesture previous tab',
  'gesture_next_tab': 'Gesture next tab',
  'gesture_docked_up': 'Gesture up (docked)',
  'gesture_docked_down': 'Gesture down (docked)',
  'gesture_docked_read': 'Gesture read (docked)',
  'gesture_docked_panel': 'Gesture switch pane (docked)',
  'gesture_docked_prev_tab': 'Gesture previous tab (docked)',
  'gesture_docked_next_tab': 'Gesture next tab (docked)',
  'gesture_floating_up': 'Gesture up (floating)',
  'gesture_floating_down': 'Gesture down (floating)',
  'gesture_floating_read': 'Gesture read (floating)',
  'gesture_floating_panel': 'Gesture switch pane (floating)',
  'gesture_floating_prev_tab': 'Gesture previous tab (floating)',
  'gesture_floating_next_tab': 'Gesture next tab (floating)',
  'desktop_default': 'Desktop (default)',
  'desktop_add': 'New desktop',
  'desktop_overview': 'Manage desktops',
  'loading': 'Loading icon',
};

/// Per-desktop slot for an existing desktop: `desktop:<desktopId>`.
String desktopIconSlot(String desktopId) => 'desktop:$desktopId';

bool isCustomIconSlot(String slot) =>
    customIconSlots.containsKey(slot) ||
    (slot.startsWith('desktop:') &&
        slot.length > 8 &&
        slot.length <= 80 &&
        !slot.contains(RegExp(r'\s')));

/// Slot -> scheme scope group.
IconSchemeScope customIconSlotScope(String slot) => switch (slot) {
  'overview' ||
  'overview_close' ||
  'overview_create_group' ||
  'overview_source' ||
  'overview_history' ||
  'overview_bookmarks' => IconSchemeScope.tab,
  'reader_comment' ||
  'reader_settings' ||
  'reader_fullscreen' => IconSchemeScope.reader,
  'menu_more' => IconSchemeScope.menu,
  'loading' => IconSchemeScope.loading,
  _ when slot.startsWith('gesture_') => IconSchemeScope.gesture,
  _ when slot.startsWith('desktop') => IconSchemeScope.desktop,
  _ => IconSchemeScope.nav,
};

bool iconSchemeScopeCovers(IconSchemeScope scope, String slot) =>
    scope == IconSchemeScope.all || customIconSlotScope(slot) == scope;

/// Curated Material icon catalog (name -> icon). Names are stable
/// persisted identifiers; unknown names fall back to the slot default.
const materialIconCatalog = <String, IconData>{
  'home': Icons.home,
  'home_outlined': Icons.home_outlined,
  'favorite': Icons.favorite,
  'favorite_border': Icons.favorite_border,
  'star': Icons.star,
  'star_border': Icons.star_border,
  'bookmark': Icons.bookmark,
  'bookmark_border': Icons.bookmark_border,
  'history': Icons.history,
  'timeline': Icons.timeline,
  'explore': Icons.explore,
  'explore_outlined': Icons.explore_outlined,
  'category': Icons.category,
  'category_outlined': Icons.category_outlined,
  'search': Icons.search,
  'settings': Icons.settings,
  'settings_outlined': Icons.settings_outlined,
  'grid_view': Icons.grid_view_rounded,
  'dashboard': Icons.dashboard_rounded,
  'apps': Icons.apps_rounded,
  'close': Icons.close,
  'menu_book': Icons.menu_book,
  'book': Icons.book,
  'auto_stories': Icons.auto_stories,
  'local_library': Icons.local_library,
  'collections_bookmark': Icons.collections_bookmark,
  'download': Icons.download,
  'cloud_download': Icons.cloud_download,
  'folder': Icons.folder,
  'folder_open': Icons.folder_open,
  'create_new_folder': Icons.create_new_folder_outlined,
  'source': Icons.source_outlined,
  'restore_page': Icons.restore_page_rounded,
  'celebration': Icons.celebration,
  'park': Icons.park,
  'ac_unit': Icons.ac_unit,
  'card_giftcard': Icons.card_giftcard,
  'castle': Icons.castle,
  'nightlight': Icons.nightlight,
  'visibility': Icons.visibility,
  'bug_report': Icons.bug_report,
  'auto_awesome': Icons.auto_awesome,
  'local_fire_department': Icons.local_fire_department,
  'schedule': Icons.schedule,
  'person': Icons.person,
  'pets': Icons.pets,
  'rocket_launch': Icons.rocket_launch,
  'palette': Icons.palette,
  'brush': Icons.brush,
  'image': Icons.image,
  'photo_library': Icons.photo_library,
  'music_note': Icons.music_note,
  'sports_esports': Icons.sports_esports,
  'school': Icons.school,
  'work': Icons.work,
  'shopping_bag': Icons.shopping_bag,
  'coffee': Icons.coffee,
  'restaurant': Icons.restaurant,
  'flight': Icons.flight,
  'directions_car': Icons.directions_car,
  'fitness_center': Icons.fitness_center,
  'dark_mode': Icons.dark_mode,
  'light_mode': Icons.light_mode,
  'contrast': Icons.contrast,
  'language': Icons.language,
  'translate': Icons.translate,
  'check_circle': Icons.check_circle,
  'add_circle': Icons.add_circle,
  'tune': Icons.tune,
  'widgets': Icons.widgets,
};

class CustomIconSpec {
  const CustomIconSpec({
    required this.kind,
    required this.value,
    this.color,
    this.activeValue,
    this.activeColor,
  });

  final CustomIconKind kind;

  /// Material icon name, emoji text, or local image/SVG file path.
  final String value;

  /// Optional ARGB tint/color override.
  final int? color;

  /// Optional alternate value for the active/selected state
  /// (same kind as [value]).
  final String? activeValue;
  final int? activeColor;

  String valueFor({required bool active}) =>
      active && activeValue != null && activeValue!.isNotEmpty
      ? activeValue!
      : value;

  static CustomIconSpec? parse(Object? raw) {
    if (raw is! Map) return null;
    final kind = switch (raw['kind']) {
      'material' => CustomIconKind.material,
      'emoji' => CustomIconKind.emoji,
      'image' => CustomIconKind.image,
      'svg' => CustomIconKind.svg,
      _ => null,
    };
    final value = raw['value'];
    if (kind == null || value is! String || value.trim().isEmpty) {
      return null;
    }
    if (kind == CustomIconKind.material &&
        !materialIconCatalog.containsKey(value)) {
      return null;
    }
    final c = raw['color'];
    final ac = raw['activeColor'];
    final av = raw['activeValue'];
    return CustomIconSpec(
      kind: kind,
      value: kind == CustomIconKind.emoji ? value.trim() : value,
      color: c is num ? c.toInt() : null,
      activeValue: av is String && av.trim().isNotEmpty
          ? (kind == CustomIconKind.emoji ? av.trim() : av)
          : null,
      activeColor: ac is num ? ac.toInt() : null,
    );
  }

  Map<String, dynamic> toMap() => {
    'kind': kind.name,
    'value': value,
    if (color != null) 'color': color,
    if (activeValue != null) 'activeValue': activeValue,
    if (activeColor != null) 'activeColor': activeColor,
  };

  @override
  bool operator ==(Object other) =>
      other is CustomIconSpec &&
      other.kind == kind &&
      other.value == value &&
      other.color == color &&
      other.activeValue == activeValue &&
      other.activeColor == activeColor;

  @override
  int get hashCode => Object.hash(kind, value, color, activeValue, activeColor);
}

/// Shared button style applied to every custom icon.
class CustomIconStyle {
  const CustomIconStyle({
    this.sizeScale = 1.0,
    this.shape = CustomIconShape.none,
    this.backgroundOpacity = 0.12,
    this.tintImage = false,
    this.padding = 2.0,
    this.activeSizeScale,
    this.activeBackgroundOpacity,
    this.hoverBackgroundOpacity,
    this.disabledOpacity = 0.38,
  });

  /// Multiplier on the slot's base icon size (0.6–1.8).
  final double sizeScale;
  final CustomIconShape shape;

  /// Background fill opacity when [shape] != none (0–1).
  final double backgroundOpacity;

  /// Recolor image icons with the foreground color (silhouette).
  final bool tintImage;

  /// Inner padding around the glyph (0–8).
  final double padding;

  // Separate button states (null = same as normal).
  final double? activeSizeScale;
  final double? activeBackgroundOpacity;
  final double? hoverBackgroundOpacity;
  final double disabledOpacity;

  double sizeScaleFor({required bool active}) =>
      active ? (activeSizeScale ?? sizeScale) : sizeScale;
  double backgroundOpacityFor({required bool active, required bool hovered}) =>
      active
      ? (activeBackgroundOpacity ?? backgroundOpacity)
      : hovered
      ? (hoverBackgroundOpacity ?? backgroundOpacity)
      : backgroundOpacity;

  static CustomIconStyle parse(Object? raw) {
    if (raw is! Map) return const CustomIconStyle();
    double num_(Object? v, double d, double lo, double hi) {
      final n = v is num ? v.toDouble() : double.tryParse('$v');
      return (n == null || !n.isFinite) ? d : n.clamp(lo, hi);
    }

    return CustomIconStyle(
      sizeScale: num_(raw['sizeScale'], 1.0, 0.6, 1.8),
      shape: switch (raw['shape']) {
        'circle' => CustomIconShape.circle,
        'rounded' => CustomIconShape.rounded,
        'square' => CustomIconShape.square,
        _ => CustomIconShape.none,
      },
      backgroundOpacity: num_(raw['backgroundOpacity'], 0.12, 0, 1),
      tintImage: raw['tintImage'] == true,
      padding: num_(raw['padding'], 2.0, 0, 8),
      activeSizeScale: raw['activeSizeScale'] == null
          ? null
          : num_(raw['activeSizeScale'], 1.0, 0.6, 1.8),
      activeBackgroundOpacity: raw['activeBackgroundOpacity'] == null
          ? null
          : num_(raw['activeBackgroundOpacity'], 0.12, 0, 1),
      hoverBackgroundOpacity: raw['hoverBackgroundOpacity'] == null
          ? null
          : num_(raw['hoverBackgroundOpacity'], 0.12, 0, 1),
      disabledOpacity: num_(raw['disabledOpacity'], 0.38, 0, 1),
    );
  }

  Map<String, dynamic> toMap() => {
    'sizeScale': sizeScale,
    'shape': shape.name,
    'backgroundOpacity': backgroundOpacity,
    'tintImage': tintImage,
    'padding': padding,
    if (activeSizeScale != null) 'activeSizeScale': activeSizeScale,
    if (activeBackgroundOpacity != null)
      'activeBackgroundOpacity': activeBackgroundOpacity,
    if (hoverBackgroundOpacity != null)
      'hoverBackgroundOpacity': hoverBackgroundOpacity,
    'disabledOpacity': disabledOpacity,
  };

  CustomIconStyle copyWith({
    double? sizeScale,
    CustomIconShape? shape,
    double? backgroundOpacity,
    bool? tintImage,
    double? padding,
    double? activeSizeScale,
    double? activeBackgroundOpacity,
    double? hoverBackgroundOpacity,
    double? disabledOpacity,
  }) => CustomIconStyle(
    sizeScale: (sizeScale ?? this.sizeScale).clamp(0.6, 1.8),
    shape: shape ?? this.shape,
    backgroundOpacity: (backgroundOpacity ?? this.backgroundOpacity).clamp(
      0.0,
      1.0,
    ),
    tintImage: tintImage ?? this.tintImage,
    padding: (padding ?? this.padding).clamp(0.0, 8.0),
    activeSizeScale: (activeSizeScale ?? this.activeSizeScale)?.clamp(0.6, 1.8),
    activeBackgroundOpacity:
        (activeBackgroundOpacity ?? this.activeBackgroundOpacity)?.clamp(
          0.0,
          1.0,
        ),
    hoverBackgroundOpacity:
        (hoverBackgroundOpacity ?? this.hoverBackgroundOpacity)?.clamp(
          0.0,
          1.0,
        ),
    disabledOpacity: (disabledOpacity ?? this.disabledOpacity).clamp(0.0, 1.0),
  );
}

class IconScheme {
  const IconScheme({
    required this.name,
    required this.icons,
    required this.style,
    this.scope = IconSchemeScope.all,
  });

  final String name;
  final IconSchemeScope scope;
  final Map<String, CustomIconSpec> icons;
  final CustomIconStyle style;

  static IconScheme? parse(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    if (name is! String || name.trim().isEmpty) return null;
    return IconScheme(
      name: name.trim(),
      icons: parseIconMap(raw['icons']),
      style: CustomIconStyle.parse(raw['style']),
      scope: switch (raw['scope']) {
        'nav' => IconSchemeScope.nav,
        'tab' => IconSchemeScope.tab,
        'reader' => IconSchemeScope.reader,
        'menu' => IconSchemeScope.menu,
        'gesture' => IconSchemeScope.gesture,
        'desktop' => IconSchemeScope.desktop,
        'loading' => IconSchemeScope.loading,
        _ => IconSchemeScope.all,
      },
    );
  }

  Map<String, dynamic> toMap() => {
    'name': name,
    'scope': scope.name,
    'icons': {for (final e in icons.entries) e.key: e.value.toMap()},
    'style': style.toMap(),
  };
}

Map<String, CustomIconSpec> parseIconMap(Object? raw) {
  if (raw is! Map) return const {};
  final out = <String, CustomIconSpec>{};
  for (final e in raw.entries) {
    final slot = '${e.key}';
    if (!isCustomIconSlot(slot)) continue;
    final spec = CustomIconSpec.parse(e.value);
    if (spec != null) out[slot] = spec;
  }
  return out;
}

class CustomIconsConfig {
  const CustomIconsConfig({
    this.icons = const {},
    this.style = const CustomIconStyle(),
    this.schemes = const [],
    this.activeScheme,
  });

  /// Currently applied slot assignments.
  final Map<String, CustomIconSpec> icons;
  final CustomIconStyle style;

  /// Saved schemes (profiles).
  final List<IconScheme> schemes;
  final String? activeScheme;

  static CustomIconsConfig parse(Object? raw) {
    try {
      if (raw is! Map) return const CustomIconsConfig();
      final schemes = <IconScheme>[];
      final seen = <String>{};
      if (raw['schemes'] is List) {
        for (final s in raw['schemes'] as List) {
          final scheme = IconScheme.parse(s);
          if (scheme != null && seen.add(scheme.name)) schemes.add(scheme);
        }
      }
      final active = raw['activeScheme'];
      return CustomIconsConfig(
        icons: parseIconMap(raw['icons']),
        style: CustomIconStyle.parse(raw['style']),
        schemes: schemes,
        activeScheme:
            active is String &&
                (seen.contains(active) || active == classicSchemeName)
            ? active
            : null,
      );
    } catch (_) {
      return const CustomIconsConfig();
    }
  }

  Map<String, dynamic> toMap() => {
    'version': 1,
    'icons': {for (final e in icons.entries) e.key: e.value.toMap()},
    'style': style.toMap(),
    'schemes': [for (final s in schemes) s.toMap()],
    if (activeScheme != null) 'activeScheme': activeScheme,
  };

  CustomIconSpec? specFor(String? slot) => slot == null ? null : icons[slot];

  /// Per-desktop icon, falling back to the shared desktop default.
  CustomIconSpec? specForDesktop(String desktopId) =>
      icons[desktopIconSlot(desktopId)] ?? icons['desktop_default'];

  CustomIconsConfig copyWith({
    Map<String, CustomIconSpec>? icons,
    CustomIconStyle? style,
    List<IconScheme>? schemes,
    String? activeScheme,
    bool clearActiveScheme = false,
  }) => CustomIconsConfig(
    icons: icons ?? this.icons,
    style: style ?? this.style,
    schemes: schemes ?? this.schemes,
    activeScheme: clearActiveScheme
        ? null
        : (activeScheme ?? this.activeScheme),
  );

  /// Set or clear (null) one slot. Editing detaches from the active
  /// scheme name (the saved scheme itself is untouched).
  CustomIconsConfig withSlot(String slot, CustomIconSpec? spec) {
    if (!isCustomIconSlot(slot)) return this;
    final next = Map.of(icons);
    if (spec == null) {
      next.remove(slot);
    } else {
      next[slot] = spec;
    }
    return copyWith(icons: next, clearActiveScheme: true);
  }

  /// Built-in default: no custom icons = original Venera Classic.
  static const classicSchemeName = 'Venera Classic';
  static const classicScheme = IconScheme(
    name: classicSchemeName,
    icons: {},
    style: CustomIconStyle(),
  );

  /// Save current assignments+style as a named scheme (replaces a
  /// same-name scheme) and mark it active. Scoped schemes capture
  /// only their slot group (nav/tab/reader/menu).
  CustomIconsConfig saveSchemeAs(
    String name, {
    IconSchemeScope scope = IconSchemeScope.all,
  }) {
    final n = name.trim();
    if (n.isEmpty || n == classicSchemeName) return this;
    final scheme = IconScheme(
      name: n,
      scope: scope,
      icons: {
        for (final e in icons.entries)
          if (iconSchemeScopeCovers(scope, e.key)) e.key: e.value,
      },
      style: style,
    );
    return copyWith(
      schemes: [
        for (final s in schemes)
          if (s.name != n) s,
        scheme,
      ],
      activeScheme: n,
    );
  }

  CustomIconsConfig? applyScheme(String name) {
    if (name == classicSchemeName) {
      return copyWith(
        icons: const {},
        style: const CustomIconStyle(),
        activeScheme: classicSchemeName,
      );
    }
    for (final s in schemes) {
      if (s.name == name) {
        if (s.scope == IconSchemeScope.all) {
          return copyWith(
            icons: Map.of(s.icons),
            style: s.style,
            activeScheme: name,
          );
        }
        // Scoped scheme merges into its group only; other groups
        // keep their current assignments.
        final next = {
          for (final e in icons.entries)
            if (!iconSchemeScopeCovers(s.scope, e.key)) e.key: e.value,
          ...s.icons,
        };
        return copyWith(icons: next, style: s.style, activeScheme: name);
      }
    }
    return null;
  }

  /// Duplicate a saved scheme under a fresh "name copy" name.
  CustomIconsConfig duplicateScheme(String name) {
    for (final s in schemes) {
      if (s.name != name) continue;
      var copyName = '$name copy';
      var i = 2;
      while (schemes.any((e) => e.name == copyName)) {
        copyName = '$name copy ${i++}';
      }
      return copyWith(
        schemes: [
          ...schemes,
          IconScheme(
            name: copyName,
            scope: s.scope,
            icons: Map.of(s.icons),
            style: s.style,
          ),
        ],
      );
    }
    return this;
  }

  /// Declarative scheme package (no code). Image/SVG values are
  /// reduced to basenames so device-local paths never leak; the
  /// component layer may embed small files as base64 `dataBase64`
  /// for portability (see portableIconSchemePackage).
  Map<String, dynamic>? exportScheme(String name) {
    for (final s in schemes) {
      if (s.name == name) return _schemePackage(s);
    }
    return null;
  }

  /// Package of the *currently applied* icons, whether or not a
  /// scheme is active (direct slot edits detach activeScheme, and
  /// theme export must still carry what the user sees).
  Map<String, dynamic> exportCurrentScheme({String name = 'Current icons'}) =>
      _schemePackage(
        IconScheme(name: name, icons: Map.of(icons), style: style),
      );

  static String _basename(String path) => path.split(RegExp(r'[/\\]')).last;

  static Map<String, dynamic> _portableSpec(CustomIconSpec spec) {
    final m = spec.toMap();
    if (spec.kind == CustomIconKind.image || spec.kind == CustomIconKind.svg) {
      m['value'] = _basename(spec.value);
      if (spec.activeValue != null) {
        m['activeValue'] = _basename(spec.activeValue!);
      }
    }
    return m;
  }

  Map<String, dynamic> _schemePackage(IconScheme s) => {
    'format': 'venera-icon-scheme',
    'packageVersion': 1,
    'scheme': {
      'name': s.name,
      'scope': s.scope.name,
      'icons': {for (final e in s.icons.entries) e.key: _portableSpec(e.value)},
      'style': s.style.toMap(),
    },
  };

  /// Import a scheme package; null when malformed/foreign.
  CustomIconsConfig? importScheme(Object? raw) {
    if (raw is! Map) return null;
    if (raw['format'] != 'venera-icon-scheme') return null;
    if (raw['packageVersion'] != 1) return null;
    final scheme = IconScheme.parse(raw['scheme']);
    if (scheme == null || scheme.name == classicSchemeName) return null;
    return copyWith(
      schemes: [
        for (final s in schemes)
          if (s.name != scheme.name) s,
        scheme,
      ],
    );
  }

  CustomIconsConfig deleteScheme(String name) => copyWith(
    schemes: [
      for (final s in schemes)
        if (s.name != name) s,
    ],
    clearActiveScheme: activeScheme == name,
  );

  CustomIconsConfig resetAll() =>
      copyWith(icons: const {}, clearActiveScheme: true);
}
