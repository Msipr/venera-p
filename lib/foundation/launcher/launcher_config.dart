/// Helper functions for robust, crash-free JSON parsing
String _asString(dynamic v, String fallback) {
  if (v == null) return fallback;
  if (v is String) return v;
  return v.toString();
}

double _asDouble(dynamic v, double fallback) {
  if (v == null) return fallback;
  if (v is num) return v.toDouble();
  if (v is String) {
    final parsed = double.tryParse(v);
    if (parsed != null) return parsed;
  }
  return fallback;
}

int _asInt(dynamic v, int fallback) {
  if (v == null) return fallback;
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) {
    final parsed = int.tryParse(v);
    if (parsed != null) return parsed;
  }
  return fallback;
}

bool _asBool(dynamic v, bool fallback) {
  if (v == null) return fallback;
  if (v is bool) return v;
  return fallback;
}

List<String> _asStringList(dynamic v) {
  if (v is! List) return const [];
  return [
    for (final e in v)
      if (e is String && e.isNotEmpty) e,
  ];
}

Map<String, dynamic> _asMetadataMap(dynamic v) {
  if (v is! Map) return const <String, dynamic>{};
  final Map<String, dynamic> result = {};
  for (final entry in v.entries) {
    result[entry.key.toString()] = entry.value;
  }
  return result;
}

/// Global home performance profiles
enum LauncherHomePerformanceProfile {
  staticPowerSave,
  balanced,
  responsive,
  custom;

  static LauncherHomePerformanceProfile fromString(dynamic value) {
    if (value is! String) return LauncherHomePerformanceProfile.balanced;
    return switch (value) {
      'staticPowerSave' => LauncherHomePerformanceProfile.staticPowerSave,
      'responsive' => LauncherHomePerformanceProfile.responsive,
      'custom' => LauncherHomePerformanceProfile.custom,
      _ => LauncherHomePerformanceProfile.balanced,
    };
  }

  String toValue() => name;
}

/// Content source for the top Hero card
enum LauncherHeroSource {
  lastRead,
  favoriteRecommend,

  /// Carousel: most recent comic of each favorites group (folder),
  /// groups ordered by their newest favorite.
  recentFavoriteGroups,

  /// Carousel: weighted-random favorites.
  randomFavorites,

  /// Carousel: weighted-random reading history.
  randomHistory,

  /// Carousel: weighted-random local comics.
  randomLocal,

  /// Carousel: weighted-random mixed pool (scope via
  /// heroRandomInclude* config flags).
  randomMixed,

  /// Carousel: weighted-random works from one topic album
  /// (locked via heroRandomTopicId, else seeded pick).
  randomTopic;

  bool get isRandom =>
      this == randomFavorites ||
      this == randomHistory ||
      this == randomLocal ||
      this == randomMixed ||
      this == randomTopic;

  static LauncherHeroSource fromString(dynamic value) {
    if (value is! String) return LauncherHeroSource.lastRead;
    return switch (value) {
      "favoriteRecommend" => LauncherHeroSource.favoriteRecommend,
      "favorite" => LauncherHeroSource.favoriteRecommend,
      "recentFavoriteGroups" => LauncherHeroSource.recentFavoriteGroups,
      "randomFavorites" => LauncherHeroSource.randomFavorites,
      "randomHistory" => LauncherHeroSource.randomHistory,
      "randomLocal" => LauncherHeroSource.randomLocal,
      "randomMixed" => LauncherHeroSource.randomMixed,
      "randomTopic" => LauncherHeroSource.randomTopic,
      _ => LauncherHeroSource.lastRead,
    };
  }

  String toValue() => name;
}

/// Core Reading metadata slot placement (Stage 7C).
enum HeroMetaPlacement {
  off,
  overlayTopLeft,
  overlayTopCenter,
  overlayTopRight,
  overlayCenterLeft,
  overlayCenter,
  overlayCenterRight,
  aboveCard,
  belowCard;

  bool get isOverlay =>
      this == overlayTopLeft ||
      this == overlayTopCenter ||
      this == overlayTopRight ||
      this == overlayCenterLeft ||
      this == overlayCenter ||
      this == overlayCenterRight;
  bool get isExternal => this == aboveCard || this == belowCard;

  static HeroMetaPlacement fromString(dynamic v) =>
      values.where((e) => e.name == v).firstOrNull ?? off;
  String toValue() => name;
}

/// Single-cover layout preset (Stage 8). Only applies
/// when a single cover is shown (Multi-Cover off, or
/// the pool has one comic); the multi-cover canvas is
/// never affected.
enum HeroSingleCoverLayout {
  classicBanner,
  portraitSplit,
  centeredPoster;

  static HeroSingleCoverLayout fromString(dynamic v) =>
      values.where((e) => e.name == v).firstOrNull ?? classicBanner;
  String toValue() => name;
}

/// Core Reading hero height tier (HomePolish-1).
enum HeroHeightTier {
  compact,
  standard,
  tall,
  large;

  static HeroHeightTier fromString(dynamic v) =>
      values.where((e) => e.name == v).firstOrNull ?? standard;
  String toValue() => name;
}

/// Topic / follow Core Reading card style.
enum HeroTopicCardStyle {
  auto,
  classic,
  magazineSlanted,
  verticalSliceStrip,
  splitInfo;

  static HeroTopicCardStyle fromString(dynamic v) =>
      values.where((e) => e.name == v).firstOrNull ?? auto;
  String toValue() => name;
}

/// Auxiliary information visibility (HomePolish-1).
enum AuxiliaryInfoMode {
  expanded,
  folded,
  hidden;

  static AuxiliaryInfoMode fromString(dynamic v) =>
      values.where((e) => e.name == v).firstOrNull ?? expanded;
  String toValue() => name;
}

/// Home Topics shelf card style (HomePolish-1).
enum TopicsShelfStyle {
  compactGrid,
  compactStrip,
  classic,
  slanted,
  verticalSlice,
  immersive;

  static TopicsShelfStyle fromString(dynamic v) =>
      values.where((e) => e.name == v).firstOrNull ?? compactGrid;
  String toValue() => name;
}

enum LauncherKenBurnsStyle {
  auto,
  zoomIn,
  zoomOut,
  panLeft,
  panRight,
  panUp,
  panDown,
  // Constant-scale sweep: pan only, no breathing zoom.
  panOnly;

  static LauncherKenBurnsStyle fromString(dynamic v) =>
      values.where((e) => e.name == v).firstOrNull ?? auto;
  String toValue() => name;
}

/// Rhythm preset for the multi-cover cycle split
/// (coverage display vs handoff slide).
enum MultiCoverRhythmPreset {
  /// Benchmark C (7b rhythm): at 6s, coverage 1.2s
  /// (20%) + handoff 4.8s (80%), matching the 7b
  /// 4.8s handoff / 1.2s coverage steady cycle.
  classic7b,

  /// Long display: at 6s, coverage 2.2s (36.7%) +
  /// handoff 3.8s (63.3%); handoff capped at 3.8s
  /// for longer periods, excess goes to coverage.
  longDisplay;

  static MultiCoverRhythmPreset fromString(dynamic v) =>
      values.where((e) => e.name == v).firstOrNull ??
      MultiCoverRhythmPreset.classic7b;
  String toValue() => name;
}

/// Multi-cover composition (Stage 3A engine; config/UI
/// wiring lands in Stage 3B). [leftAligned] is the
/// Benchmark C+ default: main cover at the left edge,
/// next cover as right preview. [centeredPeek] centers
/// the main cover with prev/next peeking on both sides
/// (needs 4 slots [prev, curr, next1, next2]).
enum MultiCoverLayoutMode {
  leftAligned,
  centeredPeek;

  static MultiCoverLayoutMode fromString(dynamic v) =>
      values.where((e) => e.name == v).firstOrNull ??
      MultiCoverLayoutMode.leftAligned;
  String toValue() => name;
}

/// Multi-cover breathing depth. [standard] is the
/// Benchmark C+ curve; [strong] pulls in deeper
/// (close 1.04 short cycle to 1.14 long cycle).
enum MultiCoverBreathingIntensity {
  standard,
  strong;

  static MultiCoverBreathingIntensity fromString(dynamic v) =>
      values.where((e) => e.name == v).firstOrNull ??
      MultiCoverBreathingIntensity.standard;
  String toValue() => name;
}

/// Side-wing spotlight dim over non-main covers.
/// [off] renders no overlay nodes at all.
enum MultiCoverSideDim {
  off,
  soft,
  medium;

