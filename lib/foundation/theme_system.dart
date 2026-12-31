import 'dart:math' as math;

/// Pure theme model: no Flutter, no `appdata` import (avoids a cycle —
/// the integrator reads/writes [themeSystemPrefsKey] itself and hands
/// the raw value to [ThemeSystemConfig.parse]).
///
/// All colors are 32-bit ARGB ints (`0xAARRGGBB`), ready for
/// `Color(value)` at the UI layer. A 24-bit `0xRRGGBB` value is
/// normalized by adding an opaque alpha channel.
///
/// Resolution priority (see [ThemeSystemConfig.resolve]):
/// 1. Manual holiday override (including an explicit `none`, which
///    suppresses the automatic holiday).
/// 2. Automatic holiday for the local date, but only over the
///    [ThemePreset.standard] base preset — an explicitly chosen
///    high-contrast or custom preset is never silently replaced.
/// 3. The selected base preset (holiday, high-contrast, custom, ...).
/// Dynamic (system) color is opt-in and only applies when the
/// effective preset is [ThemePreset.standard]; the static preset
/// colors remain the fallback when dynamic color is unavailable.
const themeSystemPrefsKey = 'themeSystemPrefs';

enum HolidayTheme { none, christmas, halloween, newYear }

enum ThemePreset {
  standard,
  sageGreen,
  warmPaper,
  mistBlue,
  softCharcoal,
  christmas,
  halloween,
  newYear,
  windows,
  blackWhite,
  whiteBlack,
  eink,
  darkContrast,
  custom,
}

/// Where the standard theme's seed color comes from. Static is the
/// default; dynamic (system wallpaper) color must be opted into.
enum ThemeColorSource { staticColor, dynamicColor }

enum ReaderToolbarColorMode { follow, independent }

extension HolidayThemeX on HolidayTheme {
  /// Canonical serialized form (`newYear` is stored as `newyear`).
  String get storageName => switch (this) {
    HolidayTheme.newYear => 'newyear',
    _ => name,
  };

  String get labelKey => switch (this) {
    HolidayTheme.none => 'None',
    HolidayTheme.christmas => 'Christmas',
    HolidayTheme.halloween => 'Halloween',
    HolidayTheme.newYear => 'New Year',
  };

  ThemePreset? get preset => switch (this) {
    HolidayTheme.none => null,
    HolidayTheme.christmas => ThemePreset.christmas,
    HolidayTheme.halloween => ThemePreset.halloween,
    HolidayTheme.newYear => ThemePreset.newYear,
  };

  static HolidayTheme? fromStorageName(dynamic raw) {
    if (raw is! String) return null;
    return switch (raw.trim()) {
      'none' => HolidayTheme.none,
      'christmas' => HolidayTheme.christmas,
      'halloween' => HolidayTheme.halloween,
      'newyear' || 'newYear' || 'new_year' => HolidayTheme.newYear,
      _ => null,
    };
  }
}

extension ThemePresetX on ThemePreset {
  String get storageName => switch (this) {
    ThemePreset.newYear => 'newyear',
    _ => name,
  };

  String get labelKey => switch (this) {
    ThemePreset.standard => 'Venera Classic',
    ThemePreset.sageGreen => 'Eye-care sage green',
    ThemePreset.warmPaper => 'Eye-care warm paper',
    ThemePreset.mistBlue => 'Eye-care mist blue',
    ThemePreset.softCharcoal => 'Eye-care soft charcoal',
    ThemePreset.christmas => 'Christmas',
    ThemePreset.halloween => 'Halloween',
    ThemePreset.newYear => 'New Year',
    ThemePreset.windows => 'Windows high contrast',
    ThemePreset.blackWhite => 'Black background white text',
    ThemePreset.whiteBlack => 'White background black text',
    ThemePreset.eink => 'E-ink',
    ThemePreset.darkContrast => 'Dark high contrast',
    ThemePreset.custom => 'Custom',
  };

  bool get isEyeCare =>
      this == ThemePreset.sageGreen ||
      this == ThemePreset.warmPaper ||
      this == ThemePreset.mistBlue ||
      this == ThemePreset.softCharcoal;

  bool get isHoliday =>
      this == ThemePreset.christmas ||
      this == ThemePreset.halloween ||
      this == ThemePreset.newYear;

  bool get isHighContrast =>
      this == ThemePreset.windows ||
      this == ThemePreset.blackWhite ||
      this == ThemePreset.whiteBlack ||
      this == ThemePreset.eink ||
      this == ThemePreset.darkContrast;

  HolidayTheme get holiday => switch (this) {
    ThemePreset.christmas => HolidayTheme.christmas,
    ThemePreset.halloween => HolidayTheme.halloween,
    ThemePreset.newYear => HolidayTheme.newYear,
    _ => HolidayTheme.none,
  };

  static ThemePreset? fromStorageName(dynamic raw) {
    if (raw is! String) return null;
    final value = raw.trim();
    if (value == 'newyear' || value == 'new_year') {
      return ThemePreset.newYear;
    }
    for (final preset in ThemePreset.values) {
      if (preset.name == value) return preset;
    }
    return null;
  }
}

extension ThemeColorSourceX on ThemeColorSource {
  String get storageName => switch (this) {
    ThemeColorSource.staticColor => 'static',
    ThemeColorSource.dynamicColor => 'dynamic',
  };

  static ThemeColorSource? fromStorageName(dynamic raw) {
    if (raw is! String) return null;
    return switch (raw.trim()) {
      'static' || 'staticColor' => ThemeColorSource.staticColor,
      'dynamic' || 'dynamicColor' => ThemeColorSource.dynamicColor,
      _ => null,
    };
  }
}

/// Normalizes a color int: `0xRRGGBB` gains opaque alpha, values
/// outside `0..0xFFFFFFFF` are rejected.
int? normalizeThemeColor(dynamic raw) {
  int? value;
  if (raw is int) {
    value = raw;
  } else if (raw is num && raw.isFinite && raw == raw.truncateToDouble()) {
    value = raw.toInt();
  } else if (raw is String) {
    var text = raw.trim();
    if (text.startsWith('#')) text = text.substring(1);
    if (text.startsWith('0x') || text.startsWith('0X')) {
      text = text.substring(2);
    }
    value = int.tryParse(text, radix: 16);
  }
  if (value == null || value < 0 || value > 0xFFFFFFFF) return null;
  return value <= 0xFFFFFF ? value | 0xFF000000 : value;
}

/// WCAG relative luminance of an ARGB color (alpha ignored).
double themeColorLuminance(int color) {
  double channel(int shift) {
    final c = ((color >> shift) & 0xFF) / 255.0;
    return c <= 0.03928
        ? c / 12.92
        : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0);
}

