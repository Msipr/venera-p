enum TabBarPosition { top, bottom, left, right }

TabBarPosition parseTabBarPosition(Object? raw) => switch (raw) {
  'bottom' => TabBarPosition.bottom,
  'left' => TabBarPosition.left,
  'right' => TabBarPosition.right,
  _ => TabBarPosition.top,
};

/// Optional per-pane override: 'follow'/missing/invalid follows the
/// global [tabBarPosition] setting; otherwise the pane's own value wins.
TabBarPosition resolveTabBarPosition(Object? global, Object? perPane) =>
    switch (perPane) {
      'top' => TabBarPosition.top,
      'bottom' => TabBarPosition.bottom,
      'left' => TabBarPosition.left,
      'right' => TabBarPosition.right,
      _ => parseTabBarPosition(global),
    };

/// Settings key for a dual pane side ('left'/'right'), else null.
String? tabBarPositionKeyForPane(String? paneSide) => switch (paneSide) {
  'left' => 'tabBarPositionLeft',
  'right' => 'tabBarPositionRight',
  _ => null,
};

extension TabBarPositionX on TabBarPosition {
  bool get isVertical =>
      this == TabBarPosition.left || this == TabBarPosition.right;
  String get settingValue => name;
}

/// Compact tab bar metrics (no excess blank space).
const double kTabBarHeight = 36.0;
const double kVerticalTabBarWidth = 168.0;
const double kVerticalTabBarMinWidth = 48.0;

/// Below this width the sidebar collapses to icons only; hovering
/// it temporarily expands an overlay (browser-style).
const double kVerticalTabBarCollapseWidth = 96.0;
const double kVerticalTabBarMaxWidth = 320.0;
const String kTabBarVerticalWidthKey = 'tabBarVerticalWidth';

/// Persisted vertical sidebar width; corrupt/missing -> default.
double parseVerticalTabBarWidth(Object? raw) {
  final v = raw is num ? raw.toDouble() : double.tryParse('$raw');
  if (v == null || !v.isFinite) return kVerticalTabBarWidth;
  return v.clamp(kVerticalTabBarMinWidth, kVerticalTabBarMaxWidth);
}

const double kVerticalTabTileHeight = 36.0;