  static MultiCoverSideDim fromString(dynamic v) =>
      values.where((e) => e.name == v).firstOrNull ?? MultiCoverSideDim.off;
  String toValue() => name;
}

/// Weighted-random factor: reading progress (Stage 5A).
enum HeroRandomProgressWeight {
  neutral,
  boostInProgress,
  boostUnread;

  static HeroRandomProgressWeight fromString(dynamic v) =>
      values.where((e) => e.name == v).firstOrNull ??
      HeroRandomProgressWeight.boostInProgress;
  String toValue() => name;
}

/// Weighted-random factor: recency of last read (Stage 5A).
enum HeroRandomRecencyWeight {
  neutral,
  preferDormant,
  cooldownRecent,
  preferRecent;

  static HeroRandomRecencyWeight fromString(dynamic v) =>
      values.where((e) => e.name == v).firstOrNull ??
      HeroRandomRecencyWeight.preferDormant;
  String toValue() => name;
}

/// Weighted-random factor: total reading duration (Stage 5A).
enum HeroRandomDurationWeight {
  neutral,
  boostHigh,
  boostLow;

  static HeroRandomDurationWeight fromString(dynamic v) =>
      values.where((e) => e.name == v).firstOrNull ??
      HeroRandomDurationWeight.neutral;
  String toValue() => name;
}

/// When the hero carousel auto-advances. Two independent
/// clocks: [auto] is coverage-complete timing (advance only
/// after the full Ken Burns coverage path; falls back to the
/// interval when Ken Burns is off), [manual] is a fixed
/// interval clock with priority (advance/handoff starts
/// exactly every interval regardless of speed or partial
/// coverage; speed only moves the camera along its path).
enum LauncherHeroCarouselTiming {
  auto,
  manual;

  static LauncherHeroCarouselTiming fromString(dynamic v) =>
      values.where((e) => e.name == v).firstOrNull ?? auto;
  String toValue() => name;
}

enum LauncherKenBurnsSpeed {
  slow(30),
  gentle(24),
  standard(18),
  fast(12),
  veryFast(8),
  ultraFast(5);

  const LauncherKenBurnsSpeed(this.seconds);
  final int seconds;
  static LauncherKenBurnsSpeed fromString(dynamic v) =>
      values.where((e) => e.name == v).firstOrNull ?? standard;
  String toValue() => name;
}

/// Cover density for Local Comics shelf
enum LauncherLocalDensity {
  standard,
  compact;

  static LauncherLocalDensity fromString(dynamic value) {
    if (value is! String) return LauncherLocalDensity.standard;
    return switch (value) {
      'compact' => LauncherLocalDensity.compact,
      _ => LauncherLocalDensity.standard,
    };
  }

  String toValue() => name;
}

/// Pure Dart layout direction enum (replaces Flutter Axis)
enum LauncherDirection {
  horizontal,
  vertical;

  static LauncherDirection fromString(dynamic value) {
    if (value is! String) return LauncherDirection.vertical;
    return switch (value) {
      'horizontal' => LauncherDirection.horizontal,
      _ => LauncherDirection.vertical,
    };
  }

  String toValue() => name;
}

/// Layout rule modes for the Launcher Home
enum LauncherLayoutMode {
  hybrid, // Core reading modules preferred left, auxiliary components auto-distributed (default)
  auto, // All flexible components auto-distributed based on available space
  manual; // Components remain strictly in user-specified positions

  static LauncherLayoutMode fromString(dynamic value) {
    if (value is! String) return LauncherLayoutMode.hybrid;
    return switch (value) {
      'auto' => LauncherLayoutMode.auto,
      'manual' => LauncherLayoutMode.manual,
      _ => LauncherLayoutMode.hybrid,
    };
  }

  String toValue() => name;
}

/// Select the home style displayed as the main home page.
enum LauncherHomeStyle {
  original,
  eInkLauncher;

  static LauncherHomeStyle fromString(dynamic value) {
    if (value is! String) return LauncherHomeStyle.original;
    return switch (value) {
      'eInkLauncher' => LauncherHomeStyle.eInkLauncher,
      'launcher' => LauncherHomeStyle.eInkLauncher,
      _ => LauncherHomeStyle.original,
    };
  }

  String toValue() => name;
}

/// Image display strategy for Launcher Home cards
enum LauncherImageMode {
  textOnly, // Compact text listing without cover/thumbnail (default)
  thumbnail, // Compact thumbnail image
  cover; // Full standard comic cover

  static LauncherImageMode fromString(dynamic value) {
    if (value is! String) return LauncherImageMode.textOnly;
    return switch (value) {
      'thumbnail' => LauncherImageMode.thumbnail,
      'cover' => LauncherImageMode.cover,
      _ => LauncherImageMode.textOnly,
    };
  }

  String toValue() => name;
}

/// Preferred pane placement for a Region (soft layout hint)
enum LauncherPaneSide {
  left,
  right,
  autoPlacement;

  static LauncherPaneSide fromString(dynamic value) {
    if (value is! String) return LauncherPaneSide.autoPlacement;
    return switch (value) {
      'left' => LauncherPaneSide.left,
      'right' => LauncherPaneSide.right,
      _ => LauncherPaneSide.autoPlacement,
    };
  }

  String toValue() => name;
}

/// Visibility configuration for a single Status Item
enum StatusItemVisibility {
  always,
  auto,
  hidden;

  static StatusItemVisibility fromString(dynamic value) {
    if (value is! String) return StatusItemVisibility.auto;
    return switch (value) {
      'always' => StatusItemVisibility.always,
      'hidden' => StatusItemVisibility.hidden,
      _ => StatusItemVisibility.auto,
    };
  }

  String toValue() => name;
}

/// Slot preference for Status Cluster items
enum StatusSlotPreference {
  auto,
  navBarTop,
  tabBarRight;

  static StatusSlotPreference fromString(dynamic value) {
    if (value is! String) return StatusSlotPreference.auto;
    return switch (value) {
      'navBarTop' => StatusSlotPreference.navBarTop,
      'tabBarRight' => StatusSlotPreference.tabBarRight,
      'topLeft' => StatusSlotPreference.navBarTop, // legacy compatibility
      'navBar' => StatusSlotPreference.auto, // legacy compatibility
      'auto' => StatusSlotPreference.auto,
      _ => StatusSlotPreference.auto,
    };
  }

  String toValue() => name;
}

/// Overflow policy for Status Cluster items (compact is layout phase, not enum)
enum StatusOverflowPolicy {
  collapseToMore,
  hide;

  static StatusOverflowPolicy fromString(dynamic value) {
    if (value is! String) return StatusOverflowPolicy.collapseToMore;
    return switch (value) {
      'hide' => StatusOverflowPolicy.hide,
      _ => StatusOverflowPolicy.collapseToMore,
    };
  }

  String toValue() => name;
}

/// Configuration for a single status item
class StatusItemConfig {
  const StatusItemConfig({
    required this.visibility,
    this.preferredSlot = StatusSlotPreference.auto,
    required this.priority,
    this.overflowPolicy = StatusOverflowPolicy.collapseToMore,
  });

  final StatusItemVisibility visibility;
  final StatusSlotPreference preferredSlot;
  final int priority;
  final StatusOverflowPolicy overflowPolicy;

  StatusItemConfig copyWith({
    StatusItemVisibility? visibility,
    StatusSlotPreference? preferredSlot,
    int? priority,
    StatusOverflowPolicy? overflowPolicy,
  }) {
    return StatusItemConfig(
      visibility: visibility ?? this.visibility,
      preferredSlot: preferredSlot ?? this.preferredSlot,
      priority: priority ?? this.priority,
      overflowPolicy: overflowPolicy ?? this.overflowPolicy,
    );
  }

  Map<String, dynamic> toJson() => {
    'visibility': visibility.toValue(),
    'preferredSlot': preferredSlot.toValue(),
    'priority': priority,
    'overflowPolicy': overflowPolicy.toValue(),
  };