/// WCAG contrast ratio in `1..21`.
double themeContrastRatio(int a, int b) {
  final la = themeColorLuminance(a);
  final lb = themeColorLuminance(b);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

/// The color set of one preset. [text] is the foreground on
/// [background]/[surface]; [onPrimary] is the foreground on [primary].
class ThemePresetColors {
  const ThemePresetColors({
    required this.primary,
    required this.secondary,
    required this.background,
    required this.surface,
    required this.text,
    required this.onPrimary,
    required this.isDark,
  });

  final int primary;
  final int secondary;
  final int background;
  final int surface;
  final int text;
  final int onPrimary;

  /// Brightness hint for `ThemeData.brightness` / status-bar icons.
  final bool isDark;

  int get accent => secondary;
  int get onBackground => text;
  int get onSurface => text;

  ThemePresetColors copyWith({
    int? primary,
    int? secondary,
    int? background,
    int? surface,
    int? text,
    int? onPrimary,
    bool? isDark,
  }) {
    return ThemePresetColors(
      primary: primary ?? this.primary,
      secondary: secondary ?? this.secondary,
      background: background ?? this.background,
      surface: surface ?? this.surface,
      text: text ?? this.text,
      onPrimary: onPrimary ?? this.onPrimary,
      isDark: isDark ?? this.isDark,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ThemePresetColors &&
      primary == other.primary &&
      secondary == other.secondary &&
      background == other.background &&
      surface == other.surface &&
      text == other.text &&
      onPrimary == other.onPrimary &&
      isDark == other.isDark;

  @override
  int get hashCode => Object.hash(
    primary,
    secondary,
    background,
    surface,
    text,
    onPrimary,
    isDark,
  );
}

/// Built-in preset palettes. [ThemePreset.custom] maps to the standard
/// palette here; user colors are overlaid by
/// [ThemeSystemConfig.effectiveColors].
const Map<ThemePreset, ThemePresetColors> themePresetColors = {
  ThemePreset.standard: ThemePresetColors(
    primary: 0xFF1565C0,
    secondary: 0xFF00838F,
    background: 0xFFFFFFFF,
    surface: 0xFFF5F7FA,
    text: 0xFF111418,
    onPrimary: 0xFFFFFFFF,
    isDark: false,
  ),
  ThemePreset.sageGreen: ThemePresetColors(
    primary: 0xFF2E6B4F,
    secondary: 0xFF5B8C5A,
    background: 0xFFEAF3EC,
    surface: 0xFFF4F8F1,
    text: 0xFF1E3328,
    onPrimary: 0xFFFFFFFF,
    isDark: false,
  ),
  ThemePreset.warmPaper: ThemePresetColors(
    primary: 0xFF7A4E21,
    secondary: 0xFFB07D4F,
    background: 0xFFF7EEDD,
    surface: 0xFFFFF8EA,
    text: 0xFF3B2A1A,
    onPrimary: 0xFFFFFFFF,
    isDark: false,
  ),
  ThemePreset.mistBlue: ThemePresetColors(
    primary: 0xFF35618E,
    secondary: 0xFF6A93B5,
    background: 0xFFEAF1F7,
    surface: 0xFFF5F8FB,
    text: 0xFF1D2E3D,
    onPrimary: 0xFFFFFFFF,
    isDark: false,
  ),
  ThemePreset.softCharcoal: ThemePresetColors(
    primary: 0xFF7FB5A3,
    secondary: 0xFFA8C3B8,
    background: 0xFF17201D,
    surface: 0xFF202B27,
    text: 0xFFE3EDE8,
    onPrimary: 0xFF10201B,
    isDark: true,
  ),
  ThemePreset.christmas: ThemePresetColors(
    primary: 0xFFB71C1C,
    secondary: 0xFF1B5E20,
    background: 0xFFFFF8E7,
    surface: 0xFFFFF3D6,
    text: 0xFF2E1A12,
    onPrimary: 0xFFFFFFFF,
    isDark: false,
  ),
  ThemePreset.halloween: ThemePresetColors(
    primary: 0xFFFF8F00,
    secondary: 0xFFCE93D8,
    background: 0xFF160A24,
    surface: 0xFF241038,
    text: 0xFFFFE0B2,
    onPrimary: 0xFF000000,
    isDark: true,
  ),
  ThemePreset.newYear: ThemePresetColors(
    primary: 0xFFFFC107,
    secondary: 0xFFEF9A9A,
    background: 0xFF0B1026,
    surface: 0xFF161D3D,
    text: 0xFFFFF8E1,
    onPrimary: 0xFF000000,
    isDark: true,
  ),
  // Windows high-contrast (black theme): black ground, white text,
  // yellow primary, cyan secondary.
  ThemePreset.windows: ThemePresetColors(
    primary: 0xFFFFFF00,
    secondary: 0xFF00FFFF,
    background: 0xFF000000,
    surface: 0xFF000000,
    text: 0xFFFFFFFF,
    onPrimary: 0xFF000000,
    isDark: true,
  ),
  ThemePreset.blackWhite: ThemePresetColors(
    primary: 0xFFFFFFFF,
    secondary: 0xFFFFFFFF,
    background: 0xFF000000,
    surface: 0xFF000000,
    text: 0xFFFFFFFF,
    onPrimary: 0xFF000000,
    isDark: true,
  ),
  ThemePreset.whiteBlack: ThemePresetColors(
    primary: 0xFF000000,
    secondary: 0xFF000000,
    background: 0xFFFFFFFF,
    surface: 0xFFFFFFFF,
    text: 0xFF000000,
    onPrimary: 0xFFFFFFFF,
    isDark: false,
  ),
  ThemePreset.eink: ThemePresetColors(
    primary: 0xFF212121,
    secondary: 0xFF616161,
    background: 0xFFF7F7F2,
    surface: 0xFFFFFFFF,
    text: 0xFF111111,
    onPrimary: 0xFFFFFFFF,
    isDark: false,
  ),
  ThemePreset.darkContrast: ThemePresetColors(
    primary: 0xFF00E5FF,
    secondary: 0xFFFFFF00,
    background: 0xFF000000,
    surface: 0xFF101010,
    text: 0xFFFFFFFF,
    onPrimary: 0xFF000000,
    isDark: true,
  ),
  ThemePreset.custom: ThemePresetColors(
    primary: 0xFF1565C0,
    secondary: 0xFF00838F,
    background: 0xFFFFFFFF,
    surface: 0xFFF5F7FA,
    text: 0xFF111418,
    onPrimary: 0xFFFFFFFF,
    isDark: false,
  ),
};

/// Opposite-brightness variants so every non-fixed preset supports
/// light/dark mode (driven by the legacy `theme_mode` setting).
/// High-contrast presets are intentionally fixed and absent here.
const Map<ThemePreset, ThemePresetColors> themePresetAltColors = {
  ThemePreset.standard: ThemePresetColors(
    primary: 0xFF90CAF9,
    secondary: 0xFF80DEEA,
    background: 0xFF101418,
    surface: 0xFF171D24,
    text: 0xFFE6EDF3,
    onPrimary: 0xFF0B2A4A,
    isDark: true,
  ),
  ThemePreset.sageGreen: ThemePresetColors(
    primary: 0xFF8FC7A8,
    secondary: 0xFFA9CFA4,
    background: 0xFF14211A,
    surface: 0xFF1C2E23,
    text: 0xFFDCEEE2,
    onPrimary: 0xFF10241A,
    isDark: true,
  ),
  ThemePreset.warmPaper: ThemePresetColors(
    primary: 0xFFE0B27A,
    secondary: 0xFFC99A63,
    background: 0xFF241A10,
    surface: 0xFF31241A,
    text: 0xFFF3E4CC,
    onPrimary: 0xFF2A1A08,
    isDark: true,
  ),
  ThemePreset.mistBlue: ThemePresetColors(
    primary: 0xFF93BEE0,
    secondary: 0xFFA8C6DE,
    background: 0xFF121E2A,
    surface: 0xFF1A2A3A,
    text: 0xFFDCEAF5,
    onPrimary: 0xFF0E2438,
    isDark: true,
  ),
  ThemePreset.softCharcoal: ThemePresetColors(
    primary: 0xFF2E6B5E,
    secondary: 0xFF4E7D6B,
    background: 0xFFEDF2EF,
    surface: 0xFFF7FAF8,
    text: 0xFF1E2B27,
    onPrimary: 0xFFFFFFFF,
    isDark: false,
  ),
  ThemePreset.christmas: ThemePresetColors(
    primary: 0xFFFF8A80,
    secondary: 0xFF81C784,
    background: 0xFF1E1210,
    surface: 0xFF2A1A16,
    text: 0xFFFFE9D6,
    onPrimary: 0xFF3A0D0D,
    isDark: true,
  ),
  ThemePreset.halloween: ThemePresetColors(
    primary: 0xFF7B1FA2,
    secondary: 0xFFEF6C00,
    background: 0xFFFFF3E0,
    surface: 0xFFFFE8CC,
    text: 0xFF31124D,
    onPrimary: 0xFFFFFFFF,
    isDark: false,
  ),
  ThemePreset.newYear: ThemePresetColors(
    primary: 0xFF8E6B00,
    secondary: 0xFFB71C1C,
    background: 0xFFFFF8E1,
    surface: 0xFFFFF1C4,
    text: 0xFF2A2108,
    onPrimary: 0xFFFFFFFF,
    isDark: false,
  ),
  ThemePreset.custom: ThemePresetColors(
    primary: 0xFF90CAF9,
    secondary: 0xFF80DEEA,
    background: 0xFF101418,
    surface: 0xFF171D24,
    text: 0xFFE6EDF3,
    onPrimary: 0xFF0B2A4A,
    isDark: true,
  ),
};

/// Palette for [preset] in the requested brightness. Fixed
/// high-contrast presets ignore [dark].
ThemePresetColors themePresetColorsFor(
  ThemePreset preset, {
  bool dark = false,
}) {
  final base = themePresetColors[preset]!;
  if (base.isDark == dark) return base;
  return themePresetAltColors[preset] ?? base;
}

/// Black or white, whichever contrasts more on [background].
int themeReadableOn(int background) =>
    themeContrastRatio(background, 0xFF000000) >=
        themeContrastRatio(background, 0xFFFFFFFF)
    ? 0xFF000000
    : 0xFFFFFFFF;

/// User-picked colors for [ThemePreset.custom]. Any field may be left
/// unset and falls back to the standard palette.
class ThemeCustomColors {
  ThemeCustomColors({int? primary, int? background, int? text})
    : primary = normalizeThemeColor(primary),
      background = normalizeThemeColor(background),
      text = normalizeThemeColor(text);

  final int? primary;
  final int? background;
  final int? text;

  bool get isEmpty => primary == null && background == null && text == null;
  bool get isComplete => primary != null && background != null && text != null;

  /// Overlays the set fields onto [fallback]. Surface follows a custom
  /// background so cards do not keep the standard tint.
  ThemePresetColors applyTo(ThemePresetColors fallback) {
    return fallback.copyWith(
      primary: primary,
      background: background,
      surface: background,
      text: text,
    );
  }

  ThemeCustomColors copyWith({
    int? primary,
    int? background,
    int? text,
    bool clearPrimary = false,
    bool clearBackground = false,
    bool clearText = false,
  }) {
    return ThemeCustomColors(
      primary: clearPrimary ? null : (primary ?? this.primary),
      background: clearBackground ? null : (background ?? this.background),
      text: clearText ? null : (text ?? this.text),
    );
  }

  Map<String, dynamic> toMap() => {
    if (primary != null) 'primary': primary,
    if (background != null) 'background': background,
    if (text != null) 'text': text,
  };

  factory ThemeCustomColors.fromMap(dynamic raw) {
    if (raw is! Map) return ThemeCustomColors();
    return ThemeCustomColors(
      primary: normalizeThemeColor(raw['primary']),
      background: normalizeThemeColor(raw['background']),
      text: normalizeThemeColor(raw['text']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ThemeCustomColors &&
      primary == other.primary &&
      background == other.background &&
      text == other.text;

  @override
  int get hashCode => Object.hash(primary, background, text);

  @override
  String toString() => 'ThemeCustomColors${toMap()}';
}

/// A background image layer (global app background or per-page
/// background). [path] is an opaque local file path owned by the
/// integrator; null means no image.
class ThemeBackgroundConfig {
  ThemeBackgroundConfig({String? path, double opacity = 1.0, double blur = 0.0})
    : path = _cleanPath(path),
      opacity = _clampFinite(opacity, 0.0, 1.0, 1.0),
      blur = _clampFinite(blur, 0.0, maxBlur, 0.0);

  static const double maxBlur = 50.0;

  final String? path;

  /// `0..1`.
  final double opacity;

  /// Blur sigma `0..50`.
  final double blur;

  bool get enabled => path != null;

  ThemeBackgroundConfig copyWith({
    String? path,
    double? opacity,
    double? blur,
    bool clearPath = false,
  }) {
    return ThemeBackgroundConfig(
      path: clearPath ? null : (path ?? this.path),
      opacity: opacity ?? this.opacity,
      blur: blur ?? this.blur,
    );
  }

  Map<String, dynamic> toMap() => {
    if (path != null) 'path': path,
    'opacity': opacity,
    'blur': blur,
  };

  factory ThemeBackgroundConfig.fromMap(dynamic raw) {
    if (raw is String) return ThemeBackgroundConfig(path: raw);
    if (raw is! Map) return ThemeBackgroundConfig();
    return ThemeBackgroundConfig(
      path: raw['path'] is String ? raw['path'] as String : null,
      opacity: _parseDouble(raw['opacity'], 1.0),
      blur: _parseDouble(raw['blur'], 0.0),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ThemeBackgroundConfig &&
      path == other.path &&
      opacity == other.opacity &&
      blur == other.blur;

  @override
  int get hashCode => Object.hash(path, opacity, blur);

  @override
  String toString() => 'ThemeBackgroundConfig${toMap()}';
}

/// Per-comic appearance override, keyed in
/// [ThemeSystemConfig.comicAppearances] by `sourceKey@id`.
class ComicAppearance {
  ComicAppearance({String? name, String? coverPath, String? backgroundPath})
    : name = _cleanText(name, 200),
      coverPath = _cleanPath(coverPath),
      backgroundPath = _cleanPath(backgroundPath);

  /// Display-name override.
  final String? name;

  /// Cover image path override (serialized as `cover`).
  final String? coverPath;

  /// Background image path override (serialized as `background`).
  final String? backgroundPath;

  bool get isEmpty =>
      name == null && coverPath == null && backgroundPath == null;

  ComicAppearance copyWith({
    String? name,
    String? coverPath,
    String? backgroundPath,
    bool clearName = false,
    bool clearCover = false,
    bool clearBackground = false,
  }) {
    return ComicAppearance(
      name: clearName ? null : (name ?? this.name),
      coverPath: clearCover ? null : (coverPath ?? this.coverPath),
      backgroundPath: clearBackground
          ? null
          : (backgroundPath ?? this.backgroundPath),
    );
  }

  Map<String, dynamic> toMap() => {
    if (name != null) 'name': name,
    if (coverPath != null) 'cover': coverPath,
    if (backgroundPath != null) 'background': backgroundPath,
  };

  factory ComicAppearance.fromMap(dynamic raw) {
    if (raw is! Map) return ComicAppearance();
    String? str(dynamic v) => v is String ? v : null;
    return ComicAppearance(
      name: str(raw['name']),
      coverPath: str(raw['cover']) ?? str(raw['coverPath']),
      backgroundPath: str(raw['background']) ?? str(raw['backgroundPath']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ComicAppearance &&
      name == other.name &&
      coverPath == other.coverPath &&
      backgroundPath == other.backgroundPath;

  @override
  int get hashCode => Object.hash(name, coverPath, backgroundPath);

  @override
  String toString() => 'ComicAppearance${toMap()}';
}

/// A user-saved theme in the library (Theme Studio). [snapshot] is a
/// declarative config map without the library itself (no recursion,
/// no code). Applying it never touches comic appearances.
class SavedTheme {
  SavedTheme({required String name, required Map<String, dynamic> snapshot})
    : name = _cleanText(name, 60) ?? 'Theme',
      snapshot = Map.unmodifiable(snapshot);
  final String name;
  final Map<String, dynamic> snapshot;
  Map<String, dynamic> toMap() => {'name': name, 'snapshot': snapshot};
  static SavedTheme? fromMap(dynamic raw) {
    if (raw is! Map || raw['snapshot'] is! Map) return null;
    return SavedTheme(
      name: raw['name']?.toString() ?? 'Theme',
      snapshot: Map<String, dynamic>.from(raw['snapshot'] as Map),
    );
  }
}

/// The outcome of [ThemeSystemConfig.resolve] for one moment in time.
class ResolvedTheme {
  const ResolvedTheme({
    required this.preset,
    required this.holiday,
    required this.colors,
    required this.useDynamicColor,
    required this.readerToolbarColor,
    required this.fontScale,
  });

  /// Effective preset after manual/auto holiday resolution.
  final ThemePreset preset;

  /// Effective holiday (`none` when no holiday theme is active).
  final HolidayTheme holiday;

  /// Static colors for [preset] (custom colors already overlaid).
  /// Also the fallback when [useDynamicColor] is true but the system
  /// provides no dynamic scheme.
  final ThemePresetColors colors;

  /// True only when dynamic color was opted into *and* the effective
  /// preset is standard.
  final bool useDynamicColor;

  /// Resolved reader toolbar background color (ARGB int).
  final int readerToolbarColor;

  final double fontScale;

  bool get isEyeCare => preset.isEyeCare;

  bool get isHoliday => holiday != HolidayTheme.none;
  bool get isDark => colors.isDark;
}

/// What the loading screen shows: full image background, a small
/// centered custom icon (Icon Studio `loading` slot), or both.
enum LoadingDisplayMode { image, icon, imageWithIcon }

enum LoadingIconAnimation { none, spin, pulse, bounce }

const _unset = Object();

class ThemeSystemConfig {
  ThemeSystemConfig({
    this.preset = ThemePreset.standard,
    this.holidayAutoEnabled = false,
    this.manualHolidayOverride,
    this.colorSource = ThemeColorSource.staticColor,
    ThemeCustomColors? customColors,
    double fontScale = 1.0,
    this.readerToolbarMode = ReaderToolbarColorMode.follow,
    int? readerToolbarColor,
    ThemeBackgroundConfig? globalBackground,
    ThemeBackgroundConfig? pageBackground,
    List<String> loadingImagePaths = const [],
    int loadingIntervalMs = defaultLoadingIntervalMs,
    this.loadingRandom = false,
    this.loadingDisplayMode = LoadingDisplayMode.image,
    this.loadingIconAnimation = LoadingIconAnimation.pulse,
    double loadingIconSize = 72,
    this.dynamicEffects = false,
    Map<String, ThemeBackgroundConfig> pageBackgrounds = const {},
    Map<String, ComicAppearance> comicAppearances = const {},
    List<SavedTheme> savedThemes = const [],
    List<String> extraBackgroundPaths = const [],
    this.gradientOverlay = false,
    String? customFontPath,
    this.scheduleEnabled = false,
    int scheduleStartHour = 19,
    int scheduleEndHour = 7,
    this.schedulePreset = ThemePreset.softCharcoal,
  }) : customColors = customColors ?? ThemeCustomColors(),
       fontScale = clampFontScale(fontScale),
       readerToolbarColor = normalizeThemeColor(readerToolbarColor),
       globalBackground = globalBackground ?? ThemeBackgroundConfig(),
       pageBackground = pageBackground ?? ThemeBackgroundConfig(),
       loadingImagePaths = List.unmodifiable(
         _cleanPaths(loadingImagePaths, maxLoadingImages),
       ),
       loadingIconSize = loadingIconSize.isFinite
           ? loadingIconSize.clamp(24.0, 160.0)
           : 72.0,
       loadingIntervalMs = loadingIntervalMs.clamp(
         minLoadingIntervalMs,
         maxLoadingIntervalMs,
       ),
       pageBackgrounds = Map.unmodifiable({
         for (final e in pageBackgrounds.entries)
           if (e.key.trim().isNotEmpty && e.value.enabled)
             e.key.trim(): e.value,
       }),
       comicAppearances = Map.unmodifiable(
         _cleanComicAppearances(comicAppearances),
       ),
       savedThemes = List.unmodifiable(savedThemes.take(50)),
       extraBackgroundPaths = List.unmodifiable(
         _cleanPaths(extraBackgroundPaths, 8),
       ),
       customFontPath = _cleanPath(customFontPath),
       scheduleStartHour = scheduleStartHour.clamp(0, 23),
       scheduleEndHour = scheduleEndHour.clamp(0, 23);

  static const int version = 1;
  static const double minFontScale = 0.8;
  static const double maxFontScale = 1.6;
  static const int minLoadingIntervalMs = 500;
  static const int maxLoadingIntervalMs = 30000;
  static const int defaultLoadingIntervalMs = 3000;
  static const int maxLoadingImages = 50;

  /// Base preset chosen by the user.
  final ThemePreset preset;

  /// Automatic holiday themes; off by default so the original
  /// pre-theme style is the out-of-box default.
  final bool holidayAutoEnabled;

  /// Manual holiday override. Null = automatic; [HolidayTheme.none]
  /// forces no holiday; a holiday forces that holiday regardless of
  /// date and [holidayAutoEnabled].
  final HolidayTheme? manualHolidayOverride;

  /// Static by default; dynamic color is opt-in.
  final ThemeColorSource colorSource;

  final ThemeCustomColors customColors;

  /// Clamped to [minFontScale]..[maxFontScale].
  final double fontScale;

  final ReaderToolbarColorMode readerToolbarMode;

  /// Toolbar color for [ReaderToolbarColorMode.independent].
  final int? readerToolbarColor;

  final ThemeBackgroundConfig globalBackground;
  final ThemeBackgroundConfig pageBackground;

  /// Loading-screen images (local paths), deduplicated, order kept.
  final List<String> loadingImagePaths;

  /// How long each loading image shows, clamped to
  /// [minLoadingIntervalMs]..[maxLoadingIntervalMs].
  final int loadingIntervalMs;

  /// Pick loading images at random instead of sequentially.
  final bool loadingRandom;

  /// Image background vs centered custom loading icon vs both.
  /// Default [LoadingDisplayMode.image] preserves prior behavior.
  final LoadingDisplayMode loadingDisplayMode;
  final LoadingIconAnimation loadingIconAnimation;

  /// Centered loading icon size, clamped 24-160.
  final double loadingIconSize;

  /// Animated holiday overlay / gif playback emphasis; off = static.
  final bool dynamicEffects;

  /// Per-page background overrides keyed by page id (home/favorites/
  /// history/explore/settings/detail...), priority over global.
  final Map<String, ThemeBackgroundConfig> pageBackgrounds;

  ThemeBackgroundConfig backgroundForPage(String? pageId) {
    if (pageId != null && pageBackgrounds[pageId]?.enabled == true) {
      return pageBackgrounds[pageId]!;
    }
    if (pageBackground.enabled) return pageBackground;
    return globalBackground;
  }

  /// Per-comic overrides keyed by `sourceKey@id`; empty entries and
  /// malformed keys are dropped.
  final Map<String, ComicAppearance> comicAppearances;

  /// Theme Library: user-saved themes (Studio).
  final List<SavedTheme> savedThemes;

  /// Extra wallpaper layers composited over the base background
  /// (image/GIF, cover-cropped, decreasing opacity).
  final List<String> extraBackgroundPaths;

  /// Declarative gradient overlay effect over the wallpaper.
  final bool gradientOverlay;

  /// Imported font file (ttf/otf), loaded via FontLoader at runtime.
  final String? customFontPath;

  /// Daily scheduler: [schedulePreset] applies between start/end
  /// local hours (wraps midnight), below manual holiday override.
  final bool scheduleEnabled;
  final int scheduleStartHour;
  final int scheduleEndHour;
  final ThemePreset schedulePreset;

  bool scheduleActiveAt(DateTime now) {
    if (!scheduleEnabled) return false;
    final h = now.hour;
    return scheduleStartHour <= scheduleEndHour
        ? h >= scheduleStartHour && h < scheduleEndHour
        : h >= scheduleStartHour || h < scheduleEndHour;
  }

  /// Snapshot for the library/package: declarative, no library, no
  /// per-comic appearances.
  Map<String, dynamic> snapshotMap() {
    final m = toMap();
    m.remove('savedThemes');
    m.remove('comicAppearances');
    return m;
  }

  ThemeSystemConfig saveCurrentAs(String name) {
    final entry = SavedTheme(name: name, snapshot: snapshotMap());
    return copyWith(
      savedThemes: [
        for (final t in savedThemes)
          if (t.name != entry.name) t,
        entry,
      ],
    );
  }

  ThemeSystemConfig? applySavedTheme(String name) {
    for (final t in savedThemes) {
      if (t.name == name) {
        final applied = ThemeSystemConfig.fromMap(t.snapshot);
        return applied.copyWith(
          savedThemes: savedThemes,
          comicAppearances: comicAppearances,
        );
      }
    }
    return null;
  }

  ThemeSystemConfig deleteSavedTheme(String name) => copyWith(
    savedThemes: [
      for (final t in savedThemes)
        if (t.name != name) t,
    ],
  );

  /// Declarative theme package (JSON-serializable, no code/assets).
  /// [iconScheme] optionally references an Icon Studio scheme
  /// (declarative map from CustomIconsConfig.exportScheme, or a
  /// {'name': ...} reference); carried verbatim, validated on the
  /// icon side at import.
  Map<String, dynamic> exportPackage(
    String name, {
    Map<String, dynamic>? iconScheme,
  }) {
    // Strip device-local paths from the exported snapshot: only
    // basenames travel, so no local directory layout leaks. Missing
    // files on the importing device degrade to defaults.
    String base(Object? v) => v is String ? v.split(RegExp(r'[/\\]')).last : '';
    Map<String, dynamic> bg(Object? v) {
      if (v is! Map) return {};
      final m = v.cast<String, dynamic>();
      return {...m, if (m['path'] != null) 'path': base(m['path'])};
    }

    final theme = snapshotMap();
    theme['globalBackground'] = bg(theme['globalBackground']);
    theme['pageBackground'] = bg(theme['pageBackground']);
    if (theme['pageBackgrounds'] is Map) {
      theme['pageBackgrounds'] = {
        for (final e in (theme['pageBackgrounds'] as Map).entries)
          e.key: bg(e.value),
      };
    }
    theme['loadingImagePaths'] = [for (final p in loadingImagePaths) base(p)];
    theme['extraBackgroundPaths'] = [
      for (final p in extraBackgroundPaths) base(p),
    ];
    theme.remove('customFontPath');
    return {
      'format': 'venera-theme',
      'packageVersion': 1,
      'name': _cleanText(name, 60) ?? 'Theme',
      'theme': theme,
      if (iconScheme != null) 'iconScheme': iconScheme,
    };
  }

  static Map<String, dynamic>? extractIconScheme(dynamic raw) {
    if (raw is! Map || raw['format'] != 'venera-theme') return null;
    final v = raw['iconScheme'];
    return v is Map ? v.cast<String, dynamic>() : null;
  }

  /// Validates and imports a package; null when malformed/foreign.
  static ThemeSystemConfig? importPackage(dynamic raw) {
    if (raw is! Map) return null;
    if (raw['format'] != 'venera-theme') return null;
    if (raw['packageVersion'] != 1) return null;
    if (raw['theme'] is! Map) return null;
    return ThemeSystemConfig.fromMap(raw['theme']);
  }

  bool get useDynamicColor => colorSource == ThemeColorSource.dynamicColor;

  static double clampFontScale(double value) =>
      _clampFinite(value, minFontScale, maxFontScale, 1.0);

  // ---- Holiday resolution ----

  /// Holiday for a *local* date (the caller passes a local [DateTime];
  /// only its month/day fields are read). Ranges are inclusive:
  /// Christmas Dec 20–26, Halloween Oct 25–31, New Year Dec 31–Jan 2.
  /// The ranges do not overlap today; check order fixes the priority
  /// (New Year > Christmas > Halloween) if they ever do.
  static HolidayTheme holidayForDate(DateTime date) {
    final month = date.month;
    final day = date.day;
    if ((month == 12 && day == 31) || (month == 1 && day <= 2)) {
      return HolidayTheme.newYear;
    }
    if (month == 12 && day >= 20 && day <= 26) {
      return HolidayTheme.christmas;
    }
    if (month == 10 && day >= 25) return HolidayTheme.halloween;
    return HolidayTheme.none;
  }

  /// Effective holiday at [now] (local time; defaults to now).
  HolidayTheme effectiveHoliday([DateTime? now]) {
    final manual = manualHolidayOverride;
    if (manual != null) return manual;
    if (!holidayAutoEnabled) return HolidayTheme.none;
    return holidayForDate(now ?? DateTime.now());
  }

  /// Effective preset at [now]. A manual holiday always wins; an
  /// automatic holiday only replaces the standard base preset, so an
  /// explicit high-contrast/custom choice is preserved. A holiday
  /// chosen as the base preset itself stays until changed.
  ThemePreset effectivePreset([DateTime? now]) {
    final manual = manualHolidayOverride;
    if (manual != null) return manual.preset ?? preset;
    if (scheduleActiveAt(now ?? DateTime.now())) return schedulePreset;
    if (preset == ThemePreset.standard) {
      return effectiveHoliday(now).preset ?? preset;
    }
    return preset;
  }

  /// Static colors for the effective preset at [now], with custom
  /// colors overlaid when the effective preset is custom.
  ThemePresetColors effectiveColors([DateTime? now, bool dark = false]) {
    final effective = effectivePreset(now);
    final base = themePresetColorsFor(effective, dark: dark);
    if (effective != ThemePreset.custom) return base;
    final overlaid = customColors.applyTo(base);
    // Custom surface/text must stay readable on a custom background:
    // derive brightness from the background and, when the user did
    // not pick a text color, pick a readable one automatically.
    final bgDark = themeColorLuminance(overlaid.background) < 0.18;
    return overlaid.copyWith(
      isDark: bgDark,
      text:
          customColors.text ??
          (customColors.background != null
              ? themeReadableOn(overlaid.background)
              : overlaid.text),
      onPrimary: themeReadableOn(overlaid.primary),
    );
  }

  /// Toolbar background color: the independent color when set,
  /// otherwise follows the effective preset's primary.
  int resolveReaderToolbarColor([DateTime? now, bool dark = false]) {
    if (readerToolbarMode == ReaderToolbarColorMode.independent &&
        readerToolbarColor != null) {
      return readerToolbarColor!;
    }
    return effectiveColors(now, dark).primary;
  }

  ResolvedTheme resolve([DateTime? now, bool dark = false]) {
    final at = now ?? DateTime.now();
    final effective = effectivePreset(at);
    return ResolvedTheme(
      preset: effective,
      holiday: effective.holiday,
      colors: effectiveColors(at, dark),
      useDynamicColor: useDynamicColor && effective == ThemePreset.standard,
      readerToolbarColor: resolveReaderToolbarColor(at, dark),
      fontScale: fontScale,
    );
  }

  // ---- Loading images ----

  /// Image at [index], wrapping in both directions; null when empty.
  String? loadingImageAt(int index) {
    if (loadingImagePaths.isEmpty) return null;
    final n = loadingImagePaths.length;
    return loadingImagePaths[((index % n) + n) % n];
  }

  /// Next index after [current]: sequential wrap-around, or a random
  /// index (never the current one when there is a choice) when
  /// [loadingRandom] is on. Pass a seeded [math.Random] in tests.
  /// Returns -1 when there are no images.
  int nextLoadingIndex(int current, {math.Random? random}) {
    final n = loadingImagePaths.length;
    if (n == 0) return -1;
    if (n == 1) return 0;
    if (!loadingRandom) return ((current + 1) % n + n) % n;
    final rng = random ?? math.Random();
    var next = rng.nextInt(n - 1);
    final cur = ((current % n) + n) % n;
    if (next >= cur) next++;
    return next;
  }

  // ---- Comic appearances ----

  static String comicAppearanceKey(String sourceKey, String id) =>
      '${sourceKey.trim()}@${id.trim()}';

  static bool isValidComicAppearanceKey(String key) {
    final at = key.indexOf('@');
    return at > 0 && at < key.length - 1;
  }

  ComicAppearance? comicAppearanceFor(String sourceKey, String id) =>
      comicAppearances[comicAppearanceKey(sourceKey, id)];

  /// Returns a copy with [appearance] stored for the comic, or with
  /// the entry removed when [appearance] is null/empty.
  ThemeSystemConfig withComicAppearance(
    String sourceKey,
    String id,
    ComicAppearance? appearance,
  ) {
    final key = comicAppearanceKey(sourceKey, id);
    final next = Map<String, ComicAppearance>.of(comicAppearances);
    if (appearance == null || appearance.isEmpty) {
      next.remove(key);
    } else {
      next[key] = appearance;
    }
    return copyWith(comicAppearances: next);
  }

  // ---- Copy / equality ----

  ThemeSystemConfig copyWith({
    ThemePreset? preset,
    bool? holidayAutoEnabled,
    Object? manualHolidayOverride = _unset,
    ThemeColorSource? colorSource,
    ThemeCustomColors? customColors,
    double? fontScale,
    ReaderToolbarColorMode? readerToolbarMode,
    Object? readerToolbarColor = _unset,
    ThemeBackgroundConfig? globalBackground,
    ThemeBackgroundConfig? pageBackground,
    List<String>? loadingImagePaths,
    int? loadingIntervalMs,
    bool? loadingRandom,
    LoadingDisplayMode? loadingDisplayMode,
    LoadingIconAnimation? loadingIconAnimation,
    double? loadingIconSize,
    bool? dynamicEffects,
    Map<String, ThemeBackgroundConfig>? pageBackgrounds,
    Map<String, ComicAppearance>? comicAppearances,
    List<SavedTheme>? savedThemes,
    List<String>? extraBackgroundPaths,
    bool? gradientOverlay,
    Object? customFontPath = _unset,
    bool? scheduleEnabled,
    int? scheduleStartHour,
    int? scheduleEndHour,
    ThemePreset? schedulePreset,
  }) {
    return ThemeSystemConfig(
      preset: preset ?? this.preset,
      holidayAutoEnabled: holidayAutoEnabled ?? this.holidayAutoEnabled,
      manualHolidayOverride: identical(manualHolidayOverride, _unset)
          ? this.manualHolidayOverride
          : manualHolidayOverride as HolidayTheme?,
      colorSource: colorSource ?? this.colorSource,
      customColors: customColors ?? this.customColors,
      fontScale: fontScale ?? this.fontScale,
      readerToolbarMode: readerToolbarMode ?? this.readerToolbarMode,
      readerToolbarColor: identical(readerToolbarColor, _unset)
          ? this.readerToolbarColor
          : readerToolbarColor as int?,
      globalBackground: globalBackground ?? this.globalBackground,
      pageBackground: pageBackground ?? this.pageBackground,
      loadingImagePaths: loadingImagePaths ?? this.loadingImagePaths,
      loadingIntervalMs: loadingIntervalMs ?? this.loadingIntervalMs,
      loadingRandom: loadingRandom ?? this.loadingRandom,
      loadingDisplayMode: loadingDisplayMode ?? this.loadingDisplayMode,
      loadingIconAnimation: loadingIconAnimation ?? this.loadingIconAnimation,
      loadingIconSize: loadingIconSize ?? this.loadingIconSize,
      dynamicEffects: dynamicEffects ?? this.dynamicEffects,
      pageBackgrounds: pageBackgrounds ?? this.pageBackgrounds,
      comicAppearances: comicAppearances ?? this.comicAppearances,
      savedThemes: savedThemes ?? this.savedThemes,
      extraBackgroundPaths: extraBackgroundPaths ?? this.extraBackgroundPaths,
      gradientOverlay: gradientOverlay ?? this.gradientOverlay,
      customFontPath: identical(customFontPath, _unset)
          ? this.customFontPath
          : customFontPath as String?,
      scheduleEnabled: scheduleEnabled ?? this.scheduleEnabled,
      scheduleStartHour: scheduleStartHour ?? this.scheduleStartHour,
      scheduleEndHour: scheduleEndHour ?? this.scheduleEndHour,
      schedulePreset: schedulePreset ?? this.schedulePreset,
    );
  }

  @override
  bool operator ==(Object other) {
    if (other is! ThemeSystemConfig) return false;
    if (preset != other.preset ||
        holidayAutoEnabled != other.holidayAutoEnabled ||
        manualHolidayOverride != other.manualHolidayOverride ||
        colorSource != other.colorSource ||
        customColors != other.customColors ||
        fontScale != other.fontScale ||
        readerToolbarMode != other.readerToolbarMode ||
        readerToolbarColor != other.readerToolbarColor ||
        globalBackground != other.globalBackground ||
        pageBackground != other.pageBackground ||
        loadingIntervalMs != other.loadingIntervalMs ||
        loadingRandom != other.loadingRandom ||
        loadingDisplayMode != other.loadingDisplayMode ||
        loadingIconAnimation != other.loadingIconAnimation ||
        loadingIconSize != other.loadingIconSize ||
        dynamicEffects != other.dynamicEffects ||
        pageBackgrounds.length != other.pageBackgrounds.length) {
      return false;
    }
    if (loadingImagePaths.length != other.loadingImagePaths.length) {
      return false;
    }
    for (var i = 0; i < loadingImagePaths.length; i++) {
      if (loadingImagePaths[i] != other.loadingImagePaths[i]) return false;
    }
    if (comicAppearances.length != other.comicAppearances.length) {
      return false;
    }
    for (final entry in pageBackgrounds.entries) {
      if (other.pageBackgrounds[entry.key] != entry.value) return false;
    }
    for (final entry in comicAppearances.entries) {
      if (other.comicAppearances[entry.key] != entry.value) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    preset,
    holidayAutoEnabled,
    manualHolidayOverride,
    colorSource,
    customColors,
    fontScale,
    readerToolbarMode,
    readerToolbarColor,
    globalBackground,
    pageBackground,
    Object.hashAll(loadingImagePaths),
    loadingIntervalMs,
    loadingRandom,
    loadingDisplayMode,
    loadingIconAnimation,
    loadingIconSize,
    dynamicEffects,
    Object.hashAllUnordered(
      pageBackgrounds.entries.map((e) => Object.hash(e.key, e.value)),
    ),
    Object.hashAllUnordered(
      comicAppearances.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );

  // ---- Serialization ----

  Map<String, dynamic> toMap() => {
    'version': version,
    'preset': preset.storageName,
    'holidayAutoEnabled': holidayAutoEnabled,
    if (manualHolidayOverride != null)
      'manualHolidayOverride': manualHolidayOverride!.storageName,
    'colorSource': colorSource.storageName,
    'customColors': customColors.toMap(),
    'fontScale': fontScale,
    'readerToolbarMode': readerToolbarMode.name,
    if (readerToolbarColor != null) 'readerToolbarColor': readerToolbarColor,
    'globalBackground': globalBackground.toMap(),
    'pageBackground': pageBackground.toMap(),
    'loadingImagePaths': [...loadingImagePaths],
    'loadingIntervalMs': loadingIntervalMs,
    'loadingRandom': loadingRandom,
    'loadingDisplayMode': loadingDisplayMode.name,
    'loadingIconAnimation': loadingIconAnimation.name,
    'loadingIconSize': loadingIconSize,
    'dynamicEffects': dynamicEffects,
    'pageBackgrounds': {
      for (final e in pageBackgrounds.entries) e.key: e.value.toMap(),
    },
    'savedThemes': [for (final t in savedThemes) t.toMap()],
    'extraBackgroundPaths': [...extraBackgroundPaths],
    'gradientOverlay': gradientOverlay,
    if (customFontPath != null) 'customFontPath': customFontPath,
    'scheduleEnabled': scheduleEnabled,
    'scheduleStartHour': scheduleStartHour,
    'scheduleEndHour': scheduleEndHour,
    'schedulePreset': schedulePreset.storageName,
    'comicAppearances': {
      for (final entry in comicAppearances.entries)
        entry.key: entry.value.toMap(),
    },
  };

  /// Alias matching the `encode()` convention of sibling prefs models.
  Map<String, dynamic> encode() => toMap();

  /// Tolerant parse: any non-Map / corrupt field falls back to its
  /// default, unknown keys are ignored. A few flat aliases are
  /// accepted (`customPrimaryColor`, `globalBackgroundPath`,
  /// `loadingImages`, `useDynamicColor`, ...) for hand-written or
  /// migrated prefs; [toMap] always writes the canonical form.
  factory ThemeSystemConfig.fromMap(dynamic raw) {
    if (raw is! Map) return ThemeSystemConfig();

    ThemeBackgroundConfig background(String key, String flatPrefix) {
      if (raw[key] != null) return ThemeBackgroundConfig.fromMap(raw[key]);
      return ThemeBackgroundConfig(
        path: raw['${flatPrefix}Path'] is String
            ? raw['${flatPrefix}Path'] as String
            : null,
        opacity: _parseDouble(raw['${flatPrefix}Opacity'], 1.0),
        blur: _parseDouble(raw['${flatPrefix}Blur'], 0.0),
      );
    }

    final custom = raw['customColors'] is Map
        ? ThemeCustomColors.fromMap(raw['customColors'])
        : ThemeCustomColors(
            primary: normalizeThemeColor(raw['customPrimaryColor']),
            background: normalizeThemeColor(raw['customBackgroundColor']),
            text: normalizeThemeColor(raw['customTextColor']),
          );

    final colorSource =
        ThemeColorSourceX.fromStorageName(raw['colorSource']) ??
        switch (_parseBool(raw['useDynamicColor'] ?? raw['dynamicColor'])) {
          true => ThemeColorSource.dynamicColor,
          false => ThemeColorSource.staticColor,
          null => ThemeColorSource.staticColor,
        };

    final loadingRaw = raw['loadingImagePaths'] ?? raw['loadingImages'];
    final intervalMs = raw['loadingIntervalMs'] != null
        ? _parseInt(raw['loadingIntervalMs'], defaultLoadingIntervalMs)
        : raw['loadingIntervalSeconds'] != null
        ? (_parseDouble(raw['loadingIntervalSeconds'], 3.0) * 1000).round()
        : defaultLoadingIntervalMs;

    final comicsRaw = raw['comicAppearances'] ?? raw['comicAppearance'];
    final comics = <String, ComicAppearance>{};
    if (comicsRaw is Map) {
      for (final entry in comicsRaw.entries) {
        if (entry.key is! String) continue;
        final appearance = ComicAppearance.fromMap(entry.value);
        if (!appearance.isEmpty) {
          comics[(entry.key as String).trim()] = appearance;
        }
      }
    }

    return ThemeSystemConfig(
      preset:
          ThemePresetX.fromStorageName(raw['preset']) ?? ThemePreset.standard,
      holidayAutoEnabled:
          _parseBool(raw['holidayAutoEnabled'] ?? raw['autoHoliday']) ?? false,
      manualHolidayOverride: HolidayThemeX.fromStorageName(
        raw['manualHolidayOverride'],
      ),
      colorSource: colorSource,
      customColors: custom,
      fontScale: _parseDouble(raw['fontScale'] ?? raw['textScale'], 1.0),
      readerToolbarMode: switch (raw['readerToolbarMode']) {
        'independent' => ReaderToolbarColorMode.independent,
        _ => ReaderToolbarColorMode.follow,
      },
      readerToolbarColor: normalizeThemeColor(raw['readerToolbarColor']),
      globalBackground: background('globalBackground', 'globalBackground'),
      pageBackground: background('pageBackground', 'pageBackground'),
      loadingImagePaths: loadingRaw is List
          ? [
              for (final p in loadingRaw)
                if (p is String) p,
            ]
          : const [],
      loadingIntervalMs: intervalMs,
      loadingRandom:
          _parseBool(raw['loadingRandom'] ?? raw['randomLoadingImage']) ??
          false,
      loadingDisplayMode: switch (raw['loadingDisplayMode']) {
        'icon' => LoadingDisplayMode.icon,
        'imageWithIcon' => LoadingDisplayMode.imageWithIcon,
        _ => LoadingDisplayMode.image,
      },
      loadingIconAnimation: switch (raw['loadingIconAnimation']) {
        'none' => LoadingIconAnimation.none,
        'spin' => LoadingIconAnimation.spin,
        'bounce' => LoadingIconAnimation.bounce,
        _ => LoadingIconAnimation.pulse,
      },
      loadingIconSize: _parseDouble(raw['loadingIconSize'], 72),
      dynamicEffects: _parseBool(raw['dynamicEffects']) ?? false,
      pageBackgrounds: raw['pageBackgrounds'] is Map
          ? {
              for (final e in (raw['pageBackgrounds'] as Map).entries)
                if (e.key is String)
                  e.key as String: ThemeBackgroundConfig.fromMap(e.value),
            }
          : const {},
      savedThemes: raw['savedThemes'] is List
          ? [
              for (final t in raw['savedThemes'] as List)
                if (SavedTheme.fromMap(t) != null) SavedTheme.fromMap(t)!,
            ]
          : const [],
      extraBackgroundPaths: raw['extraBackgroundPaths'] is List
          ? [
              for (final p in raw['extraBackgroundPaths'] as List)
                if (p is String) p,
            ]
          : const [],
      gradientOverlay: _parseBool(raw['gradientOverlay']) ?? false,
      customFontPath: raw['customFontPath'] is String
          ? raw['customFontPath'] as String
          : null,
      scheduleEnabled: _parseBool(raw['scheduleEnabled']) ?? false,
      scheduleStartHour: _parseInt(raw['scheduleStartHour'], 19),
      scheduleEndHour: _parseInt(raw['scheduleEndHour'], 7),
      schedulePreset:
          ThemePresetX.fromStorageName(raw['schedulePreset']) ??
          ThemePreset.softCharcoal,
      comicAppearances: comics,
    );
  }

  /// Alias matching the `parse()` convention of sibling prefs models.
  static ThemeSystemConfig parse(dynamic raw) => ThemeSystemConfig.fromMap(raw);

  @override
  String toString() => 'ThemeSystemConfig${toMap()}';
}

// ---- Sanitizing helpers ----

double _clampFinite(double value, double min, double max, double fallback) {
  if (!value.isFinite) return fallback;
  return value.clamp(min, max).toDouble();
}

double _parseDouble(dynamic raw, double fallback) {
  final value = switch (raw) {
    num n => n.toDouble(),
    String s => double.tryParse(s.trim()),
    _ => null,
  };
  return (value == null || !value.isFinite) ? fallback : value;
}

int _parseInt(dynamic raw, int fallback) {
  return switch (raw) {
    int i => i,
    num n when n.isFinite => n.round(),
    String s => int.tryParse(s.trim()) ?? fallback,
    _ => fallback,
  };
}

bool? _parseBool(dynamic raw) {
  return switch (raw) {
    bool b => b,
    'true' => true,
    'false' => false,
    _ => null,
  };
}

String? _cleanPath(String? path) {
  final trimmed = path?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

String? _cleanText(String? text, int maxLength) {
  final trimmed = text?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return trimmed.length > maxLength ? trimmed.substring(0, maxLength) : trimmed;
}

List<String> _cleanPaths(List<String> paths, int maxCount) {
  final seen = <String>{};
  final out = <String>[];
  for (final path in paths) {
    final cleaned = _cleanPath(path);
    if (cleaned != null && seen.add(cleaned)) {
      out.add(cleaned);
      if (out.length >= maxCount) break;
    }
  }
  return out;
}

Map<String, ComicAppearance> _cleanComicAppearances(
  Map<String, ComicAppearance> raw,
) {
  final out = <String, ComicAppearance>{};
  for (final entry in raw.entries) {
    final key = entry.key.trim();
    if (ThemeSystemConfig.isValidComicAppearanceKey(key) &&
        !entry.value.isEmpty) {
      out[key] = entry.value;
    }
  }
  return out;
}