  factory StatusItemConfig.fromJson(
    dynamic json, {
    required StatusItemVisibility defaultVisibility,
    required int defaultPriority,
    StatusSlotPreference defaultSlot = StatusSlotPreference.auto,
    StatusOverflowPolicy defaultOverflow = StatusOverflowPolicy.collapseToMore,
  }) {
    if (json == null) {
      return StatusItemConfig(
        visibility: defaultVisibility,
        preferredSlot: defaultSlot,
        priority: defaultPriority,
        overflowPolicy: defaultOverflow,
      );
    }

    // Strict legacy bool migration: true -> always, false -> hidden
    if (json is bool) {
      return StatusItemConfig(
        visibility: json
            ? StatusItemVisibility.always
            : StatusItemVisibility.hidden,
        preferredSlot: defaultSlot,
        priority: defaultPriority,
        overflowPolicy: defaultOverflow,
      );
    }

    if (json is! Map) {
      return StatusItemConfig(
        visibility: defaultVisibility,
        preferredSlot: defaultSlot,
        priority: defaultPriority,
        overflowPolicy: defaultOverflow,
      );
    }

    final visRaw = json['visibility'];
    StatusItemVisibility vis;
    if (visRaw is bool) {
      vis = visRaw ? StatusItemVisibility.always : StatusItemVisibility.hidden;
    } else if (visRaw is String) {
      vis = StatusItemVisibility.fromString(visRaw);
    } else {
      vis = defaultVisibility;
    }

    return StatusItemConfig(
      visibility: vis,
      preferredSlot: StatusSlotPreference.fromString(json['preferredSlot']),
      priority: _asInt(json['priority'], defaultPriority),
      overflowPolicy: StatusOverflowPolicy.fromString(json['overflowPolicy']),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StatusItemConfig &&
          runtimeType == other.runtimeType &&
          visibility == other.visibility &&
          preferredSlot == other.preferredSlot &&
          priority == other.priority &&
          overflowPolicy == other.overflowPolicy;

  @override
  int get hashCode =>
      Object.hash(visibility, preferredSlot, priority, overflowPolicy);
}

/// Configuration for the Dual-Slot Dynamic Status Cluster
class StatusClusterConfig {
  const StatusClusterConfig({
    this.enabled =
        false, // Master switch; default false to preserve pristine Venera-P UI
    this.defaultSlot = StatusSlotPreference.auto,
    this.batteryLowThreshold = 50,
    this.batteryHysteresis = 5,
    this.time = const StatusItemConfig(
      visibility: StatusItemVisibility.always,
      priority: 100,
    ),
    this.battery = const StatusItemConfig(
      visibility: StatusItemVisibility.auto,
      priority: 90,
    ),
    this.download = const StatusItemConfig(
      visibility: StatusItemVisibility.auto,
      priority: 80,
    ),
    this.bluetooth = const StatusItemConfig(
      visibility: StatusItemVisibility.auto,
      priority: 70,
    ),
    this.wifi = const StatusItemConfig(
      visibility: StatusItemVisibility.auto,
      priority: 60,
    ),
    this.date = const StatusItemConfig(
      visibility: StatusItemVisibility.always,
      priority: 50,
    ),
    this.storage = const StatusItemConfig(
      visibility: StatusItemVisibility.hidden,
      priority: 40,
    ),
  });

  final bool enabled;
  final StatusSlotPreference defaultSlot;
  final int batteryLowThreshold;
  final int batteryHysteresis;

  final StatusItemConfig time;
  final StatusItemConfig battery;
  final StatusItemConfig download;
  final StatusItemConfig bluetooth;
  final StatusItemConfig wifi;
  final StatusItemConfig date;
  final StatusItemConfig storage;

  StatusSlotPreference get position => defaultSlot;

  StatusClusterConfig copyWith({
    bool? enabled,
    StatusSlotPreference? defaultSlot,
    int? batteryLowThreshold,
    int? batteryHysteresis,
    StatusItemConfig? time,
    StatusItemConfig? battery,
    StatusItemConfig? download,
    StatusItemConfig? bluetooth,
    StatusItemConfig? wifi,
    StatusItemConfig? date,
    StatusItemConfig? storage,
  }) {
    return StatusClusterConfig(
      enabled: enabled ?? this.enabled,
      defaultSlot: defaultSlot ?? this.defaultSlot,
      batteryLowThreshold: batteryLowThreshold ?? this.batteryLowThreshold,
      batteryHysteresis: batteryHysteresis ?? this.batteryHysteresis,
      time: time ?? this.time,
      battery: battery ?? this.battery,
      download: download ?? this.download,
      bluetooth: bluetooth ?? this.bluetooth,
      wifi: wifi ?? this.wifi,
      date: date ?? this.date,
      storage: storage ?? this.storage,
    );
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'defaultSlot': defaultSlot.toValue(),
    'position': defaultSlot.toValue(), // backwards compatibility
    'batteryLowThreshold': batteryLowThreshold,
    'batteryHysteresis': batteryHysteresis,
    'time': time.toJson(),
    'battery': battery.toJson(),
    'download': download.toJson(),
    'bluetooth': bluetooth.toJson(),
    'wifi': wifi.toJson(),
    'date': date.toJson(),
    'storage': storage.toJson(),
  };

  factory StatusClusterConfig.fromJson(dynamic json) {
    if (json is! Map) return const StatusClusterConfig();

    // Compatibility for slot/position
    final slotRaw = json['defaultSlot'] ?? json['position'];
    final slot = StatusSlotPreference.fromString(slotRaw);

    // Legacy bool fields mapping: if bool provided, map true -> always, false -> hidden
    dynamic resolveItemRaw(String key, String legacyKey) {
      if (json.containsKey(key)) return json[key];
      if (json.containsKey(legacyKey)) return json[legacyKey];
      return null;
    }

    return StatusClusterConfig(
      enabled: _asBool(json['enabled'], false),
      defaultSlot: slot,
      batteryLowThreshold: _asInt(json['batteryLowThreshold'], 50),
      batteryHysteresis: _asInt(json['batteryHysteresis'], 5),
      time: StatusItemConfig.fromJson(
        resolveItemRaw('time', 'showTime'),
        defaultVisibility: StatusItemVisibility.always,
        defaultPriority: 100,
      ),
      battery: StatusItemConfig.fromJson(
        resolveItemRaw('battery', 'showBattery'),
        defaultVisibility: StatusItemVisibility.auto,
        defaultPriority: 90,
      ),
      download: StatusItemConfig.fromJson(
        resolveItemRaw('download', 'showDownload'),
        defaultVisibility: StatusItemVisibility.auto,
        defaultPriority: 80,
      ),
      bluetooth: StatusItemConfig.fromJson(
        resolveItemRaw('bluetooth', 'showBluetooth'),
        defaultVisibility: StatusItemVisibility.auto,
        defaultPriority: 70,
      ),
      wifi: StatusItemConfig.fromJson(
        resolveItemRaw('wifi', 'showWifi'),
        defaultVisibility: StatusItemVisibility.auto,
        defaultPriority: 60,
      ),
      date: StatusItemConfig.fromJson(
        resolveItemRaw('date', 'showDate'),
        defaultVisibility: StatusItemVisibility.always,
        defaultPriority: 50,
      ),
      storage: StatusItemConfig.fromJson(
        resolveItemRaw('storage', 'showStorage'),
        defaultVisibility: StatusItemVisibility.hidden,
        defaultPriority: 40,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StatusClusterConfig &&
          runtimeType == other.runtimeType &&
          enabled == other.enabled &&
          defaultSlot == other.defaultSlot &&
          batteryLowThreshold == other.batteryLowThreshold &&
          batteryHysteresis == other.batteryHysteresis &&
          time == other.time &&
          battery == other.battery &&
          download == other.download &&
          bluetooth == other.bluetooth &&
          wifi == other.wifi &&
          date == other.date &&
          storage == other.storage;

  @override
  int get hashCode => Object.hash(
    enabled,
    defaultSlot,
    batteryLowThreshold,
    batteryHysteresis,
    time,
    battery,
    download,
    bluetooth,
    wifi,
    date,
    storage,
  );
}

/// Level 3: Widget Model (Components)
class LauncherWidgetConfig {
  const LauncherWidgetConfig({
    required this.id,
    required this.title,
    this.minWidth = 140.0,
    this.preferredWidth = 280.0,
    this.supportsCompact = true,
    this.forceCompact = false,
    this.priority = 10,
    this.visible = true,
    this.customMetadata = const {},
  });

  final String id;
  final String title;
  final double minWidth;
  final double preferredWidth;
  final bool supportsCompact;

  /// Explicit user override to always display this widget in compact mode.
  final bool forceCompact;

  final int priority;
  final bool visible;
  final Map<String, dynamic> customMetadata;

  LauncherWidgetConfig copyWith({
    String? id,
    String? title,
    double? minWidth,
    double? preferredWidth,
    bool? supportsCompact,
    bool? forceCompact,
    int? priority,
    bool? visible,
    Map<String, dynamic>? customMetadata,
  }) {
    return LauncherWidgetConfig(
      id: id ?? this.id,
      title: title ?? this.title,
      minWidth: minWidth ?? this.minWidth,
      preferredWidth: preferredWidth ?? this.preferredWidth,
      supportsCompact: supportsCompact ?? this.supportsCompact,
      forceCompact: forceCompact ?? this.forceCompact,
      priority: priority ?? this.priority,
      visible: visible ?? this.visible,
      customMetadata: customMetadata ?? this.customMetadata,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'minWidth': minWidth,
    'preferredWidth': preferredWidth,
    'supportsCompact': supportsCompact,
    'forceCompact': forceCompact,
    'priority': priority,
    'visible': visible,
    'customMetadata': customMetadata,
  };

  factory LauncherWidgetConfig.fromJson(dynamic json) {
    if (json is! Map) {
      return const LauncherWidgetConfig(id: '', title: '');
    }
    return LauncherWidgetConfig(
      id: _asString(json['id'], ''),
      title: _asString(json['title'], ''),
      minWidth: _asDouble(json['minWidth'], 140.0),
      preferredWidth: _asDouble(json['preferredWidth'], 280.0),
      supportsCompact: _asBool(json['supportsCompact'], true),
      forceCompact: _asBool(json['forceCompact'], false),
      priority: _asInt(json['priority'], 10),
      visible: _asBool(json['visible'], true),
      customMetadata: _asMetadataMap(json['customMetadata']),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LauncherWidgetConfig &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          title == other.title &&
          minWidth == other.minWidth &&
          preferredWidth == other.preferredWidth &&
          supportsCompact == other.supportsCompact &&
          forceCompact == other.forceCompact &&
          priority == other.priority &&
          visible == other.visible;

  @override
  int get hashCode => Object.hash(
    id,
    title,
    minWidth,
    preferredWidth,
    supportsCompact,
    forceCompact,
    priority,
    visible,
  );
}

/// Level 2: Container Model
class LauncherContainerConfig {
  const LauncherContainerConfig({
    required this.id,
    this.title = '',
    this.direction = LauncherDirection.vertical,
    this.widgets = const [],
  });

  final String id;
  final String title;
  final LauncherDirection direction;
  final List<LauncherWidgetConfig> widgets;

  LauncherContainerConfig copyWith({
    String? id,
    String? title,
    LauncherDirection? direction,
    List<LauncherWidgetConfig>? widgets,
  }) {
    return LauncherContainerConfig(
      id: id ?? this.id,
      title: title ?? this.title,
      direction: direction ?? this.direction,
      widgets: widgets ?? this.widgets,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'direction': direction.toValue(),
    'widgets': widgets.map((w) => w.toJson()).toList(),
  };

  factory LauncherContainerConfig.fromJson(dynamic json) {
    if (json is! Map) {
      return const LauncherContainerConfig(id: '');
    }
    final rawWidgets = json['widgets'];
    final List<LauncherWidgetConfig> parsedWidgets = [];
    if (rawWidgets is List) {
      for (final w in rawWidgets) {
        if (w is Map) {
          parsedWidgets.add(LauncherWidgetConfig.fromJson(w));
        }
      }
    }

    return LauncherContainerConfig(
      id: _asString(json['id'], ''),
      title: _asString(json['title'], ''),
      direction: LauncherDirection.fromString(json['direction']),
      widgets: parsedWidgets,
    );
  }
}

/// Level 1: Region Model
class LauncherRegionConfig {
  const LauncherRegionConfig({
    required this.id,
    required this.name,
    this.preferredSide = LauncherPaneSide.autoPlacement,
    this.minWidth = 180.0,
    this.containers = const [],
  });

  final String id;
  final String name;
  final LauncherPaneSide preferredSide;
  final double minWidth;
  final List<LauncherContainerConfig> containers;

  LauncherRegionConfig copyWith({
    String? id,
    String? name,
    LauncherPaneSide? preferredSide,
    double? minWidth,
    List<LauncherContainerConfig>? containers,
  }) {
    return LauncherRegionConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      preferredSide: preferredSide ?? this.preferredSide,
      minWidth: minWidth ?? this.minWidth,
      containers: containers ?? this.containers,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'preferredSide': preferredSide.toValue(),
    'minWidth': minWidth,
    'containers': containers.map((c) => c.toJson()).toList(),
  };

  factory LauncherRegionConfig.fromJson(dynamic json) {
    if (json is! Map) {
      return const LauncherRegionConfig(id: '', name: '');
    }
    final rawContainers = json['containers'];
    final List<LauncherContainerConfig> parsedContainers = [];
    if (rawContainers is List) {
      for (final c in rawContainers) {
        if (c is Map) {
          parsedContainers.add(LauncherContainerConfig.fromJson(c));
        }
      }
    }

    return LauncherRegionConfig(
      id: _asString(json['id'], ''),
      name: _asString(json['name'], ''),
      preferredSide: LauncherPaneSide.fromString(json['preferredSide']),
      minWidth: _asDouble(json['minWidth'], 180.0),
      containers: parsedContainers,
    );
  }
}

/// Display style for the Launcher Home Follow Center entry near Topics shelf.
enum LauncherFollowEntryStyle {
  bar,
  badge,
  hidden;

  static LauncherFollowEntryStyle fromString(dynamic value) {
    if (value is! String) return LauncherFollowEntryStyle.bar;
    return switch (value) {
      'badge' => LauncherFollowEntryStyle.badge,
      'hidden' => LauncherFollowEntryStyle.hidden,
      _ => LauncherFollowEntryStyle.bar,
    };
  }

  String toValue() => name;
}

/// Helper for element-wise list equality (pure Dart, zero allocation).
bool _listEq<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _containerEq(LauncherContainerConfig a, LauncherContainerConfig b) =>
    a.id == b.id &&
    a.title == b.title &&
    a.direction == b.direction &&
    _listEq(a.widgets, b.widgets);

bool _regionsEq(List<LauncherRegionConfig> a, List<LauncherRegionConfig> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    final x = a[i];
    final y = b[i];
    if (x.id != y.id ||
        x.name != y.name ||
        x.preferredSide != y.preferredSide ||
        x.minWidth != y.minWidth ||
        x.containers.length != y.containers.length) {
      return false;
    }
    for (var j = 0; j < x.containers.length; j++) {
      if (!_containerEq(x.containers[j], y.containers[j])) return false;
    }
  }
  return true;
}

/// Complete Launcher Home Layout Configuration
class LauncherHomeConfig {
  const LauncherHomeConfig({
    this.performanceProfile = LauncherHomePerformanceProfile.balanced,
    this.layoutMode = LauncherLayoutMode.hybrid,
    this.homeStyle = LauncherHomeStyle.original,
    this.imageMode = LauncherImageMode.textOnly,
    this.heroSource = LauncherHeroSource.lastRead,
    this.heroCarouselAuto = false,
    this.heroCarouselIntervalSec = 6,
    this.heroCarouselTiming = LauncherHeroCarouselTiming.auto,
    this.heroCarouselCount = 10,
    this.heroKenBurns = false,
    this.heroFavoriteGroup,
    this.heroKenBurnsStyle = LauncherKenBurnsStyle.auto,
    this.heroKenBurnsSpeed = LauncherKenBurnsSpeed.standard,
    this.heroKenBurnsBreathing = true,
    this.heroHighResCover = true,
    this.heroFirstChapterImage = false,
    this.heroMultiCover = false,
    this.heroMultiCoverCount = 2,
    this.heroMultiCoverRhythm = MultiCoverRhythmPreset.classic7b,
    this.heroMultiCoverLayout = MultiCoverLayoutMode.leftAligned,
    this.heroMultiCoverBreathingIntensity =
        MultiCoverBreathingIntensity.standard,
    this.heroMultiCoverSideDim = MultiCoverSideDim.off,
    this.heroRandomIncludeFavorites = true,
    this.heroRandomIncludeHistory = true,
    this.heroRandomIncludeLocal = false,
    this.heroRandomFavoriteGroups = const [],
    this.heroRandomSourceKeys = const [],
    this.heroRandomProgressWeight = HeroRandomProgressWeight.boostInProgress,
    this.heroRandomRecencyWeight = HeroRandomRecencyWeight.preferDormant,
    this.heroRandomDurationWeight = HeroRandomDurationWeight.neutral,
    this.heroRandomSourceDiversity = true,
    this.heroRandomAllowRepeat = false,
    this.heroRandomRepeatWeightFactor = 0.35,
    this.heroRandomHistoryLimit = 50,
    this.showHeroCard = true,
    this.showTopicsShelf = true,
    this.followEntryStyle = LauncherFollowEntryStyle.bar,
    this.followEntryPersistent = true,
    this.followEntryShowCheckTime = true,
    this.heroHeightTier = HeroHeightTier.standard,
    this.heroShowTopicActionCapsule = false,
    this.heroTopicCardStyle = HeroTopicCardStyle.auto,
    this.auxiliaryInfoMode = AuxiliaryInfoMode.expanded,
    this.topicsShelfStyle = TopicsShelfStyle.compactGrid,
    this.heroRandomTopicId,
    this.heroMetaPlacement = HeroMetaPlacement.off,
    this.heroMetaShowAuthor = true,
    this.heroMetaShowTags = true,
    this.heroMetaShowDescription = false,
    this.heroSingleCoverLayout = HeroSingleCoverLayout.classicBanner,
    this.recentReadingCount = 6,
    this.recentReadingScrollable = true,
    this.localComicsCount = 6,
    this.localComicsDensity = LauncherLocalDensity.standard,
    this.statusCluster = const StatusClusterConfig(),
    this.regions = const [],
  });

  final LauncherHomePerformanceProfile performanceProfile;
  final LauncherLayoutMode layoutMode;
  final LauncherHomeStyle homeStyle;
  final LauncherImageMode imageMode;
  final LauncherHeroSource heroSource;

  /// Auto-advance hero carousel (off by default: e-ink friendly).
  final bool heroCarouselAuto;
  final int heroCarouselIntervalSec;
  final LauncherHeroCarouselTiming heroCarouselTiming;
  final int heroCarouselCount;

  /// Slow Ken Burns zoom/pan on hero cover; default off (e-ink).
  final bool heroKenBurns;
  final String? heroFavoriteGroup;
  final LauncherKenBurnsStyle heroKenBurnsStyle;
  final LauncherKenBurnsSpeed heroKenBurnsSpeed;

  /// Breathing zoom in/out, independent of style (off = pan only
  /// at constant scale). Default on (previous behavior).
  final bool heroKenBurnsBreathing;

  /// Try original-resolution cover for hero/Ken Burns (default on).
  final bool heroHighResCover;

  /// Try first chapter's first image as hero cover (default off;
  /// falls back to the real cover on any failure).
  final bool heroFirstChapterImage;

  /// Multi-Cover Cinematic: 2/3 covers form one continuous
  /// canvas (main cover 60-75%), camera sweeps into the next
  /// comic seamlessly. Default off; single-cover otherwise.
  final bool heroMultiCover;
  final int heroMultiCoverCount;
  final MultiCoverRhythmPreset heroMultiCoverRhythm;
  final MultiCoverLayoutMode heroMultiCoverLayout;
  final MultiCoverBreathingIntensity heroMultiCoverBreathingIntensity;
  final MultiCoverSideDim heroMultiCoverSideDim;

  /// Weighted-random pool scope (Stage 5A; consumed in 5B).
  /// Empty group/source lists mean "all".
  final bool heroRandomIncludeFavorites;
  final bool heroRandomIncludeHistory;
  final bool heroRandomIncludeLocal;
  final List<String> heroRandomFavoriteGroups;
  final List<String> heroRandomSourceKeys;

  /// Weighted-random factors. Defaults are the
  /// "dormant in-progress" profile: has progress +
  /// not read recently. No preset enum is persisted.
  final HeroRandomProgressWeight heroRandomProgressWeight;
  final HeroRandomRecencyWeight heroRandomRecencyWeight;
  final HeroRandomDurationWeight heroRandomDurationWeight;
  final bool heroRandomSourceDiversity;
  final bool heroRandomAllowRepeat;

  /// Repeat factor per recent showing, clamp 0.1..2.0
  /// (<1 deprioritizes, >1 boosts).
  final double heroRandomRepeatWeightFactor;

  /// Display-group record cap, clamp 10..200.
  final int heroRandomHistoryLimit;
  final bool showHeroCard;

  /// Launcher home Topics shelf entry row (Stage 7B-3B).
  final bool showTopicsShelf;

  /// Follow Center entry style near Topics shelf (Stage 16-1).
  final LauncherFollowEntryStyle followEntryStyle;

  /// Keep Follow Center entry visible when there are no unseen/catch-up items.
  final bool followEntryPersistent;

  /// Show last follow check timestamp in the Follow Center info bar.
  final bool followEntryShowCheckTime;
  final HeroHeightTier heroHeightTier;

  /// Show the "View topic" capsule on multi-work topic
  /// Core Reading cards (default off: tapping the card
  /// opens the topic, stats keep the full row width).
  final bool heroShowTopicActionCapsule;
  final HeroTopicCardStyle heroTopicCardStyle;
  final AuxiliaryInfoMode auxiliaryInfoMode;
  final TopicsShelfStyle topicsShelfStyle;

  /// Locked topic album id for randomTopic; null = seeded
  /// pick from all non-empty albums. Unknown id falls back
  /// to the seeded pick.
  final String? heroRandomTopicId;
  final HeroMetaPlacement heroMetaPlacement;
  final bool heroMetaShowAuthor;
  final bool heroMetaShowTags;
  final bool heroMetaShowDescription;
  final HeroSingleCoverLayout heroSingleCoverLayout;
  final int recentReadingCount;
  final bool recentReadingScrollable;
  final int localComicsCount;
  final LauncherLocalDensity localComicsDensity;
  final StatusClusterConfig statusCluster;
  final List<LauncherRegionConfig> regions;

  /// True when auto-advance should wait for the full Ken Burns
  /// sweep instead of the manual interval.
  bool get heroCarouselSyncToKenBurns =>
      heroCarouselAuto &&
      heroKenBurns &&
      heroCarouselTiming == LauncherHeroCarouselTiming.auto;

  LauncherHomeConfig copyWith({
    LauncherHomePerformanceProfile? performanceProfile,
    LauncherLayoutMode? layoutMode,
    LauncherHomeStyle? homeStyle,
    LauncherImageMode? imageMode,
    LauncherHeroSource? heroSource,
    bool? heroCarouselAuto,
    int? heroCarouselIntervalSec,
    LauncherHeroCarouselTiming? heroCarouselTiming,
    int? heroCarouselCount,
    bool? heroKenBurns,
    String? heroFavoriteGroup,
    bool clearHeroFavoriteGroup = false,
    LauncherKenBurnsStyle? heroKenBurnsStyle,
    LauncherKenBurnsSpeed? heroKenBurnsSpeed,
    bool? heroKenBurnsBreathing,
    bool? heroHighResCover,
    bool? heroFirstChapterImage,
    bool? heroMultiCover,
    int? heroMultiCoverCount,
    MultiCoverRhythmPreset? heroMultiCoverRhythm,
    MultiCoverLayoutMode? heroMultiCoverLayout,
    MultiCoverBreathingIntensity? heroMultiCoverBreathingIntensity,
    MultiCoverSideDim? heroMultiCoverSideDim,
    bool? heroRandomIncludeFavorites,
    bool? heroRandomIncludeHistory,
    bool? heroRandomIncludeLocal,
    List<String>? heroRandomFavoriteGroups,
    List<String>? heroRandomSourceKeys,
    HeroRandomProgressWeight? heroRandomProgressWeight,
    HeroRandomRecencyWeight? heroRandomRecencyWeight,
    HeroRandomDurationWeight? heroRandomDurationWeight,
    bool? heroRandomSourceDiversity,
    bool? heroRandomAllowRepeat,
    double? heroRandomRepeatWeightFactor,
    int? heroRandomHistoryLimit,
    bool? showHeroCard,
    bool? showTopicsShelf,
    LauncherFollowEntryStyle? followEntryStyle,
    bool? followEntryPersistent,
    bool? followEntryShowCheckTime,
    HeroHeightTier? heroHeightTier,
    bool? heroShowTopicActionCapsule,
    HeroTopicCardStyle? heroTopicCardStyle,
    AuxiliaryInfoMode? auxiliaryInfoMode,
    TopicsShelfStyle? topicsShelfStyle,
    String? heroRandomTopicId,
    bool clearHeroRandomTopicId = false,
    HeroMetaPlacement? heroMetaPlacement,
    bool? heroMetaShowAuthor,
    bool? heroMetaShowTags,
    bool? heroMetaShowDescription,
    HeroSingleCoverLayout? heroSingleCoverLayout,
    int? recentReadingCount,
    bool? recentReadingScrollable,
    int? localComicsCount,
    LauncherLocalDensity? localComicsDensity,
    StatusClusterConfig? statusCluster,
    List<LauncherRegionConfig>? regions,
  }) {
    return LauncherHomeConfig(
      performanceProfile: performanceProfile ?? this.performanceProfile,
      layoutMode: layoutMode ?? this.layoutMode,
      homeStyle: homeStyle ?? this.homeStyle,
      imageMode: imageMode ?? this.imageMode,
      heroSource: heroSource ?? this.heroSource,
      heroCarouselAuto: heroCarouselAuto ?? this.heroCarouselAuto,
      heroCarouselIntervalSec:
          (heroCarouselIntervalSec ?? this.heroCarouselIntervalSec).clamp(
            5,
            600,
          ),
      heroCarouselTiming: heroCarouselTiming ?? this.heroCarouselTiming,
      heroCarouselCount: (heroCarouselCount ?? this.heroCarouselCount).clamp(
        0,
        50,
      ),
      heroKenBurns: heroKenBurns ?? this.heroKenBurns,
      heroFavoriteGroup: clearHeroFavoriteGroup
          ? null
          : (heroFavoriteGroup ?? this.heroFavoriteGroup),
      heroKenBurnsStyle: heroKenBurnsStyle ?? this.heroKenBurnsStyle,
      heroKenBurnsSpeed: heroKenBurnsSpeed ?? this.heroKenBurnsSpeed,
      heroKenBurnsBreathing:
          heroKenBurnsBreathing ?? this.heroKenBurnsBreathing,
      heroHighResCover: heroHighResCover ?? this.heroHighResCover,
      heroFirstChapterImage:
          heroFirstChapterImage ?? this.heroFirstChapterImage,
      heroMultiCover: heroMultiCover ?? this.heroMultiCover,
      heroMultiCoverCount: (heroMultiCoverCount ?? this.heroMultiCoverCount)
          .clamp(2, 3),
      heroMultiCoverRhythm: heroMultiCoverRhythm ?? this.heroMultiCoverRhythm,
      heroMultiCoverLayout: heroMultiCoverLayout ?? this.heroMultiCoverLayout,
      heroMultiCoverBreathingIntensity:
          heroMultiCoverBreathingIntensity ??
          this.heroMultiCoverBreathingIntensity,
      heroMultiCoverSideDim:
          heroMultiCoverSideDim ?? this.heroMultiCoverSideDim,
      heroRandomIncludeFavorites:
          heroRandomIncludeFavorites ?? this.heroRandomIncludeFavorites,
      heroRandomIncludeHistory:
          heroRandomIncludeHistory ?? this.heroRandomIncludeHistory,
      heroRandomIncludeLocal:
          heroRandomIncludeLocal ?? this.heroRandomIncludeLocal,
      heroRandomFavoriteGroups:
          heroRandomFavoriteGroups ?? this.heroRandomFavoriteGroups,
      heroRandomSourceKeys: heroRandomSourceKeys ?? this.heroRandomSourceKeys,
      heroRandomProgressWeight:
          heroRandomProgressWeight ?? this.heroRandomProgressWeight,
      heroRandomRecencyWeight:
          heroRandomRecencyWeight ?? this.heroRandomRecencyWeight,
      heroRandomDurationWeight:
          heroRandomDurationWeight ?? this.heroRandomDurationWeight,
      heroRandomSourceDiversity:
          heroRandomSourceDiversity ?? this.heroRandomSourceDiversity,
      heroRandomAllowRepeat:
          heroRandomAllowRepeat ?? this.heroRandomAllowRepeat,
      heroRandomRepeatWeightFactor:
          (heroRandomRepeatWeightFactor ?? this.heroRandomRepeatWeightFactor)
              .clamp(0.1, 2.0),
      heroRandomHistoryLimit:
          (heroRandomHistoryLimit ?? this.heroRandomHistoryLimit).clamp(
            10,
            200,
          ),
      showHeroCard: showHeroCard ?? this.showHeroCard,
      showTopicsShelf: showTopicsShelf ?? this.showTopicsShelf,
      followEntryStyle: followEntryStyle ?? this.followEntryStyle,
      followEntryPersistent:
          followEntryPersistent ?? this.followEntryPersistent,
      followEntryShowCheckTime:
          followEntryShowCheckTime ?? this.followEntryShowCheckTime,
      heroHeightTier: heroHeightTier ?? this.heroHeightTier,
      heroShowTopicActionCapsule:
          heroShowTopicActionCapsule ?? this.heroShowTopicActionCapsule,
      heroTopicCardStyle: heroTopicCardStyle ?? this.heroTopicCardStyle,
      auxiliaryInfoMode: auxiliaryInfoMode ?? this.auxiliaryInfoMode,
      topicsShelfStyle: topicsShelfStyle ?? this.topicsShelfStyle,
      heroRandomTopicId: clearHeroRandomTopicId
          ? null
          : (heroRandomTopicId ?? this.heroRandomTopicId),
      heroMetaPlacement: heroMetaPlacement ?? this.heroMetaPlacement,
      heroMetaShowAuthor: heroMetaShowAuthor ?? this.heroMetaShowAuthor,
      heroMetaShowTags: heroMetaShowTags ?? this.heroMetaShowTags,
      heroMetaShowDescription:
          heroMetaShowDescription ?? this.heroMetaShowDescription,
      heroSingleCoverLayout:
          heroSingleCoverLayout ?? this.heroSingleCoverLayout,
      recentReadingCount: recentReadingCount ?? this.recentReadingCount,
      recentReadingScrollable:
          recentReadingScrollable ?? this.recentReadingScrollable,
      localComicsCount: localComicsCount ?? this.localComicsCount,
      localComicsDensity: localComicsDensity ?? this.localComicsDensity,
      statusCluster: statusCluster ?? this.statusCluster,
      regions: regions ?? this.regions,
    );
  }

  Map<String, dynamic> toJson() => {
    'performanceProfile': performanceProfile.toValue(),
    'layoutMode': layoutMode.toValue(),
    'homeStyle': homeStyle.toValue(),
    'imageMode': imageMode.toValue(),
    'heroSource': heroSource.toValue(),
    'heroCarouselAuto': heroCarouselAuto,
    'heroCarouselIntervalSec': heroCarouselIntervalSec,
    'heroCarouselTiming': heroCarouselTiming.toValue(),
    'heroCarouselCount': heroCarouselCount,
    'heroKenBurns': heroKenBurns,
    'heroFavoriteGroup': heroFavoriteGroup,
    'heroKenBurnsStyle': heroKenBurnsStyle.toValue(),
    'heroKenBurnsSpeed': heroKenBurnsSpeed.toValue(),
    'heroKenBurnsBreathing': heroKenBurnsBreathing,
    'heroHighResCover': heroHighResCover,
    'heroFirstChapterImage': heroFirstChapterImage,
    'heroMultiCover': heroMultiCover,
    'heroMultiCoverCount': heroMultiCoverCount,
    'heroMultiCoverRhythm': heroMultiCoverRhythm.toValue(),
    'heroMultiCoverLayout': heroMultiCoverLayout.toValue(),
    'heroMultiCoverBreathingIntensity': heroMultiCoverBreathingIntensity
        .toValue(),
    'heroMultiCoverSideDim': heroMultiCoverSideDim.toValue(),
    'heroRandomIncludeFavorites': heroRandomIncludeFavorites,
    'heroRandomIncludeHistory': heroRandomIncludeHistory,
    'heroRandomIncludeLocal': heroRandomIncludeLocal,
    'heroRandomFavoriteGroups': heroRandomFavoriteGroups,
    'heroRandomSourceKeys': heroRandomSourceKeys,
    'heroRandomProgressWeight': heroRandomProgressWeight.toValue(),
    'heroRandomRecencyWeight': heroRandomRecencyWeight.toValue(),
    'heroRandomDurationWeight': heroRandomDurationWeight.toValue(),
    'heroRandomSourceDiversity': heroRandomSourceDiversity,
    'heroRandomAllowRepeat': heroRandomAllowRepeat,
    'heroRandomRepeatWeightFactor': heroRandomRepeatWeightFactor,
    'heroRandomHistoryLimit': heroRandomHistoryLimit,
    'showHeroCard': showHeroCard,
    'showTopicsShelf': showTopicsShelf,
    'followEntryStyle': followEntryStyle.toValue(),
    'followEntryPersistent': followEntryPersistent,
    'followEntryShowCheckTime': followEntryShowCheckTime,
    'heroHeightTier': heroHeightTier.toValue(),
    'heroShowTopicActionCapsule': heroShowTopicActionCapsule,
    'heroTopicCardStyle': heroTopicCardStyle.toValue(),
    'auxiliaryInfoMode': auxiliaryInfoMode.toValue(),
    'topicsShelfStyle': topicsShelfStyle.toValue(),
    'heroRandomTopicId': heroRandomTopicId,
    'heroMetaPlacement': heroMetaPlacement.toValue(),
    'heroMetaShowAuthor': heroMetaShowAuthor,
    'heroMetaShowTags': heroMetaShowTags,
    'heroMetaShowDescription': heroMetaShowDescription,
    'heroSingleCoverLayout': heroSingleCoverLayout.toValue(),
    'recentReadingCount': recentReadingCount,
    'recentReadingScrollable': recentReadingScrollable,
    'localComicsCount': localComicsCount,
    'localComicsDensity': localComicsDensity.toValue(),
    'statusCluster': statusCluster.toJson(),
    'regions': regions.map((r) => r.toJson()).toList(),
  };

  factory LauncherHomeConfig.fromJson(dynamic json) {
    if (json is! Map) return LauncherHomeConfig.defaultConfig();

    final rawRegions = json['regions'];
    List<LauncherRegionConfig> parsedRegions;
    if (rawRegions is List) {
      parsedRegions = [];
      for (final r in rawRegions) {
        if (r is Map) {
          parsedRegions.add(LauncherRegionConfig.fromJson(r));
        }
      }
    } else {
      parsedRegions = LauncherHomeConfig.defaultConfig().regions;
    }

    return LauncherHomeConfig(
      performanceProfile: LauncherHomePerformanceProfile.fromString(
        json['performanceProfile'],
      ),
      layoutMode: LauncherLayoutMode.fromString(json['layoutMode']),
      homeStyle: LauncherHomeStyle.fromString(json['homeStyle']),
      imageMode: LauncherImageMode.fromString(json['imageMode']),
      heroSource: LauncherHeroSource.fromString(json['heroSource']),
      heroCarouselAuto: _asBool(json['heroCarouselAuto'], false),
      heroCarouselIntervalSec: _asInt(
        json['heroCarouselIntervalSec'],
        6,
      ).clamp(5, 600),
      // Old configs predate heroCarouselTiming and used the
      // fixed interval: preserve that instead of silently
      // switching them to coverage-complete timing. A config
      // with no hero keys at all keeps the new default (auto).
      heroCarouselTiming: json.containsKey('heroCarouselTiming')
          ? LauncherHeroCarouselTiming.fromString(json['heroCarouselTiming'])
          : (json.containsKey('heroCarouselAuto') ||
                    json.containsKey('heroCarouselIntervalSec')
                ? LauncherHeroCarouselTiming.manual
                : LauncherHeroCarouselTiming.auto),
      heroCarouselCount: _asInt(json['heroCarouselCount'], 10).clamp(0, 50),
      heroKenBurns: _asBool(json['heroKenBurns'], false),
      heroFavoriteGroup:
          json['heroFavoriteGroup'] is String &&
              (json['heroFavoriteGroup'] as String).isNotEmpty
          ? json['heroFavoriteGroup'] as String
          : null,
      heroKenBurnsStyle: LauncherKenBurnsStyle.fromString(
        json['heroKenBurnsStyle'],
      ),
      heroKenBurnsSpeed: LauncherKenBurnsSpeed.fromString(
        json['heroKenBurnsSpeed'],
      ),
      heroKenBurnsBreathing: _asBool(json['heroKenBurnsBreathing'], true),
      heroHighResCover: _asBool(json['heroHighResCover'], true),
      heroFirstChapterImage: _asBool(json['heroFirstChapterImage'], false),
      heroMultiCover: _asBool(json['heroMultiCover'], false),
      heroMultiCoverCount: _asInt(json['heroMultiCoverCount'], 2).clamp(2, 3),
      heroMultiCoverRhythm: MultiCoverRhythmPreset.fromString(
        json['heroMultiCoverRhythm'],
      ),
      heroMultiCoverLayout: MultiCoverLayoutMode.fromString(
        json['heroMultiCoverLayout'],
      ),
      heroMultiCoverBreathingIntensity: MultiCoverBreathingIntensity.fromString(
        json['heroMultiCoverBreathingIntensity'],
      ),
      heroMultiCoverSideDim: MultiCoverSideDim.fromString(
        json['heroMultiCoverSideDim'],
      ),
      heroRandomIncludeFavorites: _asBool(
        json['heroRandomIncludeFavorites'],
        true,
      ),
      heroRandomIncludeHistory: _asBool(json['heroRandomIncludeHistory'], true),
      heroRandomIncludeLocal: _asBool(json['heroRandomIncludeLocal'], false),
      heroRandomFavoriteGroups: _asStringList(json['heroRandomFavoriteGroups']),
      heroRandomSourceKeys: _asStringList(json['heroRandomSourceKeys']),
      heroRandomProgressWeight: HeroRandomProgressWeight.fromString(
        json['heroRandomProgressWeight'],
      ),
      heroRandomRecencyWeight: HeroRandomRecencyWeight.fromString(
        json['heroRandomRecencyWeight'],
      ),
      heroRandomDurationWeight: HeroRandomDurationWeight.fromString(
        json['heroRandomDurationWeight'],
      ),
      heroRandomSourceDiversity: _asBool(
        json['heroRandomSourceDiversity'],
        true,
      ),
      heroRandomAllowRepeat: _asBool(json['heroRandomAllowRepeat'], false),
      heroRandomRepeatWeightFactor: _asDouble(
        json['heroRandomRepeatWeightFactor'],
        0.35,
      ).clamp(0.1, 2.0),
      heroRandomHistoryLimit: _asInt(
        json['heroRandomHistoryLimit'],
        50,
      ).clamp(10, 200),
      showHeroCard: _asBool(json['showHeroCard'], true),
      showTopicsShelf: _asBool(json['showTopicsShelf'], true),
      followEntryStyle: LauncherFollowEntryStyle.fromString(
        json['followEntryStyle'],
      ),
      followEntryPersistent: _asBool(json['followEntryPersistent'], true),
      followEntryShowCheckTime: _asBool(
        json['followEntryShowCheckTime'],
        true,
      ),
      heroHeightTier: HeroHeightTier.fromString(json['heroHeightTier']),
      heroShowTopicActionCapsule: json['heroShowTopicActionCapsule'] == true,
      heroTopicCardStyle: HeroTopicCardStyle.fromString(
        json['heroTopicCardStyle'],
      ),
      auxiliaryInfoMode: AuxiliaryInfoMode.fromString(
        json['auxiliaryInfoMode'],
      ),
      topicsShelfStyle: TopicsShelfStyle.fromString(json['topicsShelfStyle']),
      heroRandomTopicId:
          json['heroRandomTopicId'] is String &&
              (json['heroRandomTopicId'] as String).isNotEmpty
          ? json['heroRandomTopicId'] as String
          : null,
      heroMetaPlacement: HeroMetaPlacement.fromString(
        json['heroMetaPlacement'],
      ),
      heroMetaShowAuthor: _asBool(json['heroMetaShowAuthor'], true),
      heroMetaShowTags: _asBool(json['heroMetaShowTags'], true),
      heroMetaShowDescription: _asBool(json['heroMetaShowDescription'], false),
      heroSingleCoverLayout: HeroSingleCoverLayout.fromString(
        json['heroSingleCoverLayout'],
      ),
      recentReadingCount: _asInt(json['recentReadingCount'], 6),
      recentReadingScrollable: _asBool(json['recentReadingScrollable'], true),
      localComicsCount: _asInt(json['localComicsCount'], 6),
      localComicsDensity: LauncherLocalDensity.fromString(
        json['localComicsDensity'],
      ),
      statusCluster: StatusClusterConfig.fromJson(json['statusCluster']),
      regions: parsedRegions,
    );
  }

  factory LauncherHomeConfig.defaultConfig() {
    return const LauncherHomeConfig(
      performanceProfile: LauncherHomePerformanceProfile.balanced,
      layoutMode: LauncherLayoutMode.hybrid,
      homeStyle: LauncherHomeStyle.original,
      imageMode: LauncherImageMode.textOnly,
      heroSource: LauncherHeroSource.lastRead,
      showHeroCard: true,
      recentReadingCount: 6,
      recentReadingScrollable: true,
      localComicsCount: 6,
      localComicsDensity: LauncherLocalDensity.standard,
      statusCluster: StatusClusterConfig(),
      regions: [
        LauncherRegionConfig(
          id: 'core_reading_region',
          name: 'Core Reading',
          preferredSide: LauncherPaneSide.left,
          minWidth: 200.0,
          containers: [
            LauncherContainerConfig(
              id: 'core_reading_container',
              title: 'Reading Access',
              direction: LauncherDirection.vertical,
              widgets: [
                LauncherWidgetConfig(
                  id: 'search_bar_widget',
                  title: 'Search Bar',
                  minWidth: 160.0,
                  preferredWidth: 320.0,
                  priority: 100,
                ),
                LauncherWidgetConfig(
                  id: 'continue_reading_widget',
                  title: 'Continue Reading',
                  minWidth: 180.0,
                  preferredWidth: 340.0,
                  priority: 90,
                ),
                LauncherWidgetConfig(
                  id: 'recent_history_widget',
                  title: 'Recent History',
                  minWidth: 180.0,
                  preferredWidth: 340.0,
                  priority: 80,
                ),
                LauncherWidgetConfig(
                  id: 'comic_sources_widget',
                  title: 'Comic Sources',
                  minWidth: 160.0,
                  preferredWidth: 300.0,
                  priority: 70,
                ),
              ],
            ),
          ],
        ),
        LauncherRegionConfig(
          id: 'quick_launch_region',
          name: 'Quick Launch',
          preferredSide: LauncherPaneSide.right,
          minWidth: 120.0,
          containers: [
            LauncherContainerConfig(
              id: 'quick_launch_container',
              title: 'Quick Access',
              direction: LauncherDirection.vertical,
              widgets: [
                LauncherWidgetConfig(
                  id: 'quick_launch_widget',
                  title: 'Quick Launch',
                  minWidth: 120.0,
                  preferredWidth: 260.0,
                  supportsCompact: true,
                  priority: 75,
                ),
              ],
            ),
          ],
        ),
        LauncherRegionConfig(
          id: 'auxiliary_widgets_region',
          name: 'Auxiliary Information',
          preferredSide: LauncherPaneSide.right,
          minWidth: 180.0,
          containers: [
            LauncherContainerConfig(
              id: 'stats_and_timeline_container',
              title: 'Activities & Stats',
              direction: LauncherDirection.vertical,
              widgets: [
                LauncherWidgetConfig(
                  id: 'reading_stats_widget',
                  title: 'Reading Stats',
                  minWidth: 160.0,
                  preferredWidth: 280.0,
                  priority: 60,
                ),
                LauncherWidgetConfig(
                  id: 'event_timeline_widget',
                  title: 'Event Timeline',
                  minWidth: 160.0,
                  preferredWidth: 280.0,
                  priority: 50,
                ),
                LauncherWidgetConfig(
                  id: 'downloads_summary_widget',
                  title: 'Downloads Summary',
                  minWidth: 140.0,
                  preferredWidth: 260.0,
                  priority: 40,
                ),
              ],
            ),
            LauncherContainerConfig(
              id: 'placeholder_container',
              title: 'Placeholders',
              direction: LauncherDirection.vertical,
              widgets: [
                LauncherWidgetConfig(
                  id: 'calendar_placeholder_widget',
                  title: 'Calendar Placeholder',
                  minWidth: 140.0,
                  preferredWidth: 240.0,
                  priority: 30,
                ),
                LauncherWidgetConfig(
                  id: 'visual_gallery_placeholder_widget',
                  title: 'Visual Gallery Placeholder',
                  minWidth: 140.0,
                  preferredWidth: 260.0,
                  priority: 20,
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LauncherHomeConfig &&
          runtimeType == other.runtimeType &&
          performanceProfile == other.performanceProfile &&
          layoutMode == other.layoutMode &&
          homeStyle == other.homeStyle &&
          imageMode == other.imageMode &&
          heroSource == other.heroSource &&
          heroCarouselAuto == other.heroCarouselAuto &&
          heroCarouselIntervalSec == other.heroCarouselIntervalSec &&
          heroCarouselTiming == other.heroCarouselTiming &&
          heroCarouselCount == other.heroCarouselCount &&
          heroKenBurns == other.heroKenBurns &&
          heroFavoriteGroup == other.heroFavoriteGroup &&
          heroKenBurnsStyle == other.heroKenBurnsStyle &&
          heroKenBurnsSpeed == other.heroKenBurnsSpeed &&
          heroKenBurnsBreathing == other.heroKenBurnsBreathing &&
          heroHighResCover == other.heroHighResCover &&
          heroFirstChapterImage == other.heroFirstChapterImage &&
          heroMultiCover == other.heroMultiCover &&
          heroMultiCoverCount == other.heroMultiCoverCount &&
          heroMultiCoverRhythm == other.heroMultiCoverRhythm &&
          heroMultiCoverLayout == other.heroMultiCoverLayout &&
          heroMultiCoverBreathingIntensity ==
              other.heroMultiCoverBreathingIntensity &&
          heroMultiCoverSideDim == other.heroMultiCoverSideDim &&
          heroRandomIncludeFavorites == other.heroRandomIncludeFavorites &&
          heroRandomIncludeHistory == other.heroRandomIncludeHistory &&
          heroRandomIncludeLocal == other.heroRandomIncludeLocal &&
          _listEq(heroRandomFavoriteGroups, other.heroRandomFavoriteGroups) &&
          _listEq(heroRandomSourceKeys, other.heroRandomSourceKeys) &&
          heroRandomProgressWeight == other.heroRandomProgressWeight &&
          heroRandomRecencyWeight == other.heroRandomRecencyWeight &&
          heroRandomDurationWeight == other.heroRandomDurationWeight &&
          heroRandomSourceDiversity == other.heroRandomSourceDiversity &&
          heroRandomAllowRepeat == other.heroRandomAllowRepeat &&
          heroRandomRepeatWeightFactor == other.heroRandomRepeatWeightFactor &&
          heroRandomHistoryLimit == other.heroRandomHistoryLimit &&
          showHeroCard == other.showHeroCard &&
          showTopicsShelf == other.showTopicsShelf &&
          followEntryStyle == other.followEntryStyle &&
          followEntryPersistent == other.followEntryPersistent &&
          followEntryShowCheckTime == other.followEntryShowCheckTime &&
          heroHeightTier == other.heroHeightTier &&
          heroShowTopicActionCapsule == other.heroShowTopicActionCapsule &&
          heroTopicCardStyle == other.heroTopicCardStyle &&
          auxiliaryInfoMode == other.auxiliaryInfoMode &&
          topicsShelfStyle == other.topicsShelfStyle &&
          heroRandomTopicId == other.heroRandomTopicId &&
          heroMetaPlacement == other.heroMetaPlacement &&
          heroMetaShowAuthor == other.heroMetaShowAuthor &&
          heroMetaShowTags == other.heroMetaShowTags &&
          heroMetaShowDescription == other.heroMetaShowDescription &&
          heroSingleCoverLayout == other.heroSingleCoverLayout &&
          recentReadingCount == other.recentReadingCount &&
          recentReadingScrollable == other.recentReadingScrollable &&
          localComicsCount == other.localComicsCount &&
          localComicsDensity == other.localComicsDensity &&
          statusCluster == other.statusCluster &&
          _regionsEq(regions, other.regions);

  @override
  int get hashCode => Object.hashAll([
    performanceProfile,
    layoutMode,
    homeStyle,
    imageMode,
    heroSource,
    heroCarouselAuto,
    heroCarouselIntervalSec,
    heroCarouselTiming,
    heroCarouselCount,
    heroKenBurns,
    heroFavoriteGroup,
    heroKenBurnsStyle,
    heroKenBurnsSpeed,
    heroKenBurnsBreathing,
    heroHighResCover,
    heroFirstChapterImage,
    heroMultiCover,
    heroMultiCoverCount,
    heroMultiCoverRhythm,
    heroMultiCoverLayout,
    heroMultiCoverBreathingIntensity,
    heroMultiCoverSideDim,
    heroRandomIncludeFavorites,
    heroRandomIncludeHistory,
    heroRandomIncludeLocal,
    Object.hashAll(heroRandomFavoriteGroups),
    Object.hashAll(heroRandomSourceKeys),
    heroRandomProgressWeight,
    heroRandomRecencyWeight,
    heroRandomDurationWeight,
    heroRandomSourceDiversity,
    heroRandomAllowRepeat,
    heroRandomRepeatWeightFactor,
    heroRandomHistoryLimit,
    showHeroCard,
    showTopicsShelf,
    followEntryStyle,
    followEntryPersistent,
    followEntryShowCheckTime,
    heroHeightTier,
    heroShowTopicActionCapsule,
    heroTopicCardStyle,
    auxiliaryInfoMode,
    topicsShelfStyle,
    heroRandomTopicId,
    heroMetaPlacement,
    heroMetaShowAuthor,
    heroMetaShowTags,
    heroMetaShowDescription,
    heroSingleCoverLayout,
    recentReadingCount,
    recentReadingScrollable,
    localComicsCount,
    localComicsDensity,
    statusCluster,
    regions.length,
  ]);
}
